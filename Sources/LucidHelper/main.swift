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

// MARK: - App Detection

/// Path of the app that installed the helper, passed by install-helper.sh in ProgramArguments.
func recordedAppPath() -> String? {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: "--app-path"), index + 1 < args.count else { return nil }
    return args[index + 1]
}

/// Errs on the side of "installed": a false negative deletes a helper the user still needs.
func isAppInstalled() -> Bool {
    let knownPaths = [recordedAppPath(), "/Applications/Lucid.app"].compactMap { $0 }
    if knownPaths.contains(where: { FileManager.default.fileExists(atPath: $0) }) {
        return true
    }
    // The app was moved somewhere else. Ask Spotlight; if it can't answer, keep the helper.
    return spotlightFindsApp() ?? true
}

/// nil when Spotlight could not answer (failed to run or timed out).
func spotlightFindsApp() -> Bool? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
    process.arguments = ["kMDItemCFBundleIdentifier == '\(HelperConstants.appBundleId)'"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice

    do {
        try process.run()
    } catch {
        return nil
    }

    let exited = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        process.waitUntilExit()
        exited.signal()
    }
    guard exited.wait(timeout: .now() + 10) == .success else {
        process.terminate()
        return nil
    }
    guard process.terminationStatus == 0 else { return nil }

    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let output = String(data: data, encoding: .utf8) ?? ""
    return !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

func uninstallSelf() -> Never {
    logger.info("App not found, uninstalling helper")

    // Files first: `launchctl bootout` sends SIGTERM to this very process.
    for path in [HelperConstants.plistPath, HelperConstants.helperPath] {
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            logger.error("Failed to remove \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    let launchctl = Process()
    launchctl.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    launchctl.arguments = ["bootout", "system/\(HelperConstants.serviceName)"]
    do {
        try launchctl.run()
        launchctl.waitUntilExit()
    } catch {
        logger.error("Failed to run launchctl: \(error.localizedDescription, privacy: .public)")
    }

    exit(0)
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

#if !DEBUG
if !isAppInstalled() {
    uninstallSelf()
}
#endif

let delegate = HelperDelegate()
let listener = NSXPCListener(machServiceName: HelperConstants.serviceName)
listener.delegate = delegate
listener.resume()

RunLoop.main.run()
