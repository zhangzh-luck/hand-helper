import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum AccountAvatarBlur {
    static let bandHeight: CGFloat = 100
    static let radius: CGFloat = 12
    static let maximumPixels: CGFloat = 1536
    private static let context = CIContext()
    static func opacity(_ progress: CGFloat) -> CGFloat {
        let t = min(1, max(0, (progress - 0.05) / 0.5))
        return t * t * (3 - 2 * t)
    }
    static func render(_ cgImage: CGImage, targetWidth: CGFloat, displayScale: CGFloat) -> CGImage? {
        guard targetWidth > 0, displayScale > 0, cgImage.width > 0, cgImage.height > 0 else { return nil }
        let desired = min(maximumPixels, targetWidth * displayScale, CGFloat(max(cgImage.width, cgImage.height)))
        let scale = desired / CGFloat(max(cgImage.width, cgImage.height))
        let source = CIImage(cgImage: cgImage).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = source.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }
        let pixelsPerPoint = extent.width / targetWidth
        let mask = CIFilter.smoothLinearGradient()
        mask.point0 = CGPoint(x: 0, y: 0)
        mask.point1 = CGPoint(x: 0, y: min(extent.height, bandHeight * pixelsPerPoint))
        mask.color0 = CIColor.white
        mask.color1 = CIColor.black
        let filter = CIFilter.maskedVariableBlur()
        filter.inputImage = source.clampedToExtent()
        filter.mask = mask.outputImage
        filter.radius = Float(radius * pixelsPerPoint)
        guard let result = filter.outputImage?.cropped(to: extent) else { return nil }
        return context.createCGImage(result, from: extent)
    }
}

struct AccountAvatarBlurGeneration {
    private(set) var value = 0
    mutating func advance() -> Int { value &+= 1; return value }
    func isCurrent(_ generation: Int) -> Bool { generation == value }
}

/// The settings page owns this scroll view and its delegate. No SwiftUI-owned
/// scroll-view internals are inspected or modified.
@available(iOS 18.0, *)
struct AccountNativeScroll: UIViewControllerRepresentable {
    let profile: LocalProfile
    let authenticationRevision: Int
    let editing: Bool
    let topInset: CGFloat
    let avatarTop: CGFloat
    let navigationBar: SettingsPageNavigationBar?
    let isActive: Bool
    let content: AnyView
    let onCoverChanged: (Bool) -> Void

    func makeUIViewController(context: Context) -> AccountNativeScrollController {
        AccountNativeScrollController()
    }

    func updateUIViewController(_ controller: AccountNativeScrollController, context: Context) {
        controller.update(profile: profile, authenticationRevision: authenticationRevision, editing: editing, topInset: topInset, avatarTop: avatarTop, content: content,
                          onCoverChanged: onCoverChanged)
        navigationBar?.associateScrollView(controller.navigationScrollView)
        controller.updateNavigationBackdrop(navigationBar, active: isActive)
    }
}

@available(iOS 18.0, *)
final class AccountNativeScrollController: UIViewController, UIScrollViewDelegate {
    private let scroll = UIScrollView()
    var navigationScrollView: UIScrollView { scroll }
    private let motion = AccountAvatarMotion()
    private let header = UIHostingController(rootView: AnyView(EmptyView()))
    private let content = UIHostingController(rootView: AnyView(EmptyView()))
    private var profile: LocalProfile = .empty
    private var image: UIImage?
    private var blurredImage: UIImage?
    private var blurRevision: Int?
    private var blurGeneration = AccountAvatarBlurGeneration()
    private var blurTargetPixels = 0
    private let blurQueue = DispatchQueue(label: "com.handhelper.avatar.blur", qos: .userInitiated)
    private var isProfileEditing = false
    private var topInset: CGFloat = 0
    private var avatarTop: CGFloat = 32
    private var ownsDrag = false
    private var applyingOffset = false
    private var updatingDrag = false
    private var startProgress: CGFloat = 0
    private var startedExpanded = false
    private var pullSession = AccountAvatarPullSession()
    private var panOrigin: CGFloat = 0
    private var desiredOffset: CGFloat = 0
    private var measuredContentHeight: CGFloat = 0
    private var onCoverChanged: ((Bool) -> Void)?
    private var isOverPhoto = false
    private weak var navigationBar: SettingsPageNavigationBar?
    private var navigationBackdropActive = false

