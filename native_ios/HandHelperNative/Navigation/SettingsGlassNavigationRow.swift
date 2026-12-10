import SwiftUI
import UIKit

/// The row belongs to one page's existing HostingController. Its capsules keep
/// their identities when SwiftUI replaces the navigation item value.
@MainActor
final class SettingsGlassNavigationRow: UIView {
    @MainActor
    private final class Slot {
        let capsule: SettingsGlassCapsule
        let animator: SettingsGlassInPlaceAnimator
        var content: SettingsGlassCapsule.Content?
        var prominent = false
        var visible = false
        init(capsule: SettingsGlassCapsule) {
            self.capsule = capsule
            self.animator = SettingsGlassInPlaceAnimator(capsule: capsule)
        }
    }
    private var leading: [Slot] = []
    private var trailing: [Slot] = []
    private let titleLabel = UILabel()
    private var item = SettingsPageNavigationItem(title: "")
    private var configured = false
    private var lastWidth: CGFloat = 0
    private static let brand = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 166/255, green: 154/255, blue: 242/255, alpha: 1)
            : UIColor(red: 112/255, green: 101/255, blue: 196/255, alpha: 1)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.accessibilityTraits = .header
        addSubview(titleLabel)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func update(item: SettingsPageNavigationItem) {
        self.item = item
        titleLabel.text = item.title
        titleLabel.isAccessibilityElement = !item.title.isEmpty
        reconcile()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.frame = bounds.insetBy(dx: 90, dy: 0)
        if lastWidth != bounds.width {
            lastWidth = bounds.width
            reconcile()
        }
    }

    private func desiredWidth(_ action: SettingsPageNavigationItem.Action) -> CGFloat {
        guard action.systemImage.isEmpty else { return SettingsGlassCapsule.height }
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: SettingsGlassCapsule.textSize))
        return max(SettingsGlassCapsule.height,
                   ceil((action.title as NSString).size(withAttributes: [.font: font]).width) + 2 * SettingsGlassCapsule.horizontalInset)
    }

    private func reconcile() {
        guard bounds.width > 0 else { setNeedsLayout(); return }
        let animated = configured && window != nil
        reconcileSide(actions: item.leading, slots: &leading, fromLeft: true, animated: animated)
        reconcileSide(actions: item.trailing, slots: &trailing, fromLeft: false, animated: animated)
        configured = true
    }

    private func reconcileSide(actions: [SettingsPageNavigationItem.Action], slots: inout [Slot],
                               fromLeft: Bool, animated: Bool) {
        var edge: CGFloat = fromLeft ? 16 : bounds.width - 16
        for (index, action) in actions.enumerated() {
            let width = desiredWidth(action)
            let frame = CGRect(x: fromLeft ? edge : edge - width, y: (bounds.height - 44) / 2, width: width, height: 44)
            edge += (fromLeft ? 1 : -1) * (width + 12)
            let isNew = index >= slots.count
            let slot: Slot
            if isNew {
                let capsule = SettingsGlassCapsule(frame: frame)
                capsule.isHidden = animated
                addSubview(capsule)
                slot = Slot(capsule: capsule)
                slots.append(slot)
            } else { slot = slots[index] }
            let content: SettingsGlassCapsule.Content = action.systemImage.isEmpty ? .text(action.title) : .symbol(action.systemImage)
            let tint: UIColor? = action.prominent ? Self.brand : nil
            let changed = slot.content != content || slot.prominent != action.prominent
            if animated && slot.visible && changed {
                slot.animator.change(content: content, accessibilityLabel: action.title, tint: tint,
                                     enabled: action.enabled, frame: frame, action: action.perform)
            } else if isNew || !slot.visible || changed {
                slot.capsule.update(content: content, accessibilityLabel: action.title, tint: tint,
                                    enabled: action.enabled, action: action.perform)
                if !slot.animator.isAnimating { slot.capsule.frame = frame }
            } else {
                slot.capsule.updateInteraction(accessibilityLabel: action.title, enabled: action.enabled, action: action.perform)
                if !slot.animator.isAnimating {
                    slot.capsule.frame = frame
                    slot.capsule.alpha = action.enabled ? 1 : 0.45
                }
            }
            if !slot.visible {
                if animated { slot.animator.setVisible(true, frame: frame) }
                else { slot.capsule.isHidden = false }
            }
            slot.content = content
            slot.prominent = action.prominent
            slot.visible = true
        }
        if slots.count > actions.count {
            for slot in slots.dropFirst(actions.count) where slot.visible {
                slot.visible = false
                if animated { slot.animator.setVisible(false, frame: slot.capsule.frame) }
                else { slot.animator.stop(); slot.capsule.isHidden = true }
            }
        }
    }

    func prepareForPageTransition() {
        for slot in leading + trailing { slot.animator.finishForPageTransition() }
        setNeedsLayout()
        layoutIfNeeded()
    }
}

struct SettingsPageBarContent: UIViewRepresentable {
    let row: SettingsGlassNavigationRow
    let item: SettingsPageNavigationItem
    func makeUIView(context: Context) -> SettingsGlassNavigationRow { row }
    func updateUIView(_ view: SettingsGlassNavigationRow, context: Context) { view.update(item: item) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SettingsGlassNavigationRow, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: 60)
    }
}
