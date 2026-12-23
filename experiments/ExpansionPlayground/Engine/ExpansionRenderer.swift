// Telegram-iOS 4334a025cfdfcbf10ed5d98d5f07914797e7c19f, GPL-2.0-or-later.
// NavigationExpansionRendererImpl: source loan, card mask, flyer transform,
// sampled opacity and owner-scoped cleanup. A solid card replaces glass drops.
import UIKit

@MainActor
final class ExpansionRenderer {
    let stage = UIView()
    let scrim = UIControl()
    let input = ExpansionInput()
    private let card = UIView()
    private let background = UIView()
    private let flyer = UIView()
    private let originContent = UIView()
    private let source: UIView
    private let destination: UIView
    private weak var home: UIView?
    private let index: Int
    private let sourceFrame: CGRect
    private let destinationFrame: CGRect
    let geometry: ExpansionGeometry
    private var keys: [(CALayer, String, Int)] = []

    // The source must be a frame-managed child (a dedicated content view in a
    // stable slot). Do not reparent SwiftUI's private backing views.
    init?(container: UIView, source: UIView, destination: UIView, target: CGRect,
          targetRadius: CGFloat, surface: UIColor) {
        guard let home = source.superview, let index = home.subviews.firstIndex(of: source),
              source.isDescendant(of: container), source !== container, !source.isHidden,
              source.transform.isIdentity, source.translatesAutoresizingMaskIntoConstraints,
              destination !== container, destination.superview == nil,
              !container.isDescendant(of: destination), destination.transform.isIdentity,
              let geometry = ExpansionGeometry(origin: source.convert(source.bounds, to: container),
                  destination: target, sourceRadius: source.layer.cornerRadius, targetRadius: targetRadius)
        else { return nil }
        self.geometry = geometry
        self.source = source
        self.destination = destination
        self.home = home
        self.index = index
        self.sourceFrame = source.frame
        self.destinationFrame = destination.frame

        stage.frame = container.bounds
        stage.bounds = container.bounds
        stage.accessibilityViewIsModal = true
        scrim.frame = stage.bounds
        scrim.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        stage.addSubview(scrim)
        card.backgroundColor = source.backgroundColor ?? surface
        card.clipsToBounds = true
        card.layer.cornerCurve = source.layer.cornerCurve
        stage.addSubview(card)
        background.backgroundColor = surface
        card.addSubview(background)
        card.addSubview(flyer)
        card.addSubview(originContent)
        originContent.isUserInteractionEnabled = false
        originContent.accessibilityElementsHidden = true
        originContent.bounds = CGRect(origin: .zero, size: source.bounds.size)
        originContent.addSubview(source)
        source.frame = originContent.bounds
        flyer.bounds = CGRect(origin: .zero, size: target.size)
        flyer.addSubview(destination)
        destination.frame = flyer.bounds
        input.frame = stage.bounds
        stage.addSubview(input)
        container.addSubview(stage)
        destination.setNeedsLayout()
        destination.layoutIfNeeded()
    }

    // The trailing edge is linear in progress, even when the other three lead.
    func visibleProgress(fallback: CGFloat) -> CGFloat {
        let travel = geometry.destination.maxY - geometry.origin.maxY
        guard stage.window != nil, abs(travel) > 1,
              let visible = card.layer.presentation(), !visible.bounds.isEmpty else { return fallback }
        return min(1, max(0, (visible.frame.maxY - geometry.origin.maxY) / travel))
    }

    func canReopen(at point: CGPoint) -> Bool {
        let visible = card.layer.presentation() ?? card.layer
        return geometry.origin.contains(point) ||
            UIBezierPath(roundedRect: visible.frame, cornerRadius: visible.cornerRadius).contains(point)
    }

    // Capture before removing any owner keys. Reuse the exact interpolated CA
    // values on the first frame, including transform and both opacity windows.
    private var frozen: [ObjectIdentifier: [String: Any]] = [:]

