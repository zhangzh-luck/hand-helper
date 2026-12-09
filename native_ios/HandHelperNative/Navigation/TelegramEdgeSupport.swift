// Local compatibility helpers for the Telegram EdgeEffect adaptation.
import UIKit

struct ContainedViewLayoutTransition {}
struct ComponentTransition {
    static let immediate = ComponentTransition()
    init() {}
    init(_ transition: ContainedViewLayoutTransition) {}
    var containedViewLayoutTransition: ContainedViewLayoutTransition { .init() }
    func setBackgroundColor(view: UIView, color: UIColor) { view.backgroundColor = color }
    func setAlpha(view: UIView, alpha: CGFloat, completion: ((Bool) -> Void)? = nil) { view.alpha = alpha; completion?(true) }
    func setFrame(view: UIView, frame: CGRect) { view.frame = frame }
    func setFrame(layer: CALayer, frame: CGRect) { layer.frame = frame }
}

final class SimpleLayerDelegate: NSObject, CALayerDelegate {
    func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }
}

func generateImage(_ size: CGSize, opaque: Bool = false, rotatedContext: (CGSize, CGContext) -> Void) -> UIImage? {
    guard size.width > 0, size.height > 0 else { return nil }
    let format = UIGraphicsImageRendererFormat()
    format.opaque = opaque
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
        rotatedContext(size, context.cgContext)
    }
}

func generateGradientImage(size: CGSize, colors: [UIColor], locations: [CGFloat], isInverted: Bool) -> UIImage? {
    guard colors.count == locations.count, !colors.isEmpty else { return nil }
    return generateImage(size) { size, context in
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors.map(\.cgColor) as CFArray, locations: locations) else { return }
        let start = CGPoint(x: 0, y: isInverted ? size.height : 0)
        let end = CGPoint(x: 0, y: isInverted ? 0 : size.height)
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
    }
}
