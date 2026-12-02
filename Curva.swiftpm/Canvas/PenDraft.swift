struct PenDraft {
    private(set) var nodes: [PathNode] = []
    private(set) var redoNodes: [PathNode] = []

    mutating func append(_ node: PathNode) {
        guard nodes.count < VectorPath.maximumNodes, nodes.last?.anchor != node.anchor else { return }
        nodes.append(node)
        redoNodes.removeAll()
    }

    mutating func undo() {
        if let node = nodes.popLast() { redoNodes.append(node) }
    }

    mutating func redo() {
        if let node = redoNodes.popLast() { nodes.append(node) }
    }
}
