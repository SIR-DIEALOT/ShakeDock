import SwiftUI
import AppKit

/// Starts a real file drag from a tray row, so the receiving app gets the file itself:
/// same name, same format, same bytes.
struct TrayDragView: NSViewRepresentable {
    let item: TrayItem

    func makeNSView(context: Context) -> DragSourceView {
        let v = DragSourceView()
        v.item = item
        return v
    }

    func updateNSView(_ v: DragSourceView, context: Context) { v.item = item }
}

final class DragSourceView: NSView, NSDraggingSource {
    var item: TrayItem?
    private var downEvent: NSEvent?
    /// The item that was actually picked up, kept for the whole drag even if this row is reused.
    private var draggedItem: TrayItem?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { downEvent = event }

    override func mouseUp(with event: NSEvent) { downEvent = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downEvent, let item = item else { return }
        let dx = event.locationInWindow.x - start.locationInWindow.x
        let dy = event.locationInWindow.y - start.locationInWindow.y
        guard hypot(dx, dy) >= 4 else { return }
        downEvent = nil
        draggedItem = item

        let dragItem = NSDraggingItem(pasteboardWriter: TrayStore.shared.pasteboardWriter(for: item))
        dragItem.setDraggingFrame(NSRect(x: 0, y: 0, width: 40, height: 40), contents: item.icon)
        beginDraggingSession(with: [dragItem], event: start, source: self)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let picked = draggedItem else { return }
        draggedItem = nil
        TrayStore.shared.dragEnded(picked, at: screenPoint, operation: operation)
    }
}
