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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming: UUID?
    @State private var revealedDeletion: UUID?
    @State private var rowFrames: [UUID: CGRect] = [:]
    @State private var reorderID: UUID?
    @State private var reorderOffset: CGFloat = 0
    @State private var dropPlacement: LayerPlacement?
    @GestureState private var reorderGestureActive = false
    private let scrollSpace = "Layers scroll area"

    var body: some View {
        let hierarchy = LayerHierarchy(artboard.objects)
        GeometryReader { viewport in
            layerList(hierarchy, viewport: viewport.size)
        }
    }

    private func layerList(_ hierarchy: LayerHierarchy, viewport: CGSize) -> some View {
        let rows = hierarchy.rows(collapsed: collapsed, frontToBack: true)
        return ScrollView {
            LazyVStack(spacing: 1) {
                if artboard.objects.isEmpty {
                    Text("No layers on this artboard.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                ForEach(rows) { row in
                    layerRow(row, hierarchy: hierarchy, rows: rows, viewport: viewport)
                }
            }
            .padding(.vertical, 5)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: artboard.objects.map(\.id))
        }
        .coordinateSpace(name: scrollSpace)
        .overlay {
            if let reorderID, let row = rows.first(where: { $0.id == reorderID }),
               let frame = rowFrames[reorderID] {
                movingLayer(row, hierarchy: hierarchy, frame: frame)
                    .position(x: frame.midX, y: frame.midY + reorderOffset)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .clipped()
        .onPreferenceChange(LayerRowFrames.self) { rowFrames = $0 }
        .scrollDisabled(reorderID != nil)
        .disabled(busy)
        .onChange(of: artboard.id) { _, _ in
            revealedDeletion = nil
            rowFrames.removeAll()
            finishReorder()
        }
        .onChange(of: busy) { _, active in
            if active { finishReorder() }
        }
        .onChange(of: reorderGestureActive) { _, active in
            if !active {
                Task { @MainActor in
                    await Task.yield()
                    if !reorderGestureActive { finishReorder() }
                }
            }
        }
        .onChange(of: artboard.objects.map(\.id)) { _, ids in
            collapsed.formIntersection(ids)
            if let renaming, !ids.contains(renaming) { self.renaming = nil }
            if let revealedDeletion, !ids.contains(revealedDeletion) { self.revealedDeletion = nil }
        }
    }

    private func layerRow(_ row: LayerRow, hierarchy: LayerHierarchy, rows: [LayerRow], viewport: CGSize) -> some View {
        let canDelete = hierarchy.deletionSet(for: [row.id]) != nil
        return LayerSwipeRow(id: row.id, opened: $revealedDeletion,
                             canSwipe: !busy && renaming == nil && reorderID == nil,
                             canDelete: canDelete, delete: { delete(row.id) }) {
            layerRowContents(row, hierarchy: hierarchy, canDelete: canDelete, rows: rows, viewport: viewport)
        }
        .opacity(reorderID == row.id ? 0.35 : 1)
        .overlay {
            if case .inside(let id)? = dropPlacement, id == row.id {
                Rectangle().strokeBorder(CurvaTheme.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            if case .above(let id)? = dropPlacement, id == row.id { insertionLine }
        }
        .overlay(alignment: .bottom) {
            if case .below(let id)? = dropPlacement, id == row.id { insertionLine }
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: LayerRowFrames.self, value: [row.id: geometry.frame(in: .named(scrollSpace))])
            }
        }
    }

    private var insertionLine: some View {
        Rectangle().fill(CurvaTheme.accent).frame(height: 2).allowsHitTesting(false)
    }

    private func movingLayer(_ row: LayerRow, hierarchy: LayerHierarchy, frame: CGRect) -> some View {
        HStack(spacing: 6) {
            layerThumbnail(row, hierarchy: hierarchy)
            Text(row.object.displayName)
                .font(.subheadline)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(width: frame.width, height: frame.height, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
    }

    private func layerRowContents(_ row: LayerRow, hierarchy: LayerHierarchy, canDelete: Bool,
                                  rows: [LayerRow], viewport: CGSize) -> some View {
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
                layerTitle(row, selected: selected, hierarchy: hierarchy, canDelete: canDelete, rows: rows, viewport: viewport)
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
    }

    private func layerTitle(_ row: LayerRow, selected: Bool, hierarchy: LayerHierarchy, canDelete: Bool,
                            rows: [LayerRow], viewport: CGSize) -> some View {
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
            .highPriorityGesture(reorderGesture(row, rows: rows, viewport: viewport),
                                 including: !busy && !row.locked && revealedDeletion != row.id ? .all : .none)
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

    private func reorderGesture(_ row: LayerRow, rows: [LayerRow], viewport: CGSize) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(scrollSpace)))
            .updating($reorderGestureActive) { value, active, _ in
                if case .second(true, _) = value { active = true }
            }
            .onChanged { value in
                guard case .second(true, let drag) = value, !busy, renaming == nil else { return }
                if reorderID == nil {
                    revealedDeletion = nil
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { reorderID = row.id }
                }
                guard reorderID == row.id, let drag else { return }
                reorderOffset = drag.translation.height
                dropPlacement = destination(for: row.id, at: drag.location, rows: rows, viewport: viewport)
            }
            .onEnded { value in
                defer { finishReorder() }
                guard reorderID == row.id, case .second(true, let drag?) = value, !busy,
                      let placement = destination(for: row.id, at: drag.location, rows: rows, viewport: viewport) else { return }
                if case .inside(let group) = placement { collapsed.remove(group) }
                edit(.move(row.id, placement, artboardID: artboard.id))
            }
    }

    private func destination(for id: UUID, at location: CGPoint, rows: [LayerRow], viewport: CGSize) -> LayerPlacement? {
        guard CGRect(origin: .zero, size: viewport).contains(location) else { return nil }
        let visible = rows.compactMap { row -> (row: LayerRow, frame: CGRect)? in
            guard let frame = rowFrames[row.id], frame.maxY > 0, frame.minY < viewport.height else { return nil }
            return (row, frame)
        }
        guard let target = visible.min(by: { abs($0.frame.midY - location.y) < abs($1.frame.midY - location.y) }),
              target.row.id != id else { return nil }
        let placement = rowPlacement(for: target.row, y: location.y - target.frame.minY, height: target.frame.height)
        var trial = artboard
        return trial.moveLayer(id, to: placement) ? placement : nil
    }

    private func finishReorder() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { reorderID = nil }
        reorderOffset = 0
        dropPlacement = nil
    }
}

private struct LayerRowFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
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
