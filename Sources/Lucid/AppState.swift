import Foundation
import Combine
import SwiftUI

@MainActor
class AppState: ObservableObject {
    static let shared = AppState()

    private var saveTimers: [String: Timer] = [:]
    private let debounceInterval: TimeInterval = 0.3

    private func debounceSave(key: String, action: @escaping () -> Void) {
        saveTimers[key]?.invalidate()
        saveTimers[key] = Timer.scheduledTimer(withTimeInterval: debounceInterval, repeats: false) { _ in
            action()
        }
    }

    // MARK: - Sleep Prevention State
    @Published var isActive: Bool = false
    @Published var activationEndTime: Date? {
        didSet {
            if let date = activationEndTime {
                UserDefaults.standard.set(date, forKey: "activationEndTime")
            } else {
                UserDefaults.standard.removeObject(forKey: "activationEndTime")
            }
        }
    }

    // MARK: - System State
    @Published var batteryLevel: Int = 100
    @Published var isOnACPower: Bool = true
    @Published var isCharging: Bool = false
    @Published var hasExternalDisplay: Bool = false
    @Published var isLidClosed: Bool = false

    // MARK: - Settings (persisted)
    @Published var selectedDuration: Duration {
        didSet { UserDefaults.standard.set(selectedDuration.rawValue, forKey: "selectedDuration") }
    }
    @Published var criticalThreshold: Int {
        didSet {
            // Ensure critical < low
            if criticalThreshold >= lowThreshold {
                criticalThreshold = max(1, lowThreshold - 1)
            }
            debounceSave(key: "criticalThreshold") {
                UserDefaults.standard.set(self.criticalThreshold, forKey: "criticalThreshold")
            }
        }
    }
    @Published var lowThreshold: Int {
        didSet {
            // Ensure low > critical
            if lowThreshold <= criticalThreshold {
                lowThreshold = min(50, criticalThreshold + 1)
            }
            debounceSave(key: "lowThreshold") {
                UserDefaults.standard.set(self.lowThreshold, forKey: "lowThreshold")
            }
        }
    }
    @Published var activateAtLaunch: Bool {
        didSet { UserDefaults.standard.set(activateAtLaunch, forKey: "activateAtLaunch") }
    }
    @Published var activateOnPowerConnect: Bool {
        didSet { UserDefaults.standard.set(activateOnPowerConnect, forKey: "activateOnPowerConnect") }
    }
    @Published var deactivateOnDisconnect: Bool {
        didSet { UserDefaults.standard.set(deactivateOnDisconnect, forKey: "deactivateOnDisconnect") }
    }

    // MARK: - UI State (persisted)
    var durationSectionExpanded: Bool {
        get { UserDefaults.standard.bool(forKey: "durationSectionExpanded") }
        set { UserDefaults.standard.set(newValue, forKey: "durationSectionExpanded") }
    }
    var settingsSectionExpanded: Bool {
        get { UserDefaults.standard.bool(forKey: "settingsSectionExpanded") }
        set { UserDefaults.standard.set(newValue, forKey: "settingsSectionExpanded") }
    }

    // MARK: - Helper Connection
    @Published var isHelperConnected: Bool = false

    private init() {
        let defaults = UserDefaults.standard

        // Load persisted settings
        if let durationRaw = defaults.string(forKey: "selectedDuration"),
           let duration = Duration(rawValue: durationRaw) {
            self.selectedDuration = duration
        } else {
            self.selectedDuration = .indefinitely
        }

        let savedCritical = defaults.integer(forKey: "criticalThreshold")
        self.criticalThreshold = savedCritical > 0 ? savedCritical : 5

        let savedLow = defaults.integer(forKey: "lowThreshold")
        self.lowThreshold = savedLow > 0 ? savedLow : 20

        self.activateAtLaunch = defaults.bool(forKey: "activateAtLaunch")
        self.activateOnPowerConnect = defaults.object(forKey: "activateOnPowerConnect") as? Bool ?? true
        self.deactivateOnDisconnect = defaults.bool(forKey: "deactivateOnDisconnect")

        // Restore activation end time if still in future
        if let savedEndTime = defaults.object(forKey: "activationEndTime") as? Date {
            if savedEndTime > Date() {
                self.activationEndTime = savedEndTime
            } else {
                defaults.removeObject(forKey: "activationEndTime")
            }
        }
    }

    func toggle() {
        isActive.toggle()
    }

    var statusText: String {
        isActive ? "Preventing Sleep" : "Sleep Allowed"
    }

    var powerSourceText: String {
        isOnACPower ? "AC Power" : "Battery Power"
    }

    var displayText: String {
        hasExternalDisplay ? "External" : "Built-in"
    }

    var lidText: String {
        isLidClosed ? "Closed" : "Open"
    }

    var activeUntilText: String? {
        guard let endTime = activationEndTime else { return nil }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return "Active Until \(formatter.string(from: endTime))"
    }

    var remainingTimeText: String? {
        guard let endTime = activationEndTime else { return nil }
        let remaining = endTime.timeIntervalSinceNow
        guard remaining > 0 else { return nil }

        let minutes = Int(remaining / 60)
        if minutes >= 60 {
            let hours = minutes / 60
            let mins = minutes % 60
            if mins == 0 {
                return "\(hours)h left"
            }
            return "\(hours)h \(mins)m left"
        } else {
            return "\(minutes)m left"
        }
    }
}
