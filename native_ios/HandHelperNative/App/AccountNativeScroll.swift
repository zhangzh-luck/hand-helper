import SwiftUI
import UIKit

/// The settings page owns this scroll view and its delegate. No SwiftUI-owned
/// scroll-view internals are inspected or modified.
@available(iOS 18.0, *)
struct AccountNativeScroll: UIViewControllerRepresentable {
    let profile: LocalProfile
    let editing: Bool
    let topInset: CGFloat
    let content: AnyView
    let onCoverChanged: (Bool) -> Void

    func makeUIViewController(context: Context) -> AccountNativeScrollController {
        AccountNativeScrollController()
    }

    func updateUIViewController(_ controller: AccountNativeScrollController, context: Context) {
        controller.update(profile: profile, editing: editing, topInset: topInset, content: content,
                          onCoverChanged: onCoverChanged)
    }
}

@available(iOS 18.0, *)
final class AccountNativeScrollController: UIViewController, UIScrollViewDelegate {
    private let scroll = UIScrollView()
    private let motion = AccountAvatarMotion()
    private let header = UIHostingController(rootView: AnyView(EmptyView()))
    private let content = UIHostingController(rootView: AnyView(EmptyView()))
    private var profile: LocalProfile = .empty
    private var image: UIImage?
    private var isProfileEditing = false
    private var topInset: CGFloat = 0
    private var ownsDrag = false
    private var applyingOffset = false
    private var startProgress: CGFloat = 0
    private var startedExpanded = false
    private var desiredOffset: CGFloat = 0
    private var measuredContentHeight: CGFloat = 0
    private var onCoverChanged: ((Bool) -> Void)?
    private var isOverPhoto = false
    private let distance: CGFloat = 140

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scroll.backgroundColor = .clear
        scroll.clipsToBounds = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.alwaysBounceVertical = true
        scroll.delegate = self
        if #available(iOS 26.0, *) { scroll.topEdgeEffect.style = .soft }
        view.addSubview(scroll)
        for host in [header, content] {
            addChild(host)
            host.view.backgroundColor = .clear
            scroll.addSubview(host.view)
            host.didMove(toParent: self)
        }
        scroll.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
        motion.onUpdate = { [weak self] progress in
            guard let self else { return }
            self.layoutContent(measure: false)
            let overPhoto = progress > 0.5
            if self.isOverPhoto != overPhoto {
                self.isOverPhoto = overPhoto
                self.onCoverChanged?(overPhoto)
            }
        }
    }

    func update(profile: LocalProfile, editing: Bool, topInset: CGFloat, content: AnyView,
                onCoverChanged: @escaping (Bool) -> Void) {
        loadViewIfNeeded()
        let imageChanged = self.profile.avatarData != profile.avatarData ||
            self.profile.avatarSourceData != profile.avatarSourceData || self.profile.avatarCrop != profile.avatarCrop
        if imageChanged || image == nil { image = Self.avatarImage(profile) }
        let beganEditing = editing && !isProfileEditing
        self.profile = profile
        isProfileEditing = editing
        if !editing { scroll.contentInset.bottom = 0; scroll.verticalScrollIndicatorInsets.bottom = 0 }
        self.topInset = topInset
        self.onCoverChanged = onCoverChanged
        self.content.rootView = content
        updateHeader()
        layoutContent(measure: true)
        if beganEditing {
            ownsDrag = false
            motion.collapseForEditing()
            scroll.setContentOffset(.zero, animated: true)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.bounds
        layoutContent(measure: true)
    }

    private func updateHeader() {
        header.rootView = AnyView(AccountNativeAvatarHeader(motion: motion, image: image,
            name: profile.resolvedDisplayName, editing: isProfileEditing, topInset: topInset))
    }

    private func layoutContent(measure: Bool) {
        guard isViewLoaded, scroll.bounds.width > 0 else { return }
        let width = min(scroll.bounds.width, 600)
        let left = (scroll.bounds.width - width) / 2
        let font = UIFont.preferredFont(forTextStyle: .title1)
        let rect = (profile.resolvedDisplayName as NSString).boundingRect(
            with: CGSize(width: max(1, width - 64), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        let defaultHeight = 160 + max(28, ceil(rect.height))
        let expandedHeight = max(defaultHeight, width - topInset)
        let headerHeight = defaultHeight + (expandedHeight - defaultHeight) * motion.progress
        let spacing = 40 - 16 * motion.progress
        if measure {
            measuredContentHeight = content.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        }
        UIView.performWithoutAnimation {
            header.view.frame = CGRect(x: left, y: 0, width: width, height: headerHeight)
            content.view.frame = CGRect(x: left, y: headerHeight + spacing, width: width, height: measuredContentHeight)
            scroll.contentSize = CGSize(width: scroll.bounds.width, height: headerHeight + spacing + measuredContentHeight)
        }
    }

    @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
        guard !isProfileEditing else { return }
        let translation = pan.translation(in: view).y
        switch pan.state {
        case .began:
            startProgress = motion.begin()
            startedExpanded = motion.stableExpanded
            ownsDrag = startedExpanded || (startProgress > 0) || scroll.contentOffset.y <= 1
            desiredOffset = max(0, scroll.contentOffset.y)
        case .changed:
            guard ownsDrag else { return }
            // A normal upward scroll from a collapsed header belongs to UIKit.
            if startProgress <= 0.001 && translation < 0 { ownsDrag = false; return }
            let result = AccountAvatarMotion.dragResult(start: startProgress, translation: translation, distance: distance)
            motion.drag(to: result.progress)
            desiredOffset = result.remainingScroll
            setOffsetIfNeeded(desiredOffset)
        case .ended, .cancelled, .failed:
            guard ownsDrag else { return }
            let speed = pan.state == .ended ? pan.velocity(in: view).y : 0
            motion.finish(startedExpanded: startedExpanded, start: startProgress, fingerVelocity: speed)
            ownsDrag = false
        default: break
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if ownsDrag && !applyingOffset { setOffsetIfNeeded(desiredOffset) }
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        if ownsDrag && desiredOffset <= 0.5 { targetContentOffset.pointee.y = 0 }
    }

    private func setOffsetIfNeeded(_ y: CGFloat) {
        guard abs(scroll.contentOffset.y - y) > 0.1 else { return }
        applyingOffset = true
        scroll.contentOffset.y = y
        applyingOffset = false
    }

    @objc private func keyboardChanged(_ notification: Notification) {
        guard isProfileEditing, let window = view.window,
              let screenFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let frame = view.convert(window.convert(screenFrame, from: window.screen.coordinateSpace), from: window)
        let overlap = view.bounds.intersection(frame)
        let bottom = !overlap.isNull && overlap.maxY >= view.bounds.maxY - 1 ? overlap.height : 0
        scroll.contentInset.bottom = bottom
        scroll.verticalScrollIndicatorInsets.bottom = bottom
    }

    private static func avatarImage(_ profile: LocalProfile) -> UIImage? {
        if let source = profile.avatarSourceData, let crop = profile.avatarCrop, crop.isValid,
           let cgImage = UIImage(data: source)?.cgImage {
            let rect = crop.rect
            let side = max(1, min(Int((rect.width * CGFloat(cgImage.width)).rounded(.down)),
                                  Int((rect.height * CGFloat(cgImage.height)).rounded(.down))))
            let x = max(0, min(Int((rect.minX * CGFloat(cgImage.width)).rounded()), cgImage.width - side))
            let y = max(0, min(Int((rect.minY * CGFloat(cgImage.height)).rounded()), cgImage.height - side))
            if let result = cgImage.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y),
                                                       width: CGFloat(side), height: CGFloat(side))) {
                let image = UIImage(cgImage: result)
                return image.preparingForDisplay() ?? image
            }
        }
        let image = profile.avatarData.flatMap(UIImage.init(data:))
        return image?.preparingForDisplay() ?? image
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        motion.settleForDisappearance()
    }
}

