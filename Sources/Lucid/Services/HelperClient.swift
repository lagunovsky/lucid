import AppKit
import Foundation
import os.log
import Shared

@MainActor
class HelperClient: ObservableObject {
    static let shared = HelperClient()
    private let logger = Logger(subsystem: "com.lagunovsky.lucid", category: "HelperClient")

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var isHelperInstalled: Bool = false
    /// The installed helper was built from a different version than the one bundled with the app.
    @Published private(set) var isHelperOutdated: Bool = false

    /// The helper is missing or outdated, so the UI should offer to (re)install it.
    var needsInstall: Bool { !isHelperInstalled || isHelperOutdated }

    /// Longer than the helper's own pmset timeout, so a slow pmset isn't reported as a failure
    /// while the helper still applies it.
    private let xpcTimeout: TimeInterval = 6.0
    private let minReconnectDelay: TimeInterval = 2
    private let maxReconnectDelay: TimeInterval = 60
    private var reconnectDelay: TimeInterval = 2
    private var reconnectTask: Task<Void, Never>?
    private var connection: NSXPCConnection?

    private init() {
        checkHelperInstalled()
        if isHelperInstalled {
            Task { await connect() }
        }
    }

    func checkHelperInstalled() {
        isHelperInstalled = FileManager.default.fileExists(atPath: HelperConstants.helperPath)
    }

    // MARK: - Install / Uninstall

    func installHelper() {
        // Launched straight from Downloads, macOS runs the app from a temporary read-only copy.
        // The helper would record that path, which disappears after a reboot.
        if Bundle.main.bundlePath.contains("/AppTranslocation/") {
            showError("Move Lucid to Applications first",
                      "Lucid is running from a temporary location. Move it to the Applications folder, open it again and then install the helper.")
            return
        }
        guard runPrivileged(script: "install-helper.sh", failureTitle: "Couldn't install the helper") else { return }
        checkHelperInstalled()
        if isHelperInstalled {
            Task { await connect() }
        }
    }

    func uninstallHelper() {
        guard runPrivileged(script: "uninstall-helper.sh", failureTitle: "Couldn't uninstall the helper") else { return }
        disconnect()
        isHelperOutdated = false
        checkHelperInstalled()
    }

    /// Runs a script from the app bundle as root, behind the standard admin password prompt.
    private func runPrivileged(script name: String, failureTitle: String) -> Bool {
        guard let path = Bundle.main.path(forResource: name, ofType: nil) else {
            logger.error("\(name, privacy: .public) not found in app bundle")
            showError(failureTitle, "\(name) is missing from the app bundle.")
            return false
        }

        // `quoted form of` shell-quotes the path, which may contain spaces ("Lucid 2.app").
        let escapedPath = path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script (quoted form of \"\(escapedPath)\") with administrator privileges"

        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return true }

        let userCancelled = (error[NSAppleScript.errorNumber] as? Int) == -128
        if !userCancelled {
            let message = error[NSAppleScript.errorMessage] as? String ?? "Unknown error"
            logger.error("\(name, privacy: .public) failed: \(message, privacy: .public)")
            showError(failureTitle, message)
        }
        return false
    }

    private func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Connection

    private func connect() async {
        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownConnection()

        let newConnection = NSXPCConnection(machServiceName: HelperConstants.serviceName, options: .privileged)
        newConnection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)

        // Handlers run on an XPC queue and may arrive after the connection was replaced.
        let handleLoss: () -> Void = { [weak self, weak newConnection] in
            Task { @MainActor in
                guard let self, let newConnection, self.connection === newConnection else { return }
                self.connectionLost()
            }
        }
        newConnection.invalidationHandler = handleLoss
        newConnection.interruptionHandler = handleLoss
        connection = newConnection
        newConnection.resume()

        let reachable = await verifyConnection()
        // Replaced or torn down (e.g. uninstalled) while waiting for the reply
        guard connection === newConnection else { return }
        guard reachable else {
            connectionLost()
            return
        }

