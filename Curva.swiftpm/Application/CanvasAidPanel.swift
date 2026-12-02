import SwiftUI

struct CanvasAidPanel: View {
    let artboard: Artboard
    let busy: Bool
    let update: (ArtboardAids) -> Void

    private var settings: ArtboardAids { artboard.aids ?? ArtboardAids() }

    var body: some View {
        NavigationStack {
            Form {
                Section("Grid") {
                    Toggle("Show Grid", isOn: value(\.showGrid))
                    Toggle("Show Rulers", isOn: Binding(
                        get: { settings.showRulers ?? false },
                        set: { enabled in
                            var changed = settings
                            changed.showRulers = enabled
                            update(changed)
                        }
                    ))
                    Stepper("Spacing: \(settings.gridSpacing) px", value: value(\.gridSpacing), in: 5...2_000, step: 5)
                }
                Section("Snap To") {
                    Toggle("Grid", isOn: value(\.snapToGrid))
                    Toggle("Guides", isOn: value(\.snapToGuides))
                    Toggle("Objects", isOn: value(\.snapToObjects))
                    Toggle("Artboard", isOn: value(\.snapToArtboard))
                }
                guideSection
            }
            .navigationTitle("Guides and Snapping")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(busy)
        }
    }

    private var guideSection: some View {
        Section("Guidelines") {
            Toggle("Show Guides", isOn: value(\.showGuides))
            Toggle("Snap to Ruler", isOn: guideSnap(\.snapGuidesToRuler))
            Toggle("Snap to Grid", isOn: guideSnap(\.snapGuidesToGrid))
        }
    }

    private func guideSnap(_ keyPath: WritableKeyPath<ArtboardAids, Bool?>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: keyPath] ?? false }, set: { enabled in
            var changed = settings
            changed[keyPath: keyPath] = enabled
            update(changed)
        })
    }

    private func value<V>(_ keyPath: WritableKeyPath<ArtboardAids, V>) -> Binding<V> {
        Binding(get: { settings[keyPath: keyPath] }, set: { value in
            var changed = settings
            changed[keyPath: keyPath] = value
            update(changed)
        })
    }
}
