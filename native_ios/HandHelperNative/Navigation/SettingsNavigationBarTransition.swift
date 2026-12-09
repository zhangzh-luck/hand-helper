import UIKit

/// Borrows only bars which explicitly support lending. Other page pairs keep their bars in place.
@MainActor
final class SettingsNavigationBarTransition: SettingsNavigationTransitionParticipant {
    private struct Loan {
        let owner: SettingsPageNavigationBar
        let content: UIView
        let page: UIViewController
        let clip: UIView
        let background: UIColor
    }
    private var loans: [Loan] = []
    private var overlay: UIView?
    private let backdrop = UIView()
    private weak var container: UIView?

    func navigationTransitionWillBegin(in container: UIView, from: UIViewController,
                                       to: UIViewController, isPush: Bool) {
        guard overlay == nil,
              let source = from as? SettingsPageNavigationBarProviding,
              let destination = to as? SettingsPageNavigationBarProviding else { return }
        guard let fromBar = source.transitionNavigationBar,
              let toBar = destination.transitionNavigationBar else { return }
        guard fromBar !== toBar else { return }
        from.view.layoutIfNeeded()
        to.view.layoutIfNeeded()
        guard let first = fromBar.takeContent() else { return }
        guard let second = toBar.takeContent() else {
            fromBar.returnContent(first)
            return
        }
        let layer = UIView(frame: container.bounds)
        layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        layer.backgroundColor = .clear
        layer.isUserInteractionEnabled = false
        backdrop.isUserInteractionEnabled = false
        layer.addSubview(backdrop)
        let lower = isPush ? (fromBar, first, from) : (toBar, second, to)
        let upper = isPush ? (toBar, second, to) : (fromBar, first, from)
        for (bar, content, page) in [lower, upper] {
            let clip = UIView()
            clip.clipsToBounds = true
            layer.addSubview(clip)
            clip.addSubview(content)
            let background = bar.backgroundColor ?? .clear
            bar.backgroundColor = .clear
            loans.append(Loan(owner: bar, content: content, page: page, clip: clip, background: background))
        }
        self.container = container
        self.overlay = layer
        container.addSubview(layer)
    }

    func navigationTransitionDidUpdate(progress: CGFloat, isPush: Bool) {
        guard let layer = overlay, let container, loans.count == 2 else { return }
        layer.frame = container.bounds
        let lowerFrame = loans[0].page.view.frame
        let upperFrame = loans[1].page.view.frame
        let fraction = isPush ? progress : 1 - progress
        let firstBar = loans[0].owner.convert(loans[0].owner.bounds, to: loans[0].page.view)
        let secondBar = loans[1].owner.convert(loans[1].owner.bounds, to: loans[1].page.view)
        let y = firstBar.minY + (secondBar.minY - firstBar.minY) * fraction
        let height = firstBar.height + (secondBar.height - firstBar.height) * fraction
        backdrop.frame = CGRect(x: 0, y: y, width: layer.bounds.width, height: height)
        backdrop.backgroundColor = blended(loans[0].background, loans[1].background,
                                            fraction: fraction, traits: container.traitCollection)
        let upperVisible = upperFrame.intersection(layer.bounds)
        let lowerRight = max(layer.bounds.minX, min(lowerFrame.maxX, upperFrame.minX))
        let lowerVisible = CGRect(x: max(layer.bounds.minX, lowerFrame.minX), y: layer.bounds.minY,
                                  width: max(0, lowerRight - max(layer.bounds.minX, lowerFrame.minX)),
                                  height: layer.bounds.height)
        for (loan, clipFrame) in zip(loans, [lowerVisible, upperVisible.isNull ? .zero : upperVisible]) {
            loan.clip.frame = clipFrame
            let barFrame = loan.owner.convert(loan.owner.bounds, to: loan.page.view)
            loan.content.frame = barFrame.offsetBy(dx: loan.page.view.frame.minX - clipFrame.minX,
                                                  dy: loan.page.view.frame.minY - clipFrame.minY)
        }
    }

    func navigationTransitionDidEnd(completed: Bool) {
        for loan in loans {
            loan.owner.returnContent(loan.content)
        }
        loans.removeAll()
        overlay?.removeFromSuperview()
        overlay = nil
        container = nil
    }

    private func blended(_ first: UIColor, _ second: UIColor, fraction: CGFloat,
                         traits: UITraitCollection) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard first.resolvedColor(with: traits).getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              second.resolvedColor(with: traits).getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else {
            return fraction < 0.5 ? first : second
        }
        let t = min(1, max(0, fraction))
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t,
                       blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }
}
