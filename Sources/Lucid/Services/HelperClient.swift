import Foundation
import Shared

@MainActor
class HelperClient: ObservableObject {
    static let shared = HelperClient()

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var isHelperInstalled: Bool = false

    private var connection: NSXPCConnection?
    private let serviceName = "com.lucid.helper"
    private let helperPath = "/Library/PrivilegedHelperTools/com.lucid.helper"

    private init() {
        checkHelperInstalled()
        if isHelperInstalled {
            Task { await connect() }
        }
    }

    func checkHelperInstalled() {
        isHelperInstalled = FileManager.default.fileExists(atPath: helperPath)
    }

    func installHelper() {
        // Resources are in Contents/Resources/ inside app bundle
        let bundlePath = Bundle.main.bundlePath
        let scriptPath = "\(bundlePath)/Contents/Resources/install-helper.sh"
        runInstallScript(at: scriptPath)
    }

    private func escapeForAppleScript(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func runInstallScript(at path: String) {
        let escapedPath = escapeForAppleScript(path)
        let script = """
        do shell script "\(escapedPath)" with administrator privileges
        """

        var error: NSDictionary?
        if let appleScript = NSAppleScript(source: script) {
            appleScript.executeAndReturnError(&error)
            if error == nil {
                checkHelperInstalled()
                if isHelperInstalled {
                    Task { await connect() }
                }
            }
        }
    }

    func uninstallHelper() {
        // Re-enable sleep, then bootout and remove helper
        let script = """
        do shell script "pmset -a disablesleep 0; launchctl bootout system/com.lucid.helper 2>/dev/null; rm -f /Library/PrivilegedHelperTools/com.lucid.helper /Library/LaunchDaemons/com.lucid.helper.plist" with administrator privileges
        """

        var error: NSDictionary?
        if let appleScript = NSAppleScript(source: script) {
            appleScript.executeAndReturnError(&error)
            if error == nil {
                connection?.invalidate()
                connection = nil
                isConnected = false
                checkHelperInstalled()
                // Update app state
                AppState.shared.isActive = false
                AppState.shared.activationEndTime = nil
            }
        }
    }

    private func connect() async {
        connection = NSXPCConnection(machServiceName: serviceName, options: .privileged)
        connection?.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)

        connection?.invalidationHandler = { [weak self] in
            Task { @MainActor in
                self?.isConnected = false
                self?.checkHelperInstalled()
                guard self?.isHelperInstalled == true else { return }
                try? await Task.sleep(for: .seconds(2))
                await self?.connect()
            }
        }

        connection?.interruptionHandler = { [weak self] in
            Task { @MainActor in
                self?.isConnected = false
                self?.checkHelperInstalled()
                guard self?.isHelperInstalled == true else { return }
                try? await Task.sleep(for: .seconds(2))
                await self?.connect()
            }
        }

        connection?.resume()

        // Verify connection with a test call
        let connected = await verifyConnection()
        isConnected = connected
    }

    private func verifyConnection() async -> Bool {
        await withCheckedContinuation { continuation in
            guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ _ in
                continuation.resume(returning: false)
            }) as? HelperProtocol else {
                continuation.resume(returning: false)
                return
            }
            proxy.getSleepPreventionStatus { _ in
                continuation.resume(returning: true)
            }
        }
    }

    func setSleepPrevention(enabled: Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            var resumed = false
            let resume: (Bool) -> Void = { value in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: value)
            }

            guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ _ in
                resume(false)
            }) as? HelperProtocol else {
                resume(false)
                return
            }

            proxy.setSleepPrevention(enabled: enabled) { success, _ in
                resume(success)
            }
        }
    }

    func sleepDisplayNow() async -> Bool {
        await withCheckedContinuation { continuation in
            var resumed = false
            let resume: (Bool) -> Void = { value in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: value)
            }

            guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ _ in
                resume(false)
            }) as? HelperProtocol else {
                resume(false)
                return
            }

            proxy.sleepDisplayNow { success, _ in
                resume(success)
            }
        }
    }

    func getSleepPreventionStatus() async -> Bool {
        await withCheckedContinuation { continuation in
            var resumed = false
            let resume: (Bool) -> Void = { value in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: value)
            }

            guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ _ in
                resume(false)
            }) as? HelperProtocol else {
                resume(false)
                return
            }

            proxy.getSleepPreventionStatus { isEnabled in
                resume(isEnabled)
            }
        }
    }
}
