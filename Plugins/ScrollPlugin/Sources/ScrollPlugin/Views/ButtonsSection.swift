import PerchActions
import PerchActionsUI
import ScrollKit
import SwiftUI

/// Settings → Scroll → Buttons: what each extra mouse button does, per mouse.
struct ButtonsSection: View {
    @Bindable var store: ScrollStore

    var body: some View {
        Section {
            Toggle("Mouse buttons", isOn: $store.settings.buttonsOn)

            if store.status?.logiOptionsRunning == true {
                LogiOptionsWarning()
            }

            if store.settings.buttonsOn {
                ForEach(store.knownMice, id: \.self) { mouse in
                    MouseRow(
                        mouse: mouse,
                        isConnected: store.status?.connectedMice.contains(mouse) == true,
                        isSelected: mouse == store.selectedMouse
                    ) { store.selectedMouse = mouse }
                }

                if let mouse = store.selectedMouse {
                    bindings(for: mouse)
                    learnRow(for: mouse)
                }

                if hasBindings {
                    permissionRows
                }
            }
        } header: {
            Text("Buttons")
        } footer: {
            Text("Left and right buttons are never changed. Pick a mouse, press Add button, then press the button to set up.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var hasBindings: Bool {
        store.settings.profiles.contains { !$0.bindings.isEmpty }
    }

    @ViewBuilder
    private func bindings(for mouse: MouseModel) -> some View {
        let list = store.settings.profiles.first { $0.model == mouse }?.bindings ?? []
        ForEach(list) { binding in
            BindingRow(
                binding: binding,
                // A new action starts with an empty parameter: a shortcut is not a URL.
                setAction: { action in
                    let parameter = action == binding.action ? binding.parameter : ""
                    store.setAction(action, parameter: parameter, button: binding.button, model: mouse)
                },
                setParameter: { store.setAction(binding.action, parameter: $0, button: binding.button, model: mouse) },
                remove: { store.removeBinding(button: binding.button, from: mouse) }
            )
        }
    }

    @ViewBuilder
    private func learnRow(for mouse: MouseModel) -> some View {
        if store.isLearning {
            HStack {
                ProgressView().controlSize(.small)
                Text("Press a button on your \(mouse.name)…")
                Spacer()
                Button("Cancel") { store.cancelLearning() }
            }
        } else if store.status?.connectedMice.contains(mouse) != true {
            Text("Connect this mouse to add buttons")
                .font(.caption).foregroundStyle(.secondary)
        } else if store.isTrusted {
            Button("Add button") { store.startLearning() }
        } else {
            LabeledContent("Accessibility") {
                if store.companion == .running {
                    Button("Allow…") { store.requestAccessibility() }
                } else {
                    Text("Unknown while PerchScroll isn't running").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var permissionRows: some View {
        let permissions = store.status?.permissions ?? ActionPermissions()
        LabeledContent("Send keystrokes") {
            if permissions.canPostEvents {
                Text("Granted").foregroundStyle(.green)
            } else {
                Button("Allow…") { store.requestPostEvent() }
            }
        }
        LabeledContent("Control System Events") {
            if permissions.appleEvents == .granted {
                Text("Granted").foregroundStyle(.green)
            } else {
                Button("Allow…") { store.requestAutomation() }
            }
        }
    }
}

private struct MouseRow: View {
    let mouse: MouseModel
    let isConnected: Bool
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                Text(mouse.name)
                Spacer()
                Text(isConnected ? "Connected" : "Not connected")
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct BindingRow: View {
    let binding: ButtonBinding
    let setAction: (ActionType) -> Void
    let setParameter: (String) -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(MouseButton.name(binding.button))
                    .frame(width: 70, alignment: .leading)
                ActionPicker(
                    selection: Binding(get: { binding.action }, set: setAction),
                    excluding: [.soundFX]
                )
                .labelsHidden()
                Button(role: .destructive, action: remove) {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove")
                .accessibilityLabel("Remove \(MouseButton.name(binding.button))")
            }
            if binding.action.needsParameter {
                ActionParameterField(action: binding.action, parameter: binding.parameter, onChange: setParameter)
                    .padding(.leading, 78)
            }
        }
    }
}
