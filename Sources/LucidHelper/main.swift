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

func verifyClient(connection: NSXPCConnection) -> Bool {
    #if DEBUG
    // Skip verification in debug builds
    return true
    #else
    // Get our own Team ID from signature
    guard let teamID = getOwnTeamID() else {
        // Helper not signed, reject all connections in release
        return false
    }

    let pid = connection.processIdentifier

    // Get SecCode for the connecting process
    var code: SecCode?
    let status = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code)

    guard status == errSecSuccess, let secCode = code else {
        return false
    }

    // Verify client has same bundle ID and Team ID as us
    let requirement = "identifier \"\(HelperConstants.appBundleId)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    var requirementRef: SecRequirement?

    guard SecRequirementCreateWithString(requirement as CFString, [], &requirementRef) == errSecSuccess,
          let req = requirementRef else {
        return false
    }

    return SecCodeCheckValidity(secCode, [], req) == errSecSuccess
    #endif
}

// MARK: - App Detection

func isAppInstalled() -> Bool {
    // Check common locations for Lucid.app
    let searchPaths = [
        "/Applications/Lucid.app",
        NSString("~/Applications/Lucid.app").expandingTildeInPath,
    ]

    for path in searchPaths {
        if FileManager.default.fileExists(atPath: path) {
            return true
        }
    }

    // Use mdfind to search by bundle identifier
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
    process.arguments = ["kMDItemCFBundleIdentifier == '\(HelperConstants.appBundleId)'"]

    let pipe = Pipe()
    process.standardOutput = pipe

    do {
        try process.run()
        process.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        if let output = String(data: data, encoding: .utf8), !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
    } catch {
        // mdfind failed, assume app exists to be safe
        return true
    }

    return false
}

func uninstallSelf() {
    logger.info("App not found, uninstalling helper")

    // Re-enable sleep first
    let pmset = Process()
    pmset.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    pmset.arguments = ["-a", "disablesleep", "0"]
    do {
        try pmset.run()
        pmset.waitUntilExit()
    } catch {
        logger.error("Failed to run pmset: \(error.localizedDescription)")
    }

    // Bootout from launchd first
    let launchctl = Process()
    launchctl.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    launchctl.arguments = ["bootout", "system/\(HelperConstants.serviceName)"]
    do {
        try launchctl.run()
        launchctl.waitUntilExit()
    } catch {
        logger.error("Failed to run launchctl: \(error.localizedDescription)")
    }

    // Remove files
    do {
        try FileManager.default.removeItem(atPath: HelperConstants.plistPath)
    } catch {
        logger.error("Failed to remove plist: \(error.localizedDescription)")
    }
    do {
        try FileManager.default.removeItem(atPath: HelperConstants.helperPath)
    } catch {
        logger.error("Failed to remove helper: \(error.localizedDescription)")
    }

    exit(0)
}

// MARK: - XPC Listener

class HelperDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Verify client signature
        guard verifyClient(connection: connection) else {
            return false
        }

        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = HelperTool()

        connection.invalidationHandler = {
            // Connection was invalidated
        }

        connection.interruptionHandler = {
            // Connection was interrupted
        }

        connection.resume()
        return true
    }
}

// Check if app is installed on startup (skip in debug builds)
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
