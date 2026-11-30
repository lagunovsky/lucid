import AppKit
import Foundation
import os.log
import ServiceManagement
import Shared

@MainActor
class HelperClient: ObservableObject {
    static let shared = HelperClient()
    private let logger = Logger(subsystem: "com.lagunovsky.lucid", category: "HelperClient")

    enum HelperState {
        /// Not registered with the system
        case notInstalled
        /// Registered, waiting for the user to allow it in System Settings → Login Items
        case needsApproval
        /// Allowed; launchd starts it on demand
        case ready
    }

    @Published private(set) var helperState: HelperState = .notInstalled
    @Published private(set) var isConnected: Bool = false

    /// The UI should offer to install or allow the helper.
    var needsInstall: Bool { helperState != .ready }

    /// The daemon lives inside the app bundle: Contents/Library/LaunchDaemons + Contents/MacOS.
    private let service = SMAppService.daemon(plistName: HelperConstants.daemonPlistName)

    /// Longer than the helper's own pmset timeout, so a slow pmset isn't reported as a failure
    /// while the helper still applies it.
    private let xpcTimeout: TimeInterval = 6.0
    private let minReconnectDelay: TimeInterval = 2
    private let maxReconnectDelay: TimeInterval = 60
    private var reconnectDelay: TimeInterval = 2
    private var reconnectTask: Task<Void, Never>?
    private var connection: NSXPCConnection?
    private var approvalPollTimer: Timer?
    /// Set once we've asked an outdated helper to quit, so a mismatch can't cause a restart loop.
    private var didRestartOutdatedHelper = false

    private init() {
        refreshStatus()
    }

    // MARK: - Status

    /// SMAppService has no change notification, so this is called whenever the answer may have
    /// changed: at launch, when the panel opens, and periodically while waiting for approval.
    func refreshStatus() {
        let newState: HelperState
        switch service.status {
        case .enabled:
            newState = .ready
        case .requiresApproval:
            newState = .needsApproval
        case .notRegistered, .notFound:
            newState = .notInstalled
        @unknown default:
            newState = .notInstalled
        }

        guard newState != helperState else { return }
        logger.notice("Helper state: \(String(describing: newState), privacy: .public)")
        helperState = newState

        if newState == .ready {
            stopApprovalPolling()
            Task { await connect() }
        } else {
            disconnect()
        }
    }

    // MARK: - Install / Uninstall

    /// Registers the helper, or sends the user to System Settings if it's waiting for approval.
    func installHelper() {
        // Launched straight from Downloads, macOS runs the app from a temporary read-only copy
        // that disappears after a reboot, taking the registered helper with it.
        if Bundle.main.bundlePath.contains("/AppTranslocation/") {
            showError("Move Lucid to Applications first",
                      "Lucid is running from a temporary location. Move it to the Applications folder, open it again and then install the helper.")
            return
        }

        if helperState == .needsApproval {
            openLoginItemsSettings()
            return
        }

        do {
            try service.register()
        } catch {
            // Registering a helper that still needs approval reports an error too; the status tells which.
            refreshStatus()
            guard helperState == .needsApproval else {
                logger.error("Failed to register helper: \(error.localizedDescription, privacy: .public)")
                showError("Couldn't install the helper", error.localizedDescription)
                return
            }
        }

        refreshStatus()
        if helperState == .needsApproval {
            openLoginItemsSettings()
        }
    }

    func uninstallHelper() {
        Task {
            do {
                // launchd stops the helper with SIGTERM, and the helper restores sleep on its way out
                try await service.unregister()
            } catch {
                logger.error("Failed to unregister helper: \(error.localizedDescription, privacy: .public)")
                showError("Couldn't uninstall the helper", error.localizedDescription)
            }
            refreshStatus()
        }
    }

    private func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
        startApprovalPolling()
    }

    /// Picks up the approval soon after the user flips the switch in System Settings.
    private func startApprovalPolling() {
        approvalPollTimer?.invalidate()
        let deadline = Date().addingTimeInterval(10 * 60)
        approvalPollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshStatus()
                if Date() > deadline {
                    self.stopApprovalPolling()
                }
            }
        }
    }

    private func stopApprovalPolling() {
        approvalPollTimer?.invalidate()
        approvalPollTimer = nil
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
        if version == HelperConstants.helperVersion {
            didRestartOutdatedHelper = false
        } else if !didRestartOutdatedHelper {
            // After an app update the previous helper process is still running. Once it quits,
            // launchd starts the binary from the updated bundle on the next request.
            didRestartOutdatedHelper = true
            logger.notice("Helper version \(version ?? 0) differs from bundled \(HelperConstants.helperVersion), restarting it")
            await requestQuit()
            guard connection === newConnection else { return }
            connectionLost()
            return
        } else {
            logger.error("Helper still reports version \(version ?? 0) after restart, expected \(HelperConstants.helperVersion)")
        }

        reconnectDelay = minReconnectDelay
        isConnected = true
    }

    private func connectionLost() {
        tearDownConnection()
        refreshStatus()
        guard helperState == .ready else { return }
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

    private func requestQuit() async {
        _ = await withProxy(defaultValue: false) { proxy, resume in
            proxy.quit {
                resume(true)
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
    /// Used from applicationWillTerminate; the helper also drops this client's request on its own
    /// once the connection closes, so this is the fast path, not the only one.
    func setSleepPreventionSync(enabled: Bool) {
        guard let proxy = connection?.synchronousRemoteObjectProxyWithErrorHandler({ _ in }) as? HelperProtocol else {
            return
        }
        proxy.setSleepPrevention(enabled: enabled) { _, _ in }
    }
}
