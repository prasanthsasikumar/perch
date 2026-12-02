import PerchActions
import SwiftUI

/// Every action, grouped the way MacTap groups them. `excluding` hides
/// actions that make no sense in the caller's context.
public struct ActionPicker: View {
    @Binding private var selection: ActionType
    private let excluded: Set<ActionType>

    public init(selection: Binding<ActionType>, excluding: Set<ActionType> = []) {
        _selection = selection
        excluded = excluding
    }

    public var body: some View {
        Picker("Action", selection: $selection) {
            ForEach(ActionCategory.allCases) { category in
                let types = category.types.filter { !excluded.contains($0) }
                if !types.isEmpty {
                    Section(category.title) {
                        ForEach(types) { type in
                            Label(type.displayName, systemImage: type.icon).tag(type)
                        }
                    }
                }
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }
}
