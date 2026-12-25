import QuartzCore
import SwiftUI

/// Brand gradient circling the text while a translation runs. Remove it from the view tree to stop it.
/// Core Animation does the turning, so the app itself does no work per frame.
struct TranslatingBorder: NSViewRepresentable {
    let cornerRadius: CGFloat
    let isAnimated: Bool

    func makeNSView(context: Context) -> TranslatingBorderView {
        TranslatingBorderView(cornerRadius: cornerRadius, isAnimated: isAnimated)
    }

    func updateNSView(_ view: TranslatingBorderView, context: Context) {
        view.isAnimated = isAnimated
    }
}

final class TranslatingBorderView: NSView {
    let gradient = CAGradientLayer()
    let outline = CAShapeLayer()
    private let cornerRadius: CGFloat
    var isAnimated: Bool { didSet { if isAnimated != oldValue { updateAnimation() } } }

    init(cornerRadius: CGFloat, isAnimated: Bool) {
        self.cornerRadius = cornerRadius
        self.isAnimated = isAnimated
        super.init(frame: .zero)
        wantsLayer = true
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        // Ends on the first color, so the turn has no seam.
        gradient.colors = (Theme.brandColors + Theme.brandColors.prefix(1)).map { NSColor($0).cgColor }
        outline.fillColor = nil
        outline.strokeColor = .black
        outline.lineWidth = Theme.Popup.translatingBorderWidth
        layer?.addSublayer(gradient)
        layer?.mask = outline
        updateAnimation()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A square as wide as the diagonal covers every corner at any angle.
        let side = hypot(bounds.width, bounds.height)
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
        outline.frame = bounds
        let inset = min(outline.lineWidth, bounds.width, bounds.height) / 2
        outline.path = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .inset(by: inset).path(in: bounds).cgPath
        CATransaction.commit()
    }

    /// Text below stays selectable.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func updateAnimation() {
        gradient.removeAnimation(forKey: "turn")
        guard isAnimated else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = Theme.Popup.translatingTurn
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        gradient.add(turn, forKey: "turn")
    }
}
