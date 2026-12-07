import SwiftUI

// MARK: - Duration Content

struct DurationContentView: View {
    @ObservedObject private var appState = AppState.shared
    private var sleepManager: SleepManager { SleepManager.shared }

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Duration.allCases) { duration in
                DurationButton(
                    duration: duration,
                    isSelected: appState.selectedDuration == duration,
                    action: { sleepManager.setDuration(duration) }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

struct DurationButton: View {
    let duration: Duration
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(duration.shortLabel)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(backgroundColor)
                )
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var backgroundColor: Color {
        if isSelected {
            return Color.accentColor
        } else if isHovered {
            return Color.secondary.opacity(0.25)
        } else {
            return Color.secondary.opacity(0.15)
        }
    }
}

// MARK: - Settings Content

struct SettingsContentView: View {
    @ObservedObject private var appState = AppState.shared
    @ObservedObject private var launchManager = LaunchAtLoginManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Launch at login", isOn: Binding(
                get: { launchManager.isEnabled },
                set: { launchManager.setEnabled($0) }
            ))
            Toggle("Prevent sleep at launch", isOn: $appState.activateAtLaunch)
            Toggle("Activate on power connect", isOn: $appState.activateOnPowerConnect)
            Toggle("Stop on power disconnect", isOn: $appState.deactivateOnDisconnect)
            HStack(spacing: 4) {
                Toggle("Overheat protection", isOn: $appState.overheatProtection)
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .help("A closed lid makes cooling less effective. With the lid closed and no external display, Lucid lets the Mac sleep if it stays overheated: 2 minutes at a critical level or 10 at a serious one.")
            }

            Divider()
                .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 10) {
                ThresholdRow(
                    label: "Low battery",
                    description: "Allow sleep when not charging",
                    value: $appState.lowThreshold,
                    range: 10...50,
                    step: 5
                )

                ThresholdRow(
                    label: "Critical battery",
                    description: "Allow sleep even when charging",
                    value: $appState.criticalThreshold,
                    range: 1...10
                )
            }
        }
        .toggleStyle(.checkbox)
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

struct ThresholdRow: View {
    let label: String
    let description: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text("\(value)%")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text(description)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)

            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { value = Int($0) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: Double(step)
            )
            .controlSize(.small)
        }
    }
}
