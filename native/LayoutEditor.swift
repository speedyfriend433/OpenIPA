import SwiftUI

struct LayoutEditor: View {
    @Binding var profile: Profile
    @ViewState private var index = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose a control and click its target on the map. Changes apply on Play.")
                .foregroundStyle(.secondary)
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(profile.targets.indices, id: \.self) { i in
                        Button {
                            index = i
                        } label: {
                            Text(profile.actionLabel(i)).monospaced().frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 6).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .background(index == i ? Color.teal.opacity(0.22) : Color.clear, in: .rect(cornerRadius: 7))
                        .accessibilityAddTraits(index == i ? .isSelected : [])
                    }
                }.frame(width: 144)
                TargetMap(profile: $profile, index: index).frame(height: 220)
            }
            if index < 6 {
                bindingPickers(for: index)
            } else {
                Text("Move with WASD, the left stick or the D-pad. Adjust the drag distance with Stick reach.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                row("Horizontal", $profile.targets[index].x, 0.01...0.99)
                row("Vertical", $profile.targets[index].y, 0.01...0.99)
                row("Stick reach", $profile.radius, 0.02...0.3)
                GridRow {
                    Text("Title bar")
                    Slider(value: $profile.topInset, in: 0...100, step: 1).accessibilityLabel("Title bar height")
                    Text("\(Int(profile.topInset)) pt").monospacedDigit()
                }
            }
            HStack {
                Text("One pointer at a time. Mapping needs Accessibility access.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Reset layout") { profile = Profile(enabled: true) }
            }
        }
    }

    private func bindingPickers(for action: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                Picker("Key or mouse", selection: Binding(
                    get: { profile.bindings.keys[action] },
                    set: { profile.bindings.setKey($0, at: action) }
                )) {
                    ForEach(Profile.Key.allCases, id: \.self) { key in Text(key.label).tag(key) }
                }
                Picker("Controller", selection: Binding(
                    get: { profile.bindings.buttons[action] },
                    set: { profile.bindings.setButton($0, at: action) }
                )) {
                    ForEach(Profile.Button.allCases, id: \.self) { button in Text(button.rawValue).tag(button) }
                }
            }
            Text("Choosing an assigned input swaps it with this action’s input.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        GridRow {
            Text(name)
            Slider(value: value, in: range, step: 0.01).accessibilityLabel(name)
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        }
    }
}
