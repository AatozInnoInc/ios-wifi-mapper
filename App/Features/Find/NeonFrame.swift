import SwiftUI
import UIKit

/// The icon's neon frame around the whole screen, going from the theme's far color to its near one.
///
/// Its glow is blurred once, into a small picture that stretches to any size, and Core Animation blends the colors behind
/// it. Drawn by SwiftUI, each step of a color change blurred the whole screen again, which halved the frame rate.
struct NeonFrame: UIViewRepresentable {
    /// Nil before the first reading, and when the signal is lost.
    let closeness: Double?
    /// Lower in a dark room, where a full glow would dazzle.
    let light: Double
    let colors: FindColors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> FrameView { FrameView(shade: UIColor(colors.top)) }

    func updateUIView(_ view: FrameView, context: Context) {
        let c = closeness ?? 0
        let near = colors.blend(at: c), ahead = colors.blend(at: c + 0.22), behind = colors.blend(at: c - 0.22)
        view.show([ahead, near, behind, near, ahead, near, behind, near, ahead],
                  strength: (closeness == nil ? 0.45 : 0.7 + 0.3 * c) * light,
                  animated: !reduceMotion && !context.transaction.disablesAnimations)
    }

    final class FrameView: UIView {
        private let shade = CALayer(), glow = CAGradientLayer(), glass = CALayer(), line = CALayer()

        init(shade color: UIColor) {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false // The meter says the same.
            // Neon needs the dark around it, which a bright room doesn't have.
            Self.fill(shade, Self.picture { Self.blurred($0, color.withAlphaComponent(0.6), width: 36, blur: 32) })
            Self.fill(glass, Self.picture { path in
                Self.blurred(path, .white, width: 18, blur: 24)
                UIColor.white.setStroke()
                path.lineWidth = 5
                path.stroke()
            })
            Self.fill(line, Self.picture { path in
                UIColor.white.withAlphaComponent(0.55).setStroke()
                path.lineWidth = 1.2
                path.stroke()
            })
            glow.type = .conic
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 0.85, y: 0)
            glow.mask = glass
            for l in [shade, glow, line] { layer.addSublayer(l) }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) isn't used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for l in [shade, glow, glass, line] { l.frame = bounds }
            CATransaction.commit()
        }

        func show(_ colors: [UIColor], strength: Double, animated: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(!animated)
            CATransaction.setAnimationDuration(0.6)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
            glow.colors = colors.map(\.cgColor)
            layer.sublayers?.forEach { $0.opacity = Float(strength) }
            CATransaction.commit()
        }

        // MARK: Pictures

        /// Room for a corner and its glow. Only the middle point stretches.
        private static let side: CGFloat = 281
        private static let inset: CGFloat = 7, corner: CGFloat = 50

        private static func picture(_ draw: (UIBezierPath) -> Void) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
                draw(UIBezierPath(roundedRect: CGRect(x: inset, y: inset, width: side - 2 * inset, height: side - 2 * inset), cornerRadius: corner))
            }
        }

        private static func fill(_ layer: CALayer, _ image: UIImage) {
            layer.contents = image.cgImage
            layer.contentsScale = image.scale
            layer.contentsCenter = CGRect(x: (side - 1) / 2 / side, y: (side - 1) / 2 / side, width: 1 / side, height: 1 / side)
        }

        /// Only the shadow of a line that is itself drawn out of sight.
        private static func blurred(_ path: UIBezierPath, _ color: UIColor, width: CGFloat, blur: CGFloat) {
            guard let context = UIGraphicsGetCurrentContext() else { return }
            context.saveGState()
            defer { context.restoreGState() }
            let away = side * 2
            context.setShadow(offset: CGSize(width: away, height: 0), blur: blur, color: color.cgColor)
            context.translateBy(x: -away, y: 0)
            UIColor.black.setStroke()
            path.lineWidth = width
            path.stroke()
        }
    }
}
