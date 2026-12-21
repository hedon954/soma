import SwiftUI

struct WorkoutRecordHeaderChips: View {
    let targetKind: String?
    let side: String?
    var selectedSideMode: WorkoutRecordSideMode?
    var onSelectSideMode: ((WorkoutRecordSideMode) -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            if let targetKind {
                chip(targetKind)
            }
            if let side {
                if let onSelectSideMode {
                    Menu {
                        ForEach(WorkoutRecordSideMode.allCases) { mode in
                            Button {
                                onSelectSideMode(mode)
                            } label: {
                                if mode == selectedSideMode {
                                    Label(mode.displayName, systemImage: "checkmark")
                                } else {
                                    Text(mode.displayName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(side)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            AppTheme.insetBackground,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                    .accessibilityLabel("修改本次做法，当前：\(side)")
                    .accessibilityIdentifier("inline-workout-side-mode-picker")
                } else {
                    chip(side)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func chip(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(
                AppTheme.insetBackground,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
    }
}

/// 聊天已保存记录：各组都相同时为 `60 秒 · 自重 · 间歇 60 秒`，右侧 `× 3`。
struct WorkoutCompactRecordRunView: View {
    let target: String
    let weight: String
    let rest: String?
    let runCount: Int

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(summary)
                .font(.subheadline.monospacedDigit())
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            WorkoutRunCountLabel(count: runCount)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: AppTheme.minimumTapTarget)
        .background(
            AppTheme.insetBackground,
            in: RoundedRectangle(
                cornerRadius: AppTheme.controlRadius,
                style: .continuous
            )
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-compact-inline-run")
        .accessibilityLabel(summary)
    }

    private var summary: String {
        var parts = [target, weight]
        if let rest {
            parts.append(rest)
        }
        return parts.joined(separator: " · ")
    }
}

struct WorkoutCompactMetricDivider: View {
    var body: some View {
        Text("·")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

struct WorkoutCompactGroupCountLabel: View {
    let count: Int

    var body: some View {
        WorkoutRunCountLabel(count: count)
    }
}

struct WorkoutRunCountLabel: View {
    let count: Int

    var body: some View {
        if count > 1 {
            Text("× \(count)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityLabel("连续 \(count) 组")
                .accessibilityIdentifier("workout-run-count-\(count)")
        }
    }
}

struct WorkoutRunCountEditor: View {
    @Binding var draft: WorkoutRecordDraft
    let representativeGroupID: UUID
    let count: Int
    var defersInput = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text("×")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            WorkoutNumericField(
                text: countBinding,
                accessibilityLabel: "组数",
                unit: "",
                decimal: false,
                inline: true,
                defersInput: defersInput,
                validRange: 1 ... 100
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-run-count-editor")
        .accessibilityValue("\(count)")
    }

    private var countBinding: Binding<String> {
        Binding(
            get: { String(count) },
            set: { newValue in
                guard let value = Int(newValue) else { return }
                draft.setRunCount(value, representativeGroupID: representativeGroupID)
            }
        )
    }
}
