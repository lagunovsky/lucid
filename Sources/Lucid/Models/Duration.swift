import Foundation

enum Duration: String, CaseIterable, Identifiable {
    case minutes15 = "15 Minutes"
    case minutes30 = "30 Minutes"
    case minutes45 = "45 Minutes"
    case hour1 = "1 Hour"
    case hours4 = "4 Hours"
    case hours8 = "8 Hours"
    case hours12 = "12 Hours"
    case indefinitely = "Indefinitely"

    var id: String { rawValue }

    var seconds: TimeInterval? {
        switch self {
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .minutes45: return 45 * 60
        case .hour1: return 60 * 60
        case .hours4: return 4 * 60 * 60
        case .hours8: return 8 * 60 * 60
        case .hours12: return 12 * 60 * 60
        case .indefinitely: return nil
        }
    }

    var shortLabel: String {
        switch self {
        case .minutes15: return "15m"
        case .minutes30: return "30m"
        case .minutes45: return "45m"
        case .hour1: return "1h"
        case .hours4: return "4h"
        case .hours8: return "8h"
        case .hours12: return "12h"
        case .indefinitely: return "Always"
        }
    }
}
