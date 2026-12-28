import AppKit
import SwiftUI

/// A small panel in the corner of the screen that says a new version is out.
/// Not a system notification, which would need a permission. It never takes the keyboard focus.
@MainActor
enum UpdateNotice {
    private(set) static var panel: NSPanel?

    static func show(version: String, onUpdate: @escaping () -> Void) {
        close()
        let content = NSHostingView(rootView: UpdateNoticeView(version: version, onUpdate: { close(); onUpdate() }, onLater: close))
        let size = content.fittingSize
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        let panel = NoticePanel(contentRect: NSRect(x: visible.maxX - size.width - Theme.Spacing.large,
                                                    y: visible.maxY - size.height - Theme.Spacing.large,
                                                    width: size.width, height: size.height),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // On every desktop, but not over a full-screen app.
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        panel.contentView = content
        panel.orderFrontRegardless()
        self.panel = panel
    }

    static func close() {
        panel?.close()
        panel = nil
    }
}

private final class NoticePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct UpdateNoticeView: View {
    let version: String
    let onUpdate: () -> Void
    let onLater: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Popup.cornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Label(tr("Blyp %@ is available", version), systemImage: "arrow.down.circle.fill")
                .font(.headline)
            HStack {
                Spacer()
                // macOS draws its own prominent button gray in a window without the focus.
                Button(tr("Later"), action: onLater).buttonStyle(PopupCapsuleButtonStyle(isProminent: false))
                Button(tr("Update"), action: onUpdate).buttonStyle(PopupCapsuleButtonStyle(isProminent: true))
            }
        }
        .padding(Theme.Spacing.large)
        .frame(width: 280)
        .background(Color(nsColor: Theme.Popup.sheet), in: shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.12)) }
    }
}
