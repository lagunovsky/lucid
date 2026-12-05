import Foundation
import os.log
import Security
import Shared

private let logger = Logger(subsystem: HelperConstants.serviceName, category: "Helper")

// MARK: - Code Signature Verification

func getOwnTeamID() -> String? {
    var selfCode: SecCode?
    guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let code = selfCode else {
        return nil
    }

    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let sCode = staticCode else {
        return nil
    }

    var info: CFDictionary?
    guard SecCodeCopySigningInformation(sCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let signingInfo = info as? [String: Any],
          let teamID = signingInfo[kSecCodeInfoTeamIdentifier as String] as? String else {
        return nil
    }

    return teamID
}

/// Requirement every client must satisfy: the app's bundle ID, signed by the same team as the helper.
/// nil if the helper itself has no Team ID (unsigned or ad-hoc signed).
func makeClientRequirement() -> String? {
    guard let teamID = getOwnTeamID() else { return nil }
    return "identifier \"\(HelperConstants.appBundleId)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
}

// MARK: - XPC Listener

final class HelperDelegate: NSObject, NSXPCListenerDelegate {
    #if !DEBUG
    private let clientRequirement = makeClientRequirement()
    #endif

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        #if !DEBUG
        guard let clientRequirement else {
            logger.error("Helper has no Team ID, rejecting connection")
            return false
        }
        // Checked by the system against the audit token of every message. A PID lookup can be
        // raced: the client exits and its PID is reused by another process.
        connection.setCodeSigningRequirement(clientRequirement)
        #endif

        let clientID = SleepController.shared.register()
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = HelperTool(clientID: clientID)

        connection.invalidationHandler = {
            SleepController.shared.unregister(clientID)
        }
        connection.interruptionHandler = {
            SleepController.shared.unregister(clientID)
        }

        connection.resume()
        return true
    }
}

// MARK: - Startup

SleepController.shared.restoreSleep()
SleepController.shared.watchForExternalChanges()

// launchd stops the helper with SIGTERM: the user turned it off in System Settings, the app
// unregistered it, or the Mac is shutting down. Don't leave the flag behind in any of these.
signal(SIGTERM, SIG_IGN)
let terminationSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
terminationSource.setEventHandler {
    logger.notice("SIGTERM received, restoring sleep")
    SleepController.shared.restoreSleep()
    exit(0)
}
terminationSource.resume()

let delegate = HelperDelegate()
let listener = NSXPCListener(machServiceName: HelperConstants.serviceName)
listener.delegate = delegate
listener.resume()

RunLoop.main.run()
