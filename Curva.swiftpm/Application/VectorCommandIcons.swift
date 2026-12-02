import SwiftUI

struct PenNibIcon: View {
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 6, y: 1.5))
            path.addLine(to: CGPoint(x: 12, y: 1.5))
            path.addLine(to: CGPoint(x: 12, y: 5.2))
            path.addLine(to: CGPoint(x: 15.6, y: 9))
            path.addLine(to: CGPoint(x: 9, y: 18.5))
            path.addLine(to: CGPoint(x: 2.4, y: 9))
            path.addLine(to: CGPoint(x: 6, y: 5.2))
            path.closeSubpath()
            path.move(to: CGPoint(x: 6, y: 5.2))
            path.addLine(to: CGPoint(x: 12, y: 5.2))
            path.addEllipse(in: CGRect(x: 7.6, y: 8.3, width: 2.8, height: 2.8))
            path.move(to: CGPoint(x: 9, y: 11.1))
            path.addLine(to: CGPoint(x: 9, y: 18.5))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        .frame(width: 18, height: 20)
        .rotationEffect(.degrees(36))
        .accessibilityHidden(true)
    }
}

struct GroupingIcon: View {
    let grouped: Bool

    var body: some View {
        Canvas { context, _ in
            if grouped {
                let frame = CGRect(x: 1.5, y: 1.5, width: 19, height: 19)
                let boundary = Path(roundedRect: frame, cornerRadius: 2)
                context.stroke(boundary, with: .foreground,
                               style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [2, 2]))
            } else {
                let arrows = Path { path in
                    path.move(to: CGPoint(x: 8, y: 8))
                    path.addLine(to: CGPoint(x: 2, y: 2))
                    path.move(to: CGPoint(x: 6, y: 2))
                    path.addLine(to: CGPoint(x: 2, y: 2))
                    path.addLine(to: CGPoint(x: 2, y: 6))
                    path.move(to: CGPoint(x: 14, y: 14))
                    path.addLine(to: CGPoint(x: 20, y: 20))
                    path.move(to: CGPoint(x: 16, y: 20))
                    path.addLine(to: CGPoint(x: 20, y: 20))
                    path.addLine(to: CGPoint(x: 20, y: 16))
                }
                context.stroke(arrows, with: .foreground,
                               style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            }
            let squares = Path { path in
                path.addRect(CGRect(x: 5.5, y: 10.5, width: 6, height: 6))
                path.addRect(CGRect(x: 10.5, y: 5.5, width: 6, height: 6))
            }
            context.fill(squares, with: .foreground)
        }
        .frame(width: EditorSymbols.toolbarIconSize, height: EditorSymbols.toolbarIconSize)
        .accessibilityHidden(true)
    }
}