    func capture() {
        guard stage.window != nil, let cardPose = card.layer.presentation(), !cardPose.bounds.isEmpty else { return }
        for (layer, key, _) in keys {
            guard let visible = layer.presentation() else { continue }
            let property = String(key.dropFirst("playground.expansion.".count))
            frozen[ObjectIdentifier(layer), default: [:]][property] = visible.value(forKeyPath: property)
        }
    }

    private func apply(_ layer: CALayer, _ property: String, _ values: [Any],
                       _ timing: NavigationKeyframeTiming?, _ owner: Int) {
        var values = values
        if let first = frozen[ObjectIdentifier(layer)]?[property], !values.isEmpty {
            values[0] = first
        }
        guard let last = values.last else { return }
        layer.setValue(last, forKeyPath: property)
        guard let timing else { return }
        let key = "playground.expansion." + property
        addNavigationKeyframes(to: layer, key: key, keyPath: property, values: values,
                               timing: timing, maximumFPS: stage.window?.screen.maximumFramesPerSecond ?? 60,
                               owner: owner)
        keys.append((layer, key, owner))
    }

    func render(_ frames: [ExpansionFrame], timing: NavigationKeyframeTiming?, owner: Int,
                interactive: Bool = false) {
        if timing == nil && !interactive { frozen.removeAll() }
        defer { frozen.removeAll() }
        removeKeyframes()
        let from = geometry.origin
        let to = geometry.destination
        let initial = min(from.width / to.width, from.height / to.height)
        let sizes = frames.map { NSValue(cgRect: CGRect(origin: .zero, size: $0.card.size)) }
        let centers = frames.map { NSValue(cgPoint: CGPoint(x: $0.card.width / 2, y: $0.card.height / 2)) }
        let positions = frames.map { NSValue(cgPoint: CGPoint(x: $0.card.midX, y: $0.card.midY)) }
        let flightCenters = frames.map { f in
            NSValue(cgPoint: CGPoint(x: ExpansionCurve.mix(from.midX, to.midX, f.flight) - f.card.minX,
                                     y: ExpansionCurve.mix(from.midY, to.midY, f.flight) - f.card.minY))
        }
        func numbers(_ value: (ExpansionFrame) -> CGFloat) -> [NSNumber] {
            frames.map { NSNumber(value: Double(value($0))) }
        }
        func scales(_ value: (ExpansionFrame) -> CGFloat) -> [NSValue] {
            frames.map { f in
                let s = value(f)
                return NSValue(caTransform3D: CATransform3DMakeScale(s, s, 1))
            }
        }
        // Only the wrappers animate. Neither borrowed view has its layer mutated.
        apply(card.layer, "position", positions, timing, owner)
        apply(card.layer, "bounds", sizes, timing, owner)
        apply(card.layer, "cornerRadius", numbers { $0.radius }, timing, owner)
        apply(background.layer, "position", centers, timing, owner)
        apply(background.layer, "bounds", sizes, timing, owner)
        apply(background.layer, "opacity", numbers { $0.background }, timing, owner)
        apply(scrim.layer, "opacity", numbers { $0.background }, timing, owner)
        apply(originContent.layer, "position", centers, timing, owner)
        apply(originContent.layer, "transform", scales { min($0.card.height / from.height, 1.3) }, timing, owner)
        apply(originContent.layer, "opacity", numbers { $0.originContent }, timing, owner)
        apply(flyer.layer, "position", flightCenters, timing, owner)
        apply(flyer.layer, "transform", scales { ExpansionCurve.mix(initial, 1, $0.flight) }, timing, owner)
        apply(flyer.layer, "opacity", numbers { $0.flightAlpha }, timing, owner)
    }

    private func removeKeyframes() {
        for (layer, key, owner) in keys {
            removeNavigationKeyframes(from: layer, key: key, owner: owner)
        }
        keys.removeAll()
    }

    func restore() {
        input.detach()
        removeKeyframes()
        if source.superview === originContent {
            source.removeFromSuperview()
            if let home {
                home.insertSubview(source, at: min(index, home.subviews.count))
            }
            source.frame = sourceFrame
        }
        if destination.superview === flyer {
            destination.removeFromSuperview()
            destination.frame = destinationFrame
        }
        stage.removeFromSuperview()
    }
}
