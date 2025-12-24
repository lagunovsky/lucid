import Foundation
import os.log
import Shared

class HelperTool: NSObject, HelperProtocol {
    private let logger = Logger(subsystem: HelperConstants.serviceName, category: "HelperTool")

    func setSleepPrevention(enabled: Bool, withReply reply: @escaping (Bool, String?) -> Void) {
        let value = enabled ? "1" : "0"
        let result = runPmset(arguments: ["-a", "disablesleep", value])
        reply(result.success, result.error)
    }

    func sleepDisplayNow(withReply reply: @escaping (Bool, String?) -> Void) {
        let result = runPmset(arguments: ["displaysleepnow"])
        reply(result.success, result.error)
    }

    func getSleepPreventionStatus(withReply reply: @escaping (Bool) -> Void) {
        let result = runPmset(arguments: ["-g"])

        if result.success, let output = result.output {
            // Parse output for "SleepDisabled" line and check if value is 1
            // Format: " SleepDisabled        1"
            for line in output.components(separatedBy: "\n") {
                if line.contains("SleepDisabled") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    let isDisabled = trimmed.hasSuffix("1")
                    reply(isDisabled)
                    return
                }
            }
            reply(false)
        } else {
            reply(false)
        }
    }

    private func runPmset(arguments: [String]) -> (success: Bool, output: String?, error: String?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()

            // Wait with timeout
            let workItem = DispatchWorkItem { process.waitUntilExit() }
            DispatchQueue.global().async(execute: workItem)
            let result = workItem.wait(timeout: .now() + 5.0)

            if result == .timedOut {
                process.terminate()
                logger.error("pmset timed out")
                return (false, nil, "Process timed out")
            }

            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()

            let output = String(data: outputData, encoding: .utf8)
            let error = String(data: errorData, encoding: .utf8)

            let success = process.terminationStatus == 0
            if !success {
                logger.error("pmset failed with status \(process.terminationStatus): \(error ?? "no error output")")
            }
            return (success, output, error?.isEmpty == false ? error : nil)
        } catch {
            logger.error("Failed to run pmset: \(error.localizedDescription)")
            return (false, nil, error.localizedDescription)
        }
    }
}
