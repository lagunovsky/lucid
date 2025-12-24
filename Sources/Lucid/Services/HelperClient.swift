import Foundation
import os.log
import Shared

@MainActor
class HelperClient: ObservableObject {
    static let shared = HelperClient()
    private let logger = Logger(subsystem: "com.lucid", category: "HelperClient")

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var isHelperInstalled: Bool = false

    private let xpcTimeout: TimeInterval = 3.0

    private let connectionLock = NSLock()
    nonisolated(unsafe) private var _connection: NSXPCConnection?

    private var connection: NSXPCConnection? {
        get {
            connectionLock.lock()
            defer { connectionLock.unlock() }
            return _connection
        }
        set {
            connectionLock.lock()
            defer { connectionLock.unlock() }
            _connection = newValue
        }
    }

    private init() {
        checkHelperInstalled()
        if isHelperInstalled {
            Task { await connect() }
        }
    }

    func checkHelperInstalled() {
        isHelperInstalled = FileManager.default.fileExists(atPath: HelperConstants.helperPath)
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
        guard let appleScript = NSAppleScript(source: script) else {
            logger.error("Failed to create AppleScript for helper installation")
            return
        }

        appleScript.executeAndReturnError(&error)
        if let error = error {
            let errorMessage = error[NSAppleScript.errorMessage] as? String ?? "Unknown error"
            logger.error("Helper installation failed: \(errorMessage)")
            return
        }

        checkHelperInstalled()
        if isHelperInstalled {
            Task { await connect() }
        }
    }

    func uninstallHelper() {
        // Re-enable sleep, then bootout and remove helper
        let serviceName = HelperConstants.serviceName
        let helperPath = HelperConstants.helperPath
        let plistPath = HelperConstants.plistPath
        let script = """
        do shell script "pmset -a disablesleep 0; launchctl bootout system/\(serviceName) 2>/dev/null; rm -f '\(helperPath)' '\(plistPath)'" with administrator privileges
        """

        var error: NSDictionary?
        guard let appleScript = NSAppleScript(source: script) else {
            logger.error("Failed to create AppleScript for helper uninstallation")
            return
        }

        appleScript.executeAndReturnError(&error)
        if let error = error {
            let errorMessage = error[NSAppleScript.errorMessage] as? String ?? "Unknown error"
            logger.error("Helper uninstallation failed: \(errorMessage)")
            return
        }

        connection?.invalidate()
        connection = nil
        isConnected = false
        checkHelperInstalled()
        // Update app state
        AppState.shared.isActive = false
        AppState.shared.activationEndTime = nil
    }

    private func connect() async {
        connection = NSXPCConnection(machServiceName: HelperConstants.serviceName, options: .privileged)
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

    func getSleepPreventionStatus() async -> Bool {
        await withProxy(defaultValue: false) { proxy, resume in
            proxy.getSleepPreventionStatus { isEnabled in
                resume(isEnabled)
            }
        }
    }

    /// Synchronous version for use in applicationWillTerminate
    nonisolated func setSleepPreventionSync(enabled: Bool) {
        let semaphore = DispatchSemaphore(value: 0)

        connectionLock.lock()
        let conn = _connection
        connectionLock.unlock()

        guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
            semaphore.signal()
        }) as? HelperProtocol else {
            return
        }

        proxy.setSleepPrevention(enabled: enabled) { _, _ in
            semaphore.signal()
        }

        _ = semaphore.wait(timeout: .now() + 2.0)
    }
}