    func updateNavigationBackdrop(_ bar: SettingsPageNavigationBar?, active: Bool) {
        navigationBar = bar
        navigationBackdropActive = active
        refreshNavigationBackdrop()
    }
    private func refreshNavigationBackdrop() {
        navigationBar?.updateRootBackdrop(progress: motion.progress, editing: isProfileEditing,
                                          offset: scroll.contentOffset.y, active: navigationBackdropActive)
    }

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
            self.refreshNavigationBackdrop()
            let overPhoto = progress > 0.5
            if self.isOverPhoto != overPhoto {
                self.isOverPhoto = overPhoto
                self.onCoverChanged?(overPhoto)
            }
        }
    }

    func update(profile: LocalProfile, authenticationRevision: Int, editing: Bool, topInset: CGFloat, avatarTop: CGFloat, content: AnyView,
                onCoverChanged: @escaping (Bool) -> Void) {
        loadViewIfNeeded()
        let imageChanged = self.profile.avatarData != profile.avatarData ||
            self.profile.avatarSourceData != profile.avatarSourceData || self.profile.avatarCrop != profile.avatarCrop
        let identityChanged = blurRevision != authenticationRevision
        if imageChanged || identityChanged || image == nil {
            image = Self.avatarImage(profile)
            blurRevision = authenticationRevision
            invalidateBlur()
        }
        let editingChanged = editing != isProfileEditing
        let beganEditing = editing && !isProfileEditing
        let previousContentFrame = self.content.view.frame
        self.profile = profile
        isProfileEditing = editing
        if !editing { scroll.contentInset.bottom = 0; scroll.verticalScrollIndicatorInsets.bottom = 0 }
        self.topInset = topInset
        self.avatarTop = avatarTop
        self.onCoverChanged = onCoverChanged
        self.content.rootView = content
        updateHeader()
        layoutContent(measure: true)
        if editingChanged && motion.progress < 0.001 && !UIAccessibility.isReduceMotionEnabled {
            let targetFrame = self.content.view.frame
            var startFrame = targetFrame
            startFrame.origin.y = previousContentFrame.origin.y
            self.content.view.frame = startFrame
            UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.content.view.frame = targetFrame
            }
        }
        requestBlurIfNeeded()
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
        requestBlurIfNeeded()
    }

    private func updateHeader() {
        header.rootView = AnyView(AccountNativeAvatarHeader(motion: motion, image: image, blurredImage: blurredImage,
            name: profile.resolvedDisplayName, editing: isProfileEditing, topInset: topInset, avatarTop: avatarTop))
    }

    private func invalidateBlur() {
        _ = blurGeneration.advance()
        blurTargetPixels = 0
        blurredImage = nil
    }

    private func requestBlurIfNeeded() {
        let width = min(scroll.bounds.width, 600)
        let scale = traitCollection.displayScale
        let target = Int((min(AccountAvatarBlur.maximumPixels, width * scale)).rounded())
        guard target > 0, target != blurTargetPixels, let source = image?.cgImage else { return }
        let generation = blurGeneration.advance()
        blurTargetPixels = target
        blurredImage = nil
        updateHeader()
        let orientation = image?.imageOrientation ?? .up
        blurQueue.async { [weak self] in
            let result = AccountAvatarBlur.render(source, targetWidth: width, displayScale: scale)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.blurGeneration.isCurrent(generation) else { return }
                self.blurredImage = result.map { UIImage(cgImage: $0, scale: 1, orientation: orientation) }
                self.updateHeader()
            }
        }
    }

    private func layoutContent(measure: Bool) {
        guard isViewLoaded, scroll.bounds.width > 0 else { return }
        let width = min(scroll.bounds.width, 600)
        let left = (scroll.bounds.width - width) / 2
        let font = UIFont.preferredFont(forTextStyle: .title1)
        let rect = (profile.resolvedDisplayName as NSString).boundingRect(
            with: CGSize(width: max(1, width - 64), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        let avatarBottom = avatarTop + SettingsAvatarHeaderLayout.avatarSide
        let defaultHeight = isProfileEditing ? avatarBottom : avatarBottom + 16 + max(28, ceil(rect.height))
        let expandedHeight = max(defaultHeight, width - topInset)
        let headerHeight = defaultHeight + (expandedHeight - defaultHeight) * motion.progress
        let spacing = isProfileEditing ? 14 : 40 - 16 * motion.progress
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
            startedExpanded = motion.stableExpanded
            startProgress = motion.progress
            panOrigin = translation
            let maximum = max(0, scroll.contentSize.height - scroll.bounds.height)
            // A caught avatar rebound uses its displayed stretch as the starting
            // finger-space displacement, not a new zero-length pull.
            let rebound = motion.stretch > 0 && scroll.contentOffset.y <= 0.5
                ? -AccountAvatarPullSession.resistance(motion.stretch / 0.15) : scroll.contentOffset.y
            pullSession = AccountAvatarPullSession(startOffset: rebound, maxOffset: maximum)
            ownsDrag = startedExpanded || startProgress > 0 || scroll.contentOffset.y <= 0.5
            desiredOffset = max(0, scroll.contentOffset.y)
            if ownsDrag { startProgress = motion.begin() }
        case .changed:
            updateDrag(translation: translation)
        case .ended, .cancelled, .failed:
            guard ownsDrag else { return }
            if pan.state == .ended,
               let target = pullSession.release(translation - panOrigin, velocity: pan.velocity(in: view).y, expanded: motion.stableExpanded) {
                motion.toggle(to: target)
            }
            motion.endPull()
            ownsDrag = false
        default: break
        }
    }

    private func updateDrag(translation: CGFloat) {
        guard !updatingDrag, !isProfileEditing else { return }
        let travel = translation - panOrigin
        if !ownsDrag {
            // UIKit owns ordinary list scrolling until this same pan reaches
            // the top. Retain the original finger-space baseline on takeover.
            guard pullSession.pull(travel) > 0, scroll.contentOffset.y <= 0.5 else { return }
            ownsDrag = true
            _ = motion.begin()
        }
        updatingDrag = true
        defer { updatingDrag = false }
        if let target = pullSession.move(travel, expanded: motion.stableExpanded) {
            motion.toggle(to: target)
        }
        motion.trackStretch(max(0, pullSession.pull(travel)))
        let maximum = max(0, scroll.contentSize.height - scroll.bounds.height)
        desiredOffset = pullSession.offset(travel, expanded: motion.stableExpanded, maxOffset: maximum)
        setOffsetIfNeeded(desiredOffset)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        refreshNavigationBackdrop()
        guard !applyingOffset, !isProfileEditing,
              scroll.panGestureRecognizer.state == .changed else { return }
        // Both UIKit's callback and our pan target converge on one calculation
        // and one guarded writer; never restore the previous event's offset.
        updateDrag(translation: scroll.panGestureRecognizer.translation(in: view).y)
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
    let blurredImage: UIImage?
    let name: String
    let editing: Bool
    let topInset: CGFloat
    let avatarTop: CGFloat
    @State private var titleSize: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let progress = motion.progress
            let side = 112 + (width - 112) * progress + motion.stretch * 0.15
            let imageY = (avatarTop + SettingsAvatarHeaderLayout.avatarSide / 2) * (1 - progress) + (width / 2 - topInset) * progress + motion.stretch * 0.6
            let nameX = width / 2 * (1 - progress) + (16 + titleSize.width / 2) * progress
            let defaultNameY = avatarTop + SettingsAvatarHeaderLayout.avatarSide + 16 + max(titleSize.height, 28) / 2
            let expandedNameY = width - topInset - 18 - max(titleSize.height, 28) / 2
            ZStack(alignment: .topLeading) {
                Button { motion.expandFromTap() } label: {
                    Group {
                        if let image { Image(uiImage: image).resizable().scaledToFill() }
                        else { Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(.secondary) }
                    }
                    .frame(width: side, height: side)
                    .background(Color(uiColor: .tertiarySystemFill))
                    .overlay {
                        if let blurredImage {
                            Image(uiImage: blurredImage).resizable().scaledToFill()
                                .frame(width: side, height: side)
                                .opacity(AccountAvatarBlur.opacity(progress))
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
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
