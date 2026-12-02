import CoreGraphics
import Foundation
import SwiftUI

struct LayerBrowser: View {
    let artboard: Artboard
    let images: [UUID: CGImage]
    let highlighted: Set<UUID>
    @Binding var collapsed: Set<UUID>
    let busy: Bool
    let select: (CanvasObject) -> Void
    let edit: (CanvasEdit) -> Void
    @State private var renaming: UUID?
    @State private var revealedDeletion: UUID?

    var body: some View {
        let hierarchy = LayerHierarchy(artboard.objects)
        ScrollView {
            LazyVStack(spacing: 1) {
                if artboard.objects.isEmpty {
                    Text("No layers on this artboard.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                ForEach(hierarchy.rows(collapsed: collapsed, frontToBack: true)) { row in
                    layerRow(row, hierarchy: hierarchy)
                }
            }
            .padding(.vertical, 5)
        }
        .disabled(busy)
        .onChange(of: artboard.id) { _, _ in revealedDeletion = nil }
        .onChange(of: artboard.objects.map(\.id)) { _, ids in
            collapsed.formIntersection(ids)
            if let renaming, !ids.contains(renaming) { self.renaming = nil }
            if let revealedDeletion, !ids.contains(revealedDeletion) { self.revealedDeletion = nil }
        }
    }

    private func layerRow(_ row: LayerRow, hierarchy: LayerHierarchy) -> some View {
        let canDelete = hierarchy.deletionSet(for: [row.id]) != nil
        return LayerSwipeRow(id: row.id, opened: $revealedDeletion, canSwipe: !busy && renaming == nil,
                             canDelete: canDelete, delete: { delete(row.id) }) {
            layerRowContents(row, hierarchy: hierarchy, canDelete: canDelete)
        }
    }

    private func layerRowContents(_ row: LayerRow, hierarchy: LayerHierarchy, canDelete: Bool) -> some View {
        let object = row.object
        let ancestorLocked = hierarchy.isLocked(object.parentID)
        let selected = highlighted.contains(row.id)
        return HStack(spacing: 2) {
            if object.kind == .group {
                Button {
                    revealedDeletion = nil
                    if !collapsed.insert(row.id).inserted { collapsed.remove(row.id) }
                } label: {
                    Image(systemName: collapsed.contains(row.id) ? "chevron.right" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .frame(width: 28, height: 44)
                }
                .accessibilityLabel(collapsed.contains(row.id) ? "Expand group" : "Collapse group")
                .disabled(renaming != nil)
            }
            if renaming == row.id {
                LayerNameField(name: object.displayName) { name in
                    renaming = nil
                    edit(.renameLayer(row.id, name))
                } cancel: {
                    renaming = nil
                }
                .id(row.id)
            } else {
                layerTitle(row, selected: selected, hierarchy: hierarchy, canDelete: canDelete)
                layerStateButtons(row, disabled: ancestorLocked || renaming != nil)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 9 + CGFloat(min(row.depth, 6)) * 6)
        .padding(.trailing, 3)
        .background(selected ? Color.white.opacity(0.12) : .clear)
        .overlay(alignment: .leading) {
            if selected { Rectangle().fill(CurvaTheme.accent).frame(width: 3).allowsHitTesting(false) }
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self, isEnabled: !busy && renaming == nil && revealedDeletion != row.id) { payloads, session in
            let placement = rowPlacement(for: row, y: session.location.y, height: session.size.height)
            drop(payloads, at: placement)
        }
    }

    private func layerTitle(_ row: LayerRow, selected: Bool, hierarchy: LayerHierarchy, canDelete: Bool) -> some View {
        HStack(spacing: 6) {
            layerThumbnail(row, hierarchy: hierarchy)
            Text(row.object.displayName)
                .lineLimit(1)
        }
            .font(.subheadline)
            .foregroundStyle(row.hidden ? .secondary : .primary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                TapGesture(count: 2)
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        switch result {
                        case .first: beginRename(row)
                        case .second:
                            revealedDeletion = nil
                            select(row.object)
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.object.displayName)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(row.object) }
            .accessibilityAction(named: Text("Rename Layer")) { beginRename(row) }
            .accessibilityActions {
                if canDelete && !busy && renaming == nil {
                    Button("Delete Layer") { delete(row.id) }
                }
            }
            .modifier(LayerDragHandle(payload: row.locked || renaming != nil || revealedDeletion == row.id ?
                                      nil : payload(for: row.id)))
    }

    private func layerThumbnail(_ row: LayerRow, hierarchy: LayerHierarchy) -> some View {
        let object = row.object
        return Canvas { context, size in
            var rendered = false
            context.withCGContext { target in
                rendered = SceneRenderer.drawThumbnail(
                    object, hierarchy: hierarchy, in: target,
                    frame: CGRect(origin: .zero, size: size)
                ) { images[$0.id] }
            }
            if !rendered {
                let symbol = context.resolve(Image(systemName: object.kind.symbol))
                context.draw(symbol, at: CGPoint(x: size.width / 2, y: size.height / 2))
            }
        }
        .frame(width: 32, height: 32)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
        .opacity(row.hidden ? 0.45 : 1)
        .accessibilityHidden(true)
    }

    private func beginRename(_ row: LayerRow) {
        guard !busy, !row.locked else { return }
        revealedDeletion = nil
        renaming = row.id
    }

    private func delete(_ id: UUID) {
        guard !busy, renaming == nil else { return }
        revealedDeletion = nil
        edit(.deleteLayers([id]))
    }

    @ViewBuilder
    private func layerStateButtons(_ row: LayerRow, disabled: Bool) -> some View {
        Button {
            edit(.layerVisibility(row.id))
        } label: {
            Image(systemName: row.hidden ? "eye.slash" : "eye").frame(width: 44, height: 44)
        }
        .accessibilityLabel(row.object.hidden ? "Show layer" : "Hide layer")
        .disabled(disabled)
        Button {
            edit(.layerLock(row.id))
        } label: {
            Image(systemName: row.locked ? "lock.fill" : "lock.open").frame(width: 44, height: 44)
        }
        .accessibilityLabel(row.object.locked ? "Unlock layer" : "Lock layer")
        .disabled(disabled)
    }

    private func rowPlacement(for row: LayerRow, y: CGFloat, height: CGFloat) -> LayerPlacement {
        if row.object.kind == .group {
            let edge = height / 4
            if (edge...(height - edge)).contains(y) { return .inside(row.id) }
        }
        return y < height / 2 ? .above(row.id) : .below(row.id)
    }

    private func payload(for id: UUID) -> String { "curva-layer:\(artboard.id):\(id)" }

    private func drop(_ payloads: [String], at placement: LayerPlacement) {
        guard !busy, renaming == nil, payloads.count == 1, let value = payloads.first else { return }
        let parts = value.split(separator: ":")
        guard parts.count == 3, parts[0] == "curva-layer",
              UUID(uuidString: String(parts[1])) == artboard.id,
              let id = UUID(uuidString: String(parts[2])) else { return }

        var trial = artboard
        guard trial.moveLayer(id, to: placement) else { return }
        if case .inside(let group) = placement { collapsed.remove(group) }
        edit(.move(id, placement))
    }
}

private struct LayerDragHandle: ViewModifier {
    let payload: String?

    func body(content: Content) -> some View {
        if let payload { content.draggable(payload) }
        else { content }
    }
}

private struct LayerSwipeRow<Content: View>: View {
    private enum Tracking {
        case vertical
        case horizontal(start: CGFloat, reveal: CGFloat)
    }

    let id: UUID
    @Binding var opened: UUID?
    let canSwipe: Bool
    let canDelete: Bool
    let delete: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var gestureActive = false
    @State private var tracking: Tracking?
    private let actionWidth: CGFloat = 64

    private var restingReveal: CGFloat { opened == id ? actionWidth : 0 }

    private var reveal: CGFloat {
        if case .horizontal(_, let reveal)? = tracking { return reveal }
        return restingReveal
    }

    private var settleAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.22)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            deleteButton
                .offset(x: actionWidth - reveal)
            content()
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .offset(x: -reveal)
        }
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(gesture, including: canSwipe ? .all : .none)
        .onChange(of: gestureActive) { _, active in
            if !active {
                // A vertical scroll or drag-and-drop can cancel without calling onEnded.
                Task { @MainActor in
                    await Task.yield()
                    if !gestureActive, tracking != nil { cancelTracking() }
                }
            }
        }
        .onChange(of: canSwipe) { _, enabled in
            if !enabled { cancelTracking() }
        }
    }

