import SwiftUI

struct InspectorSettings: View {
    static let showHEXKey = "showInspectorHEX"

    @Environment(\.dismiss) private var dismiss
    @AppStorage(InspectorSettings.showHEXKey) private var showHEX = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Inspector") {
                    Toggle("Show HEX color values", isOn: $showHEX)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
