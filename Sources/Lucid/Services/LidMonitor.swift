import Foundation
import IOKit
import IOKit.pwr_mgt
import os.log

/// kIOPMMessageClamshellStateChange from IOKit/pwr_mgt/IOPM.h:
/// iokit_family_msg(sub_iokit_powermanagement, 0x100) — the macro is not exposed to Swift.
private let clamshellStateChangeMessage: UInt32 = 0xE003_4100

private func clamshellInterestCallback(
    _ refcon: UnsafeMutableRawPointer?,
    _ service: io_service_t,
    _ messageType: UInt32,
    _ messageArgument: UnsafeMutableRawPointer?
) {
    guard messageType == clamshellStateChangeMessage, let refcon = refcon else { return }
    let monitor = Unmanaged<LidMonitor>.fromOpaque(refcon).takeUnretainedValue()
    Task { @MainActor in
        monitor.update()
    }
}

@MainActor
class LidMonitor: ObservableObject {
    static let shared = LidMonitor()

    @Published private(set) var isLidClosed: Bool = false

    private let logger = Logger(subsystem: "com.lagunovsky.lucid", category: "LidMonitor")

    private var rootDomain: io_service_t = IO_OBJECT_NULL
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = IO_OBJECT_NULL

    private init() {
        rootDomain = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        update()
        registerForNotifications()
    }

    deinit {
        if notifier != IO_OBJECT_NULL {
            IOObjectRelease(notifier)
        }
        if rootDomain != IO_OBJECT_NULL {
            IOObjectRelease(rootDomain)
        }
        if let port = notifyPort {
            IONotificationPortDestroy(port)
        }
    }

    /// Re-read the clamshell state from the IO registry.
    /// The registry is the source of truth — notifications only tell us when to look.
    /// Safe to call at any time, so a missed or duplicated notification cannot desync the state.
    func update() {
        let closed = getClamshellState()
        guard isLidClosed != closed else { return }

        isLidClosed = closed
        logger.notice("Lid \(closed ? "closed" : "opened", privacy: .public)")
    }

    // MARK: - Private

    private func registerForNotifications() {
        guard rootDomain != IO_OBJECT_NULL else {
            logger.error("IOPMrootDomain not found")
            return
        }

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            logger.error("Failed to create notification port")
            return
        }
        notifyPort = port

        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            IONotificationPortGetRunLoopSource(port).takeUnretainedValue(),
            .commonModes
        )

        let result = IOServiceAddInterestNotification(
            port,
            rootDomain,
            kIOGeneralInterest,
            clamshellInterestCallback,
            Unmanaged.passUnretained(self).toOpaque(),
            &notifier
        )

        if result != KERN_SUCCESS {
            logger.error("Failed to register clamshell notification: \(result)")
        }
    }

    private func getClamshellState() -> Bool {
        guard rootDomain != IO_OBJECT_NULL else { return false }

        guard let property = IORegistryEntryCreateCFProperty(
            rootDomain,
            kAppleClamshellStateKey as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }

        return (property as? Bool) ?? false
    }
}
