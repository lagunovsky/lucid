import Foundation

public enum HelperConstants {
    public static let serviceName = "com.lagunovsky.lucid.helper"
    public static let helperPath = "/Library/PrivilegedHelperTools/com.lagunovsky.lucid.helper"
    public static let plistPath = "/Library/LaunchDaemons/com.lagunovsky.lucid.helper.plist"
    public static let appBundleId = "com.lagunovsky.lucid"

    /// Bump whenever the helper's behavior or XPC protocol changes.
    /// The app compares it with the installed helper and offers an update on mismatch.
    public static let helperVersion = 3
}
