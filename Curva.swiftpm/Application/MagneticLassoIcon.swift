import SwiftUI

struct MagneticLassoIcon: View {
    var body: some View {
        Canvas { context, size in
            let x = size.width
            let y = size.height
            var body = Path()
            body.move(to: CGPoint(x: x * 0.22, y: y * 0.36))
            body.addLine(to: CGPoint(x: x * 0.22, y: y * 0.58))
            body.addQuadCurve(to: CGPoint(x: x * 0.50, y: y * 0.86),
                              control: CGPoint(x: x * 0.22, y: y * 0.86))
            body.addQuadCurve(to: CGPoint(x: x * 0.78, y: y * 0.58),
                              control: CGPoint(x: x * 0.78, y: y * 0.86))
            body.addLine(to: CGPoint(x: x * 0.78, y: y * 0.36))
            context.stroke(body, with: .foreground, style: StrokeStyle(lineWidth: 3.2, lineCap: .butt))
            let poles: [CGFloat] = [0.22, 0.78]
            for pole in poles {
                let rect = CGRect(x: x * pole - 1.6, y: y * 0.13, width: 3.2, height: y * 0.15)
                context.fill(Path(roundedRect: rect, cornerRadius: 0.5), with: .foreground)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}
