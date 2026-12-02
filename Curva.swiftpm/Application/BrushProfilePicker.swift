import SwiftUI
import CoreGraphics

struct BrushProfilePicker: View {
    let selected: BrushProfile
    let choose: (BrushProfile) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 8), count: 2), spacing: 8) {
            ForEach(BrushProfile.allCases) { profile in
                Button {
                    choose(profile)
                } label: {
                    BrushProfileThumbnail(profile: profile)
                        .padding(6)
                        .frame(width: 88, height: 56)
                }
                .buttonStyle(InspectorButtonStyle(selected: selected == profile))
                .accessibilityLabel(profile.rawValue)
                .accessibilityAddTraits(selected == profile ? .isSelected : [])
                .help(profile.rawValue)
            }
        }
        .padding(12)
    }
}

struct BrushProfileThumbnail: View {
    let profile: BrushProfile

    var body: some View {
        Canvas { context, size in
            let path = CGMutablePath()
            path.move(to: CGPoint(x: size.width * 0.13, y: size.height * 0.68))
            path.addCurve(to: CGPoint(x: size.width * 0.87, y: size.height * 0.32),
                          control1: CGPoint(x: size.width * 0.38, y: size.height * 0.06),
                          control2: CGPoint(x: size.width * 0.50, y: size.height * 0.98))
            let stroke = ShapeStroke(color: .white, width: Double(size.height) * 0.25, profile: profile)
            context.withCGContext { target in
                SceneRenderer.drawStroke(stroke, path: path, closed: false, in: target)
            }
        }
        .accessibilityHidden(true)
    }
}
