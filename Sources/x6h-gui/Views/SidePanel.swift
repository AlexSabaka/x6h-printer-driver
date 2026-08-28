import SwiftUI
import X6HCore

/// Phase A: printer knobs only. Phase B adds crop / margins / image settings.
struct SidePanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("Printer") {
                LabeledContent("Energy") { IntField(value: $model.energy, range: 1 ... 65535) }
                LabeledContent("Blackening") { Picker("", selection: $model.blackening) { ForEach(1 ... 5, id: \.self) { Text("\($0)") } }.labelsHidden().frame(width: 60) }
                LabeledContent("Speed") { IntField(value: $model.speed, range: 1 ... 255) }
                LabeledContent("Tail feed (lines)") { IntField(value: $model.tailFeed, range: 0 ... 2000) }
            }
        }
        .formStyle(.grouped)
    }
}

struct IntField: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var body: some View {
        TextField("", value: Binding(get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, $0)) }), format: .number)
            .frame(width: 70).multilineTextAlignment(.trailing)
    }
}
