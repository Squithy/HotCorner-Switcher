import SwiftUI

/// Visual 2x2 macOS screen preview showing or editing all 4 Hot Corners.
struct HotCornerGridView: View {
    @Binding var configuration: HotCornerConfiguration
    var isEditable: Bool = true
    var compact: Bool = false

    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            HStack(spacing: compact ? 8 : 12) {
                cornerCard(for: .topLeft)
                cornerCard(for: .topRight)
            }

            if !compact {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(.quaternary.opacity(0.45))
                        .frame(height: 54)
                        .overlay {
                            VStack(spacing: 2) {
                                Image(systemName: "macdisplay")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                Text("Screen Area")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                }
            }

            HStack(spacing: compact ? 8 : 12) {
                cornerCard(for: .bottomLeft)
                cornerCard(for: .bottomRight)
            }
        }
    }

    @ViewBuilder
    private func cornerCard(for position: HotCornerPosition) -> some View {
        let spec = configuration[position]
        if isEditable {
            EditableCornerCard(
                position: position,
                spec: Binding(
                    get: { configuration[position] },
                    set: { configuration[position] = $0 }
                )
            )
        } else {
            ReadOnlyCornerCard(position: position, spec: spec, compact: compact)
        }
    }
}

private struct ReadOnlyCornerCard: View {
    let position: HotCornerPosition
    let spec: CornerSpec
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            HStack(spacing: 4) {
                Text(position.displayName)
                    .font(compact ? .caption2 : .caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: spec.symbolName)
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(spec.isDisabled ? Color.secondary : Color.accentColor)
            }

            Text(spec.displayTitle)
                .font(compact ? .caption : .callout)
                .fontWeight(spec.isDisabled ? .regular : .medium)
                .foregroundStyle(spec.isDisabled ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(compact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(spec.isDisabled ? Color.secondary.opacity(0.08) : Color.accentColor.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(spec.isDisabled ? Color.secondary.opacity(0.18) : Color.accentColor.opacity(0.35), lineWidth: 1)
        )
    }
}

private struct EditableCornerCard: View {
    let position: HotCornerPosition
    @Binding var spec: CornerSpec

    private var availableActions: [HotCornerAction] {
        var actions = HotCornerAction.selectableCases
        if let current = spec.knownAction, !actions.contains(current) {
            actions.append(current)
        }
        return actions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(position.displayName, systemImage: spec.symbolName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(spec.isDisabled ? Color.secondary : Color.primary)
                Spacer()
                if !spec.isDisabled && !spec.modifiers.symbols.isEmpty {
                    Text(spec.modifiers.symbols)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                }
            }

            Picker("Action", selection: Binding(
                get: { spec.normalizedActionCode },
                set: { newCode in
                    spec.actionCode = newCode
                    if newCode == HotCornerAction.disabled.rawValue {
                        spec.modifiersRaw = 0
                    }
                }
            )) {
                ForEach(availableActions) { action in
                    Text(action.displayName).tag(action.rawValue)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            if !spec.isDisabled {
                HStack(spacing: 6) {
                    Text("Modifiers:")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    modifierToggle("⌘", flag: .command)
                    modifierToggle("⌥", flag: .option)
                    modifierToggle("⌃", flag: .control)
                    modifierToggle("⇧", flag: .shift)
                    Spacer()
                }
            } else {
                Text("No action triggered")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(height: 20)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(spec.isDisabled ? Color.secondary.opacity(0.06) : Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(spec.isDisabled ? Color.secondary.opacity(0.18) : Color.accentColor.opacity(0.32), lineWidth: 1)
        )
    }

    private func modifierToggle(_ label: String, flag: HotCornerModifiers) -> some View {
        let isOn = spec.modifiers.contains(flag)
        return Button {
            var mods = spec.modifiers
            if isOn {
                mods.remove(flag)
            } else {
                mods.insert(flag)
            }
            spec.modifiers = mods
        } label: {
            Text(label)
                .font(.caption.weight(.medium))
                .frame(width: 22, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isOn ? Color.accentColor : Color.secondary.opacity(0.15))
                )
                .foregroundStyle(isOn ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .help("Hold \(label) while moving to \(position.displayName)")
    }
}