@available(iOS 18.0, *)
private struct AccountNativeAvatarHeader: View {
    @ObservedObject var motion: AccountAvatarMotion
    let image: UIImage?
    let name: String
    let editing: Bool
    let topInset: CGFloat
    @State private var titleSize: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let progress = motion.progress
            let side = 112 + (width - 112) * progress
            let imageY = 88 * (1 - progress) + (width / 2 - topInset) * progress
            let nameX = width / 2 * (1 - progress) + (16 + titleSize.width / 2) * progress
            let defaultNameY = 160 + max(titleSize.height, 28) / 2
            let expandedNameY = width - topInset - 18 - max(titleSize.height, 28) / 2
            ZStack(alignment: .topLeading) {
                Button { motion.expandFromTap() } label: {
                    Group {
                        if let image { Image(uiImage: image).resizable().scaledToFill() }
                        else { Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(.secondary) }
                    }
                    .frame(width: side, height: side)
                    .background(Color(uiColor: .tertiarySystemFill))
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                            .frame(height: side * 0.4).opacity(progress).allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: side / 2 * (1 - progress), style: .circular))
                }
                .buttonStyle(.plain).allowsHitTesting(!editing).accessibilityLabel("展开头像")
                .position(x: width / 2, y: imageY)
                Text(name).font(.title.weight(progress > 0.5 ? .semibold : .bold))
                    .multilineTextAlignment(.center).foregroundStyle(progress > 0.5 ? Color.white : Color.primary)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { titleSize = $0 }
                    .frame(maxWidth: max(0, width - 64))
                    .opacity(editing ? 0 : 1).accessibilityHidden(editing)
                    .position(x: nameX, y: defaultNameY * (1 - progress) + expandedNameY * progress)
            }
        }
    }
}
