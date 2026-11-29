import AppKit
import SwiftUI

@MainActor
final class HoverPreview {
    private var panel: NSPanel?
    private var hoveredRow: UUID?
    private var showTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?

    func hover(_ clip: Clip, row: Int, inside: Bool, menu: NSWindow, placement: PanelPlacement) {
        if !inside {
            guard hoveredRow == clip.id else { return }
            hoveredRow = nil
            showTask?.cancel()
            scheduleDismissal()
            return
        }

        hoveredRow = clip.id
        showTask?.cancel()
        hideTask?.cancel()
        guard let text = previewText(for: clip, rowWidth: menu.frame.width) else {
            dismiss()
            return
        }

        if panel?.isVisible == true {
            show(text, row: row, beside: menu, placement: placement)
            return
        }

        showTask = Task { [weak self, weak menu] in
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, let self, let menu, menu.isVisible, self.hoveredRow == clip.id else { return }
            self.show(text, row: row, beside: menu, placement: placement)
        }
    }

    func dismiss() {
        showTask?.cancel()
        hideTask?.cancel()
        showTask = nil
        hideTask = nil
        hoveredRow = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func previewText(for clip: Clip, rowWidth: CGFloat) -> String? {
        guard clip.kind != .image else { return nil }
        let value = clip.body.isEmpty ? clip.title : clip.body
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let textWidth = (clip.title as NSString).size(withAttributes: [.font: font]).width
        let reservedWidth = 2 * CompactMenuMetrics.padding + 2 * 9 + 18 + 9 + (clip.pinned ? 20 : 0)
        guard value != clip.title || textWidth > rowWidth - reservedWidth else { return nil }
        return value
    }

    private func scheduleDismissal() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(190))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    private func show(_ text: String, row: Int, beside menu: NSWindow, placement: PanelPlacement) {
        let width = min(360, max(1, placement.visibleFrame.width - 24))
        let font = NSFont.systemFont(ofSize: 13)
        let sample = String(text.prefix(3200)) as NSString
        let measured = sample.boundingRect(with: CGSize(width: width - 34, height: 360),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading],
                                           attributes: [.font: font])
        let height = min(330, max(56, ceil(measured.height) + 34))
        let frame = placement.previewFrame(beside: menu.frame, row: row, size: CGSize(width: width, height: height))
        let root = PreviewText(text: text) { [weak self] inside in
            if inside { self?.hideTask?.cancel() }
            else { self?.scheduleDismissal() }
        }

        let preview: NSPanel
        if let panel {
            preview = panel
        } else {
            preview = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
            preview.title = L10n.text("Preview")
            preview.isReleasedWhenClosed = false
            preview.backgroundColor = .clear
            preview.isOpaque = false
            preview.hasShadow = false
            preview.hidesOnDeactivate = false
            preview.level = .floating
            preview.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel = preview
        }
        preview.hostRounded(root, radius: PanelCorners.compact)
        preview.setFrame(frame, display: false)
        preview.orderFrontRegardless()
    }
}

private struct PreviewText: View {
    let text: String
    let hover: (Bool) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let content = ScrollView {
            Text(verbatim: text)
                .font(.system(size: 13))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(14)
        }
        .defaultScrollAnchor(.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover(perform: hover)

        if !reduceTransparency, #available(macOS 26.0, *) {
            content
                .clipShape(RoundedRectangle(cornerRadius: PanelCorners.compact))
                .glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.75)),
                             in: .rect(cornerRadius: PanelCorners.compact))
        } else {
            content.background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: PanelCorners.compact))
        }
    }
}
