import Foundation
import SwiftUI
import UIKit

@MainActor
struct MagneticLassoIcon: View {
    private static let image: UIImage = {
        if let symbol = UIImage(systemName: "magnet") ?? UIImage(systemName: "magnet.fill") {
            return symbol.withRenderingMode(.alwaysTemplate)
        }

        let glyph = NSAttributedString(string: "\u{1F9F2}", attributes: [
            .font: UIFont(name: "AppleColorEmoji", size: 20) ?? UIFont.systemFont(ofSize: 20)
        ])
        let size = CGSize(width: 23, height: 23)
        let bounds = glyph.size()
        let origin = CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2)
        return UIGraphicsImageRenderer(size: size).image { _ in
            glyph.draw(at: origin)
        }.withRenderingMode(.alwaysTemplate)
    }()

    var body: some View {
        Image(uiImage: Self.image)
            .renderingMode(.template)
            .font(.system(size: EditorSymbols.toolbarIconSize))
            .accessibilityHidden(true)
    }
}
