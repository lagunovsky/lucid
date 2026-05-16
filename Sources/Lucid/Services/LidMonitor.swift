import Foundation
import IOKit
import os.log

@MainActor
class LidMonitor: ObservableObject {
    static let shared = LidMonitor()

    @Published private(set) var isLidClosed: Bool = false

    private let logger = Logger(subsystem: "com.lagunovsky.lucid", category: "LidMonitor")

    // Log stream (primary)
    private var logProcess: Process?
    private var outputPipe: Pipe?
    private var isLogStreamActive = false
    private var logStreamStartTime: Date?

    // Polling fallback
    private var timer: Timer?
    private var currentInterval: TimeInterval = 0
    private let fastInterval: TimeInterval = 1.0
    private let slowInterval: TimeInterval = 10.0

    private var shouldMonitor = false
    private var hasExternalDisplay = false

    var onLidStateChanged: ((Bool) -> Void)?

    private init() {
        update()
    }

    deinit {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        logProcess?.terminate()
        timer?.invalidate()
    }

    /// Update monitoring based on current state
    func updatePolling(isActive: Bool, hasExternalDisplay: Bool) {
        self.hasExternalDisplay = hasExternalDisplay

        if hasExternalDisplay {
            // External display connected - lid closing handled by system
            shouldMonitor = false
            stopLogStream()
            stopPolling()
        } else if isActive {
            // No external display, sleep prevention active - need monitoring
            shouldMonitor = true
            startLogStream()
        } else {
            // No external display, inactive - slow polling for state tracking
            shouldMonitor = true
            stopLogStream()
            startPolling(interval: slowInterval)
        }
    }

    // MARK: - Log Stream (Primary)

    private func startLogStream() {
        guard !isLogStreamActive else { return }
        stopPolling()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "stream",
            "--predicate", "(sender == \"kernel\") AND (eventMessage CONTAINS \"Clamshell closed\" OR eventMessage CONTAINS \"Clamshell opened\")",
            "--style", "compact"
        ]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }

            if let output = String(data: data, encoding: .utf8) {
                Task { @MainActor in
                    self?.parseLogOutput(output)
                }
            }
        }

        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.handleLogStreamTermination()
            }
        }

        do {
            try process.run()
            logProcess = process
            outputPipe = pipe
            isLogStreamActive = true
            logStreamStartTime = Date()
            logger.info("Log stream started")
        } catch {
            logger.error("Failed to start log stream: \(error.localizedDescription)")
            // Fallback to polling
            startPolling(interval: fastInterval)
        }
    }

    private func stopLogStream() {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        logProcess?.terminate()
        logProcess = nil
        outputPipe = nil
        isLogStreamActive = false
    }

    private func parseLogOutput(_ output: String) {
        // Ignore buffered events from before stream started
        if let startTime = logStreamStartTime,
           Date().timeIntervalSince(startTime) < 2.0 {
            logger.debug("Ignoring buffered log events")
            return
        }

        let lines = output.components(separatedBy: "\n")
        for line in lines {
            if line.contains("Clamshell closed") {
                logger.info("Lid closed (log stream)")
                setLidState(closed: true)
            } else if line.contains("Clamshell opened") {
                logger.info("Lid opened (log stream)")
                setLidState(closed: false)
            }
        }
    }

    private func setLidState(closed: Bool) {
        guard isLidClosed != closed else { return }
        isLidClosed = closed
        onLidStateChanged?(closed)
    }

    private func handleLogStreamTermination() {
        isLogStreamActive = false
        logger.warning("Log stream terminated")

        // Restart or fallback to polling
        if shouldMonitor && !hasExternalDisplay {
            logger.info("Falling back to polling")
            startPolling(interval: fastInterval)
        }
    }

    // MARK: - Polling (Fallback)

    private func startPolling(interval: TimeInterval) {
        guard !isLogStreamActive else { return }

        // Skip if already polling at this interval
        if timer != nil && currentInterval == interval {
            return
        }

        stopPolling()
        currentInterval = interval

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.update()
            }
        }
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        logger.debug("Polling started with interval \(interval)s")
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
        currentInterval = 0
    }

    func update() {
        let previousState = isLidClosed
        isLidClosed = getClamshellState()

        if previousState != isLidClosed {
            onLidStateChanged?(isLidClosed)
        }
    }

    private func getClamshellState() -> Bool {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )

        guard service != IO_OBJECT_NULL else {
            return false
        }

        defer {
            IOObjectRelease(service)
        }

        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }

        return (property as? Bool) ?? false
    }
}
