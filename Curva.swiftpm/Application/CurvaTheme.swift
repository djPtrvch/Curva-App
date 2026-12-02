import SwiftUI
import UIKit

enum CurvaTheme {
    static let yellow = UIColor(red: 0.98, green: 0.78, blue: 0.24, alpha: 1)
    static let red = UIColor(red: 0.82, green: 0.19, blue: 0.25, alpha: 1)
    static let orange = UIColor.systemOrange
    static let selectionGray = UIColor(white: 0.48, alpha: 1)
    static let graphite = UIColor(white: 0.16, alpha: 1)
    static let workspace = UIColor(white: 0.09, alpha: 1)

    static var accent: Color { Color(uiColor: yellow) }
}
