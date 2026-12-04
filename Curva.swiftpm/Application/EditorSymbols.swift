import CoreGraphics

enum EditorSymbols {
    static let magneticLasso = "scope"
    static let toolbarIconSize: CGFloat = 22
    static let hide = "eye.slash"
    static let show = "eye"
    static let lock = "lock"
    static let unlock = "lock.open"
    static let sendBackward = "arrow.down.square"
    static let bringForward = "arrow.up.square"
    static let delete = "trash"
    static let flipHorizontal = "arrow.left.and.right.righttriangle.left.righttriangle.right"
    static let flipVertical = "arrow.up.and.down.righttriangle.up.righttriangle.down"

    static let artboards = "viewfinder"
    static let nodes = "point.topleft.down.to.point.bottomright.curvepath"

    static let pencil = "pencil"
    static let brush = "paintbrush.pointed.fill"
    static let eraser = "eraser"
    static let knife = "scissors"

    static let removeDraftPoint = "arrow.uturn.backward"
    static let finishPath = "checkmark"
    static let closePath = "square"
    static let deletePoint = "minus.circle"
    static let boolean = "square.on.square"
    static let warp = "skew"
    static let outlineStroke = "square.inset.filled"
    static let convertToPath = "square.dashed"
    static let cancel = "xmark"
    static let clearSelection = "xmark.circle"

    static let importImage = "photo.badge.plus"

    static func booleanOperation(_ operation: BooleanOperation) -> String {
        switch operation {
        case .union: "plus.square"
        case .subtract: "minus.square"
        case .intersect: "square.on.square.intersection.dashed"
        case .xor: "square.split.2x1"
        }
    }

    static func textAlignment(_ alignment: TextParagraphAlignment) -> String {
        switch alignment {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        case .justified: "text.justify"
        }
    }

    static func alignment(_ action: CanvasAlignment) -> String {
        switch action {
        case .left: "align.horizontal.left"
        case .centerX: "align.horizontal.center"
        case .right: "align.horizontal.right"
        case .top: "align.vertical.top"
        case .centerY: "align.vertical.center"
        case .bottom: "align.vertical.bottom"
        case .distributeX: "distribute.horizontal"
        case .distributeY: "distribute.vertical"
        }
    }
}
