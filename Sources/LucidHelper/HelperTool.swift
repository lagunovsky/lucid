import Foundation
import notify
import os.log
import Shared

private let logger = Logger(subsystem: HelperConstants.serviceName, category: "HelperTool")

// MARK: - pmset

enum Pmset {
    struct Result {
        let success: Bool
        let output: String?
        let error: String?
    }

    static func run(_ arguments: [String], timeout: TimeInterval = 5.0) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            logger.error("Failed to run pmset: \(error.localizedDescription, privacy: .public)")
            return Result(success: false, output: nil, error: error.localizedDescription)
        }

        let exited = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            process.waitUntilExit()
            exited.signal()
        }
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            logger.error("pmset \(arguments.joined(separator: " "), privacy: .public) timed out")
            return Result(success: false, output: nil, error: "Process timed out")
        }

        let output = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        let error = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)

        let success = process.terminationStatus == 0
        if !success {
            logger.error("pmset failed with status \(process.terminationStatus): \(error ?? "no error output", privacy: .public)")
        }
        return Result(success: success, output: output, error: error?.isEmpty == false ? error : nil)
    }

    /// The current `disablesleep` value, or nil if pmset could not be read.
    static func isSleepDisabled() -> Bool? {
        let result = run(["-g"])
        guard result.success, let output = result.output else { return nil }
        // Format: " SleepDisabled        1"
        let line = output.components(separatedBy: "\n").first { $0.contains("SleepDisabled") }
        return line?.trimmingCharacters(in: .whitespaces).hasSuffix("1") ?? false
    }
}

// MARK: - Sleep Controller

/// Owns the `disablesleep` flag. It is a persistent system setting that survives app crashes
/// and reboots, so it is derived from live connections here: sleep is prevented while at least
/// one connected client asks for it. When that client goes away (quit, crash, kill -9), sleep is
/// restored. Neither a dead app nor an idle connection from some other process can hold it.
final class SleepController {
    static let shared = SleepController()

    /// Serializes client bookkeeping with every `disablesleep` write.
    private let lock = NSLock()
    /// Connected clients and whether each one wants sleep prevented.
    private var clients: [UUID: Bool] = [:]
    private var prefsChangeToken = NOTIFY_TOKEN_INVALID

    /// Other tools write `disablesleep` too (keep-awake features of cleanup apps, a manual
    /// `pmset`). powerd posts this after any power settings change, so a reset while a client
    /// still wants prevention is undone before the lid closes.
    func watchForExternalChanges() {
        notify_register_dispatch(
            "com.apple.system.powermanagement.prefschange",
            &prefsChangeToken,
            DispatchQueue.global()
        ) { [weak self] _ in
            self?.reapplyIfReset()
        }
    }

    private func reapplyIfReset() {
        lock.lock()
        defer { lock.unlock() }
        guard clients.values.contains(true), Pmset.isSleepDisabled() == false else { return }
        logger.notice("disablesleep was reset by another process, setting it again")
        _ = apply()
    }

    func register() -> UUID {
        lock.lock()
        defer { lock.unlock() }
        let id = UUID()
        clients[id] = false
        return id
    }

    /// Idempotent: invalidation and interruption may both fire for the same connection.
    func unregister(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard let wanted = clients.removeValue(forKey: id), wanted else { return }
        logger.notice("Client that prevented sleep disconnected")
        _ = apply()
    }

    func setPreventsSleep(_ prevents: Bool, for id: UUID) -> Pmset.Result {
        lock.lock()
        defer { lock.unlock() }
        clients[id] = prevents
        return apply()
    }

    /// Unconditional reset, for when client state is meaningless: at startup (a set flag is a
    /// leftover from a crash or power loss) and right before the helper exits.
    func restoreSleep() {
        lock.lock()
        defer { lock.unlock() }
        _ = Pmset.run(["-a", "disablesleep", "0"])
    }

    private func apply() -> Pmset.Result {
        let disabled = clients.values.contains(true)
        logger.notice("disablesleep \(disabled ? 1 : 0)")
        return Pmset.run(["-a", "disablesleep", disabled ? "1" : "0"])
    }
}

// MARK: - XPC Interface

/// One instance per connection, so requests are attributed to the client that sent them.
final class HelperTool: NSObject, HelperProtocol {
    private let clientID: UUID

    init(clientID: UUID) {
        self.clientID = clientID
    }

    func setSleepPrevention(enabled: Bool, withReply reply: @escaping (Bool, String?) -> Void) {
        let result = SleepController.shared.setPreventsSleep(enabled, for: clientID)
        reply(result.success, result.error)
    }

    func sleepDisplayNow(withReply reply: @escaping (Bool, String?) -> Void) {
        let result = Pmset.run(["displaysleepnow"])
        reply(result.success, result.error)
    }

    func getSleepPreventionStatus(withReply reply: @escaping (Bool) -> Void) {
        reply(Pmset.isSleepDisabled() ?? false)
    }

    func getVersion(withReply reply: @escaping (Int) -> Void) {
        reply(HelperConstants.helperVersion)
    }

    func quit(withReply reply: @escaping () -> Void) {
        logger.notice("Quit requested")
        reply()
        // Give the reply time to go out before the process disappears
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            SleepController.shared.restoreSleep()
            exit(0)
        }
    }
}