        let version = await fetchVersion()
        guard connection === newConnection else { return }
        isHelperOutdated = version != HelperConstants.helperVersion
        if isHelperOutdated {
            logger.warning("Helper version \(version ?? 0) differs from bundled \(HelperConstants.helperVersion)")
        }

        reconnectDelay = minReconnectDelay
        isConnected = true
    }

    private func connectionLost() {
        tearDownConnection()
        checkHelperInstalled()
        guard isHelperInstalled else { return }
        scheduleReconnect()
    }

    /// Exponential backoff, so a helper that keeps failing doesn't cause a reconnect every two seconds.
    private func scheduleReconnect() {
        guard reconnectTask == nil else { return }
        let delay = reconnectDelay
        reconnectDelay = min(reconnectDelay * 2, maxReconnectDelay)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            await self.connect()
        }
    }

    private func disconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        tearDownConnection()
    }

    private func tearDownConnection() {
        if let connection {
            connection.invalidationHandler = nil
            connection.interruptionHandler = nil
            connection.invalidate()
        }
        connection = nil
        isConnected = false
    }

    // MARK: - Calls

    private func withTimeout<T>(
        seconds: TimeInterval,
        defaultValue: T,
        operation: @escaping (@escaping (T) -> Void) -> Void
    ) async -> T {
        await withCheckedContinuation { continuation in
            let lock = NSLock()
            var didResume = false

            let resumeOnce: (T) -> Void = { value in
                lock.lock()
                defer { lock.unlock() }
                guard !didResume else { return }
                didResume = true
                continuation.resume(returning: value)
            }

            operation(resumeOnce)

            Task {
                try? await Task.sleep(for: .seconds(seconds))
                resumeOnce(defaultValue)
            }
        }
    }

    private func withProxy<T>(
        defaultValue: T,
        timeout: TimeInterval? = nil,
        operation: @escaping (HelperProtocol, @escaping (T) -> Void) -> Void
    ) async -> T {
        let timeoutSeconds = timeout ?? xpcTimeout
        return await withTimeout(seconds: timeoutSeconds, defaultValue: defaultValue) { [weak self] resume in
            guard let self else {
                resume(defaultValue)
                return
            }
            guard let proxy = self.connection?.remoteObjectProxyWithErrorHandler({ _ in
                resume(defaultValue)
            }) as? HelperProtocol else {
                resume(defaultValue)
                return
            }
            operation(proxy, resume)
        }
    }

    private func verifyConnection() async -> Bool {
        await withProxy(defaultValue: false) { proxy, resume in
            proxy.getSleepPreventionStatus { _ in
                resume(true)
            }
        }
    }

    /// nil if the helper doesn't answer, which also covers helpers that predate `getVersion`.
    private func fetchVersion() async -> Int? {
        await withProxy(defaultValue: Int?.none) { proxy, resume in
            proxy.getVersion { version in
                resume(version)
            }
        }
    }

    func setSleepPrevention(enabled: Bool) async -> Bool {
        await withProxy(defaultValue: false) { proxy, resume in
            proxy.setSleepPrevention(enabled: enabled) { success, _ in
                resume(success)
            }
        }
    }

    func sleepDisplayNow() async -> Bool {
        await withProxy(defaultValue: false) { proxy, resume in
            proxy.sleepDisplayNow { success, _ in
                resume(success)
            }
        }
    }

    /// Blocks until the helper replies, so the call completes before the process exits.
    /// Used from applicationWillTerminate; the helper also restores sleep on its own
    /// once the connection drops, so this is the fast path, not the only one.
    func setSleepPreventionSync(enabled: Bool) {
        guard let proxy = connection?.synchronousRemoteObjectProxyWithErrorHandler({ _ in }) as? HelperProtocol else {
            return
        }
        proxy.setSleepPrevention(enabled: enabled) { _, _ in }
    }
}
