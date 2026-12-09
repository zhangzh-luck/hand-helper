import SwiftUI
import UIKit

/// A page-owned, noninteractive backdrop. The host is placed above scrolling
/// content; the background reaches the containing window's top edge.
struct SharedTopEdgeEffect: UIViewRepresentable {
    let active: Bool
    let color: UIColor
    var belowAnchor: CGFloat = 60
    var onAvailability: ((Bool) -> Void)? = nil

    func makeUIView(context: Context) -> SharedTopEdgeHost { SharedTopEdgeHost() }
    func updateUIView(_ view: SharedTopEdgeHost, context: Context) {
        view.update(active: active, color: color, belowAnchor: belowAnchor, onAvailability: onAvailability)
    }
    static func dismantleUIView(_ view: SharedTopEdgeHost, coordinator: ()) {
        view.update(active: false, color: .clear, belowAnchor: 0, onAvailability: nil)
    }
}

final class SharedTopEdgeHost: UIView {
    private let backdrop = SettingsNavigationBackground()
    private var belowAnchor: CGFloat = 60
    private var onAvailability: ((Bool) -> Void)?
    private var lastReported: Bool?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = false
        backdrop.blurEnabled = true
        addSubview(backdrop)
        backdrop.onBlurAvailabilityChanged = { [weak self] value in self?.report(value) }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    func update(active: Bool, color: UIColor, belowAnchor: CGFloat, onAvailability: ((Bool) -> Void)?) {
        self.onAvailability = onAvailability
        self.belowAnchor = belowAnchor
        isHidden = !active
        backdrop.color = color
        backdrop.active = active
        setNeedsLayout()
    }
    override func didMoveToWindow() { super.didMoveToWindow(); setNeedsLayout() }
    override func layoutSubviews() {
        super.layoutSubviews()
        let top = window.map { convert($0.bounds, from: $0).minY } ?? 0
        backdrop.frame = CGRect(x: 0, y: top - SettingsNavigationBackground.topExtension,
                                width: bounds.width,
                                height: max(0, belowAnchor - top + SettingsNavigationBackground.topExtension))
        backdrop.layoutIfNeeded()
        report(backdrop.usingPrivateBlur)
    }
    private func report(_ available: Bool) {
        guard lastReported != available else { return }
        lastReported = available
        let callback = onAvailability
        DispatchQueue.main.async { callback?(available) }
    }
}
