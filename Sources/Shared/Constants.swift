import Foundation

public enum HelperConstants {
    public static let serviceName = "com.lagunovsky.lucid.helper"
    /// Launchd plist inside the app bundle, in Contents/Library/LaunchDaemons
    public static let daemonPlistName = "com.lagunovsky.lucid.helper.plist"
    public static let appBundleId = "com.lagunovsky.lucid"

    /// Bump whenever the helper's behavior or XPC protocol changes. On mismatch the app asks
    /// the running helper to quit, and launchd starts the binary bundled with the app instead.
    public static let helperVersion = 6
}
