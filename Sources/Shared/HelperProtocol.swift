import Foundation

@objc public protocol HelperProtocol {
    func setSleepPrevention(enabled: Bool, withReply reply: @escaping (Bool, String?) -> Void)
    func sleepDisplayNow(withReply reply: @escaping (Bool, String?) -> Void)
    func getSleepPreventionStatus(withReply reply: @escaping (Bool) -> Void)
    func getVersion(withReply reply: @escaping (Int) -> Void)
    /// Restores sleep and exits; launchd relaunches the helper on the next request.
    func quit(withReply reply: @escaping () -> Void)
}
