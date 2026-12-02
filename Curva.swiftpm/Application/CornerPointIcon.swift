import SwiftUI

struct CornerPointIcon: View {
    private let size = EditorSymbols.toolbarIconSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: 2, y: 18))
                path.addLine(to: CGPoint(x: 11, y: 5))
                path.addLine(to: CGPoint(x: 20, y: 18))
            }
            .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

            Rectangle()
                .frame(width: 5, height: 5)
                .position(x: 11, y: 5)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