    private var deleteButton: some View {
        let available = opened == id && reveal == actionWidth && canDelete && canSwipe
        return Button(role: .destructive, action: delete) {
            Image(systemName: EditorSymbols.delete)
                .font(.system(size: EditorSymbols.toolbarIconSize))
                .foregroundStyle(.white)
                .frame(width: actionWidth, height: 44)
                .frame(maxHeight: .infinity)
                .background(Color.red.opacity(canDelete ? 1 : 0.4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Delete Layer")
        .disabled(!canDelete || !canSwipe)
        .allowsHitTesting(available)
        .accessibilityHidden(!available)
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($gestureActive) { _, active, _ in active = true }
            .onChanged { event in follow(event.translation) }
            .onEnded { event in
                guard case .horizontal(let start, _)? = tracking, canSwipe else {
                    cancelTracking()
                    return
                }
                let destination = clamped(start - event.predictedEndTranslation.width)
                withAnimation(settleAnimation) {
                    if destination >= actionWidth / 2 { opened = id }
                    else if opened == id { opened = nil }
                    tracking = nil
                }
            }
    }

    private func follow(_ translation: CGSize) {
        guard canSwipe else { return }
        let start: CGFloat
        switch tracking {
        case .vertical:
            return
        case .horizontal(let baseline, _):
            start = baseline
        case nil:
            guard abs(translation.width) > abs(translation.height) * 1.25 else {
                tracking = .vertical
                return
            }
            start = restingReveal
            if translation.width < 0, let opened, opened != id {
                withAnimation(settleAnimation) { self.opened = nil }
            }
        }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            tracking = .horizontal(start: start, reveal: clamped(start - translation.width))
        }
    }

    private func clamped(_ value: CGFloat) -> CGFloat {
        max(0, min(actionWidth, value))
    }

    private func cancelTracking() {
        withAnimation(settleAnimation) { tracking = nil }
    }
}
