import SwiftUI
import UIKit
import CoreList

/// Owns the upstream page engine for the lifetime of the settings root.
struct TelegramSettingsPage: UIViewControllerRepresentable {
    let profile: LocalProfile
    let editing: Bool
    let active: Bool
    let barHeight: CGFloat?
    let navigationBar: SettingsPageNavigationBar?
    let content: AnyView
    var onPhotoAppearanceChanged: (Bool) -> Void = { _ in }

    func makeUIViewController(context: Context) -> TelegramSettingsController {
        TelegramSettingsController(content: content)
    }

    func updateUIViewController(_ controller: TelegramSettingsController, context: Context) {
        controller.update(profile: profile, editing: editing, active: active,
                          barHeight: barHeight, navigationBar: navigationBar, content: content,
                          onPhotoAppearanceChanged: onPhotoAppearanceChanged)
    }
}

/// The profile photo's full-band image is laid out once; the upstream pose writes its
/// position, transform and shape through the same writer used by the motion bake.
private final class LocalProfilePhoto: UIView {
    private let imageView = UIImageView()
    private let shape = CAShapeLayer()
    private let shade = CAGradientLayer()
    private let topShade = CAGradientLayer()
    private let blur = UIImageView()
    private let blurQueue = DispatchQueue(label: "com.handhelper.profile-v2.blur", qos: .userInitiated)
    private var blurGeneration = AccountAvatarBlurGeneration()
    private var blurTargetPixels = 0
    private(set) var side: CGFloat = 0
    var onActivate: (() -> Void)?

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)
        layer.mask = shape
        blur.contentMode = .scaleAspectFill
        blur.isUserInteractionEnabled = false
        imageView.addSubview(blur)
        shade.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.7).cgColor]
        imageView.layer.addSublayer(shade)
        topShade.colors = [UIColor.black.withAlphaComponent(0.35).cgColor, UIColor.clear.cgColor]
        imageView.layer.addSublayer(topShade)
        isAccessibilityElement = true
        accessibilityLabel = "个人头像"
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setImage(_ image: UIImage?) {
        imageView.image = image
        _ = blurGeneration.advance()
        blurTargetPixels = 0
        blur.image = nil
        requestBlurIfNeeded()
    }

    private func requestBlurIfNeeded() {
        let scale = traitCollection.displayScale
        let target = Int(min(AccountAvatarBlur.maximumPixels, side * scale).rounded())
        guard target > 0, target != blurTargetPixels, let image = imageView.image, let source = image.cgImage else { return }
        let generation = blurGeneration.advance()
        blurTargetPixels = target
        let width = side
        let orientation = image.imageOrientation
        blurQueue.async { [weak self] in
            let result = AccountAvatarBlur.render(source, targetWidth: width, displayScale: scale)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.blurGeneration.isCurrent(generation) else { return }
                self.blur.image = result.map { UIImage(cgImage: $0, scale: 1, orientation: orientation) }
            }
        }
    }

    func layoutPhoto(side: CGFloat) {
        guard side > 0 else { return }
        if side == self.side { requestBlurIfNeeded(); return }
        self.side = side
        transform = .identity
        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        imageView.frame = bounds
        blur.frame = bounds
        shade.frame = CGRect(x: 0, y: side * 0.6, width: side, height: side * 0.4)
        topShade.frame = CGRect(x: 0, y: 0, width: side, height: min(150, side * 0.4))
        shape.frame = bounds
        requestBlurIfNeeded()
    }

    func apply(_ pose: ProfilePhotoPose, scroll: CGFloat, writer: ProfileMotionWriter) {
        guard side > 0 else { return }
        let scale = max(pose.photoRect.width / side, 0.0001)
        writer.transform(self, CGAffineTransform(scaleX: scale, y: scale))
        writer.center(self, CGPoint(x: pose.photoRect.midX, y: pose.photoRect.midY + scroll))
        writer.path(shape, profilePhotoMaskPath(size: CGSize(width: side, height: side),
                                               topRadius: pose.topRadius / scale,
                                               bottomRadius: pose.bottomRadius / scale))
        writer.opacity(shade, Float(pose.tail))
        writer.opacity(topShade, Float(pose.overPhoto))
        writer.alpha(blur, pose.tail)
    }
}

final class TelegramSettingsController: UIViewController {
    private let scroller = ProfilePageScroller()
    private let photo = LocalProfilePhoto()
    private let suctionView = ProfileSuctionView()
    private let titleLabel = UILabel()
    private let photoTitleLabel = UILabel()
    private let titleLineLabel = UILabel()
    private let contentHost: UIHostingController<AnyView>
    private let contentContainer = ProfilePageContentView()
    private let motion = ProfileMotion(reduceMotion: { UIAccessibility.isReduceMotionEnabled })
    private lazy var motionDriver = ProfileMotionDriver(motion: motion)
    private lazy var pageMotion = ProfilePageMotion(surface: scroller, expand: ProfileExpandChannelAdapter(motion: motion)) { [weak self] state, writer, _ in
        self?.apply(state: state, writer: writer)
    }
    private var pull: ProfilePull?
    private var lastRaw: CGFloat = 0
    private var didDragSinceTouchDown = false
    private var expanded = false
    private var isEditingProfile = false
    private var active = true
    private var visible = false
    private var imageData: Data?
    private var hasImage = false
    private var avatarTop: CGFloat = 32
    private var topInset: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private var measuredNameWidth: CGFloat = 0
    private var measuredTitleWidth: CGFloat = 0
    private var expandedNameSize: CGSize = .zero
    private var contentRestY: CGFloat = 0
    private let expandHaptic = UIImpactFeedbackGenerator(style: .rigid)
    private let collapseHaptic = UIImpactFeedbackGenerator(style: .soft)
    // Only a trusted device-geometry provider may set this; nil leaves the decoration disabled.
    private var suctionIsland: CGRect?
    private var suctionArea: CGRect = .zero
    private weak var navigationBar: SettingsPageNavigationBar?
    private var onPhotoAppearanceChanged: (Bool) -> Void = { _ in }
    private var photoIsOver = false

    init(content: AnyView) {
        contentHost = UIHostingController(rootView: content)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        view.addSubview(scroller)
        scroller.clipsToBounds = true
        scroller.bouncesAtEnd = true
        scroller.panShouldBegin = { pan in
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.y) >= abs(velocity.x)
        }
        scroller.contentView.addSubview(photo)
        scroller.contentView.addSubview(suctionView)
        scroller.contentView.addSubview(titleLabel)
        scroller.contentView.addSubview(photoTitleLabel)
        scroller.contentView.addSubview(titleLineLabel)
        scroller.contentView.addSubview(contentContainer)
        titleLabel.font = .preferredFont(forTextStyle: .title1).withTraits(.traitBold)
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        titleLabel.textColor = .label
        photoTitleLabel.font = titleLabel.font
        photoTitleLabel.textAlignment = .left
        photoTitleLabel.numberOfLines = 0
        photoTitleLabel.textColor = .white
        photoTitleLabel.isAccessibilityElement = false
        titleLineLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLineLabel.textAlignment = .center
        titleLineLabel.textColor = .label
        titleLineLabel.isAccessibilityElement = false
        addChild(contentHost)
        contentHost.view.backgroundColor = .clear
        contentContainer.addSubview(contentHost.view)
        contentHost.didMove(toParent: self)
        let tap = UITapGestureRecognizer(target: self, action: #selector(photoTapped))
        photo.addGestureRecognizer(tap)
        photo.onActivate = { [weak self] in self?.photoTapped() }
        let touch = ProfilePageTouchRecognizer(target: nil, action: nil)
        touch.onTouchDown = { [weak self] in self?.didDragSinceTouchDown = false }
        touch.onTouchUp = { [weak self] in self?.resumeCaughtSettle() }
        scroller.addGestureRecognizer(touch)
        _ = motionDriver
        motion.onFrame = { [weak self] in self?.pageMotion.frame() }
        scroller.onWillBeginDragging = { [weak self] in self?.beginDrag() }
        scroller.onDidEndDragging = { [weak self] in
            guard let self, !self.pageMotion.hasFlight, self.motion.isRunning(.expand) else { return }
            self.pageMotion.photoMotionChanged()
        }
        scroller.onDidScroll = { [weak self] in self?.didScroll() }
        scroller.releaseDecision = { [weak self] state in self?.release(state) ?? .automatic }
        scroller.onFlightChanged = { [weak self] flight in
            self?.pageMotion.flightChanged(flight.map { ProfilePageFlight(timeline: $0.timeline, arrivalVelocity: $0.stopArrival?.velocity) })
        }
        scroller.onFlightBraked = { [weak self] flight in
            self?.pageMotion.flightBraked(ProfilePageFlight(timeline: flight.timeline, arrivalVelocity: flight.stopArrival?.velocity))
        }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    func update(profile: LocalProfile, editing: Bool, active: Bool, barHeight: CGFloat?, navigationBar: SettingsPageNavigationBar?, content: AnyView, onPhotoAppearanceChanged: @escaping (Bool) -> Void) {
        loadViewIfNeeded()
        self.navigationBar = navigationBar
        self.onPhotoAppearanceChanged = onPhotoAppearanceChanged
        // CoreList owns its pan; the bar's Telegram EdgeEffect stays active without a stale UIScrollView.
        navigationBar?.associateScrollView(nil)
        self.avatarTop = barHeight.map(SettingsAvatarHeaderLayout.avatarTop(barHeight:)) ?? 32
        titleLabel.text = profile.resolvedDisplayName
        photoTitleLabel.text = profile.resolvedDisplayName
        titleLineLabel.text = profile.resolvedDisplayName
        titleLabel.isHidden = editing
        photoTitleLabel.isHidden = editing
        titleLineLabel.isHidden = editing
        if imageData != profile.avatarData {
            imageData = profile.avatarData
            let image = imageData.flatMap(UIImage.init(data:))
            hasImage = image != nil
            photo.setImage(image)
        }
        contentHost.rootView = content
        if editing != self.isEditingProfile {
            self.isEditingProfile = editing
            if editing { setExpanded(false, animated: false); scroller.setOffset(0) }
        }
        let becameInactive = self.active && !active
        self.active = active
        scroller.isScrollEnabled = active && visible
        if becameInactive { stopMotion() }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        topInset = max(0, view.window.map { view.convert(CGPoint.zero, to: $0).y } ?? 0)
        scroller.frame = CGRect(x: 0, y: -topInset, width: view.bounds.width, height: view.bounds.height + topInset)
        let width = min(view.bounds.width, 600)
        let x = (view.bounds.width - width) / 2
        photo.layoutPhoto(side: width)
        if let island = suctionIsland {
            let rest = CGRect(x: view.bounds.midX - 56, y: topInset + avatarTop, width: 112, height: 112)
            suctionArea = profileSuctionArea(island: island, restAvatarFrame: rest, screenScale: view.window?.screen.scale ?? UIScreen.main.scale)
            suctionView.bounds = CGRect(origin: .zero, size: suctionArea.size)
        }
        let top = topInset + avatarTop + 112 + 16
        let name = titleLabel.text ?? ""
        measuredNameWidth = (name as NSString).size(withAttributes: [.font: titleLabel.font ?? UIFont.systemFont(ofSize: 28)]).width
        measuredTitleWidth = (name as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17, weight: .bold)]).width
        titleLabel.bounds = CGRect(x: 0, y: 0, width: max(0, width - 64), height: 40)
        let maxNameWidth = max(1, width - 32)
        let nameRect = (name as NSString).boundingRect(with: CGSize(width: maxNameWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: photoTitleLabel.font ?? UIFont.boldSystemFont(ofSize: 28)], context: nil)
        expandedNameSize = CGSize(width: min(maxNameWidth, ceil(nameRect.width)), height: min(max(1, width - 36), max(1, ceil(nameRect.height))))
        photoTitleLabel.bounds = CGRect(origin: .zero, size: expandedNameSize)
        photoTitleLabel.adjustsFontSizeToFitWidth = true
        photoTitleLabel.minimumScaleFactor = 0.5
        titleLineLabel.bounds = titleLabel.bounds
        let bodyY = top + (isEditingProfile ? 0 : 40) + (isEditingProfile ? 14 : 40)
        contentRestY = bodyY
        let size = contentHost.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        contentHeight = max(size.height, 1)
        contentContainer.frame = CGRect(x: x, y: bodyY, width: width, height: contentHeight)
        contentHost.view.frame = CGRect(x: 0, y: 0, width: width, height: contentHeight)
        scroller.contentHeight = bodyY + contentHeight
        scroller.accessibilityVisibleInsets = UIEdgeInsets(top: avatarTop, left: 0, bottom: view.safeAreaInsets.bottom, right: 0)
        pageMotion.apply(afterLayout: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        visible = true
        scroller.isScrollEnabled = active
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visible = false
        scroller.isScrollEnabled = false
        stopMotion()
    }

    private func stopMotion() {
        scroller.haltMotion()
        pull = nil
        expanded = false
        motion.set(.expand, 0)
        motionDriver.stop()
        pageMotion.endBake()
    }

    @objc private func keyboardChanged(_ notification: Notification) {
        guard isEditingProfile, let window = view.window,
              notification.name != UIResponder.keyboardWillHideNotification,
              let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            scroller.bottomInset = 0
            return
        }
        let keyboard = view.convert(window.convert(frame, from: nil), from: window)
        scroller.bottomInset = max(0, view.bounds.maxY - keyboard.minY)
    }

    private func beginDrag() {
        didDragSinceTouchDown = true
        if !isEditingProfile && hasImage { (expanded ? collapseHaptic : expandHaptic).prepare() }
        pageMotion.endBake()
        scroller.bouncesAtTop = isEditingProfile
        if !isEditingProfile && hasImage {
            let start = expanded ? min(scroller.offset, 0) : scroller.offset
            pull = ProfilePull(startOffset: start, maxOffset: scroller.maxOffset)
            lastRaw = pull?.raw(forOffset: start) ?? start
            scroller.dragMapping = ScrollDragMapping(map: { [weak self] raw in
                guard let self, let pull = self.pull else { return raw }
                return pull.offset(forRaw: raw, isExpanded: self.expanded)
            }, inverse: { [weak self] offset in self?.pull?.raw(forOffset: offset) ?? offset })
        } else {
            pull = nil
            scroller.dragMapping = ScrollDragMapping(map: { [weak self] raw in
                profileClampedDragOffset(raw: raw, maxOffset: self?.scroller.maxOffset ?? 0, rubberBandsAtEnd: true, rubberBandsAtTop: true)
            }, inverse: { [weak self] offset in
                profileClampedDragRaw(offset: offset, maxOffset: self?.scroller.maxOffset ?? 0, rubberBandsAtTop: true)
            })
        }
    }

    private func didScroll() {
        if scroller.isDragging, var current = pull, let raw = scroller.proposedDragOffset {
            lastRaw = raw
            let step = current.move(raw: raw, isExpanded: expanded)
            pull = current
            toggle(step.toggle)
        }
        if expanded && pull == nil && !scroller.isDragging && scroller.offset > 0.5 {
            setExpanded(false, animated: true)
        }
        pageMotion.apply(afterLayout: false)
    }

    /// Upstream's caught-flight rule: a touch that stops a settle without dragging lets it finish.
    private func resumeCaughtSettle() {
        guard !didDragSinceTouchDown, pull == nil, !scroller.isDragging, !scroller.isMoving,
              !isEditingProfile, hasImage, let input = collapseInput(scroll: 0) else { return }
        let stops = profileCollapse(input)
        let offset = scroller.offset
        if case let .settle(target) = profileScrollSnap(offset: offset, velocity: 0, proposedTarget: offset,
                collapsedScroll: stops.collapsedScroll, hiddenScroll: stops.hiddenScroll,
                pinnedOffset: nil, maxOffset: scroller.maxOffset), abs(target - offset) > 0.5 {
            scroller.play(.spring(target: target, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0))
        }
    }

    private func release(_ state: ScrollReleaseState) -> ScrollRelease {
        let held = pull != nil
        let geometry = collapseInput(scroll: 0)
        let stops = geometry.map(profileCollapse)
        let result = profilePageRelease(offset: state.offset, velocity: state.velocity, projectedRest: state.projectedRest,
                                        maxOffset: scroller.maxOffset, isHeld: held, isPhotoExpanded: expanded,
                                        snaps: !isEditingProfile && hasImage && stops != nil,
                                        collapsedScroll: stops?.collapsedScroll ?? 0,
                                        hiddenScroll: stops?.hiddenScroll ?? 0, pinnedOffset: nil)
        if var current = pull {
            let end = current.end(raw: lastRaw, dragVelocity: state.dragVelocity, offset: state.offset, isExpanded: expanded)
            pull = nil
            toggle(end.toggle)
        }
        switch result {
        case .free: return .automatic
        case .stop: return .stop
        case .returnToTop: return .motion(.spring(target: 0, spring: ScrollSpring(duration: 0.42, bounce: 0), velocity: 0))
        case let .returnToEnd(target): return .motion(.spring(target: target, spring: ScrollSpring(duration: 0.42, bounce: 0), velocity: 0))
        case let .settle(target): return .motion(.spring(target: target, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: state.velocity))
        case let .decelerate(target): return .motion(.decelerationTo(target: target, velocity: state.velocity, fallback: ScrollSpring(duration: 0.45, bounce: 0)))
        }
    }

    private func toggle(_ toggle: ProfilePhotoToggle?) {
        switch toggle {
        case .expand: setExpanded(true, animated: true, userInitiated: true)
        case .collapse: setExpanded(false, animated: true, userInitiated: true)
        case nil: break
        }
    }

    @objc private func photoTapped() { setExpanded(!expanded, animated: true, userInitiated: true) }

    private func setExpanded(_ value: Bool, animated: Bool, userInitiated: Bool = false) {
        guard !value || (!isEditingProfile && hasImage && scroller.offset <= 0.5 && profilePhotoExpansionFits(containerSize: view.bounds.size, bandWidth: min(view.bounds.width, 600))) else { return }
        guard value != expanded || (!animated && motion.value(.expand) != 0) else { return }
        let changed = value != expanded
        expanded = value
        if userInitiated && changed {
            if value { expandHaptic.impactOccurred(intensity: 0.9); collapseHaptic.prepare() }
            else { collapseHaptic.impactOccurred(intensity: 0.6); expandHaptic.prepare() }
        }
        if animated {
            motion.animate(.expand, to: value ? 1 : 0, .spring(value ? 0.38 : 0.42, bounce: 0.3))
        } else {
            motion.set(.expand, value ? 1 : 0)
        }
        pageMotion.photoMotionChanged()
        pageMotion.apply(afterLayout: false)
    }

    private func apply(state: ProfileMotionState, writer: ProfileMotionWriter) {
        let width = min(view.bounds.width, 600)
        guard width > 0, var input = collapseInput(scroll: state.offset) else { return }
        let x = (view.bounds.width - width) / 2
        let rest = CGRect(x: view.bounds.midX - 56, y: topInset + avatarTop, width: 112, height: 112)
        let nameY = topInset + avatarTop + 112 + 16 + 20
        let collapse = profileCollapse(input)
        let pose = profilePhoto(ProfilePhotoInput(expand: state.expand, scroll: state.offset, restAvatarFrame: rest,
                                                  scrolledAvatarFrame: collapse.avatarFrame, bandMinX: x, bandWidth: width,
                                                  screenCornerRadius: 0, restStatusCenterY: nameY + 30))
        input.scroll = profileTitleScroll(scroll: state.offset, photoShift: pose.contentShift)
        let titles = pose.contentShift == 0 ? collapse : profileCollapse(input)
        photo.apply(pose, scroll: state.offset, writer: writer)
        applySuction(collapse: collapse, pose: pose, scroll: state.offset, writer: writer)
        let titleCenter = CGPoint(x: titles.nameCenter.x, y: titles.nameCenter.y + state.offset)
        writer.center(titleLabel, titleCenter)
        let amount = min(1, max(0, state.expand))
        let expandedCenter = CGPoint(x: x + 16 + expandedNameSize.width / 2,
                                     y: width - 18 - expandedNameSize.height / 2 + state.offset)
        writer.center(photoTitleLabel, CGPoint(x: ProfileCurve.mix(titleCenter.x, expandedCenter.x, amount),
                                               y: ProfileCurve.mix(titleCenter.y, expandedCenter.y, amount)))
        writer.center(titleLineLabel, titleCenter)
        let titleTransform = CGAffineTransform(scaleX: titles.nameScale, y: titles.nameScale)
        writer.transform(titleLabel, titleTransform)
        let photoTitleScale = ProfileCurve.mix(titles.nameScale, 1, amount)
        writer.transform(photoTitleLabel, CGAffineTransform(scaleX: photoTitleScale, y: photoTitleScale))
        writer.transform(titleLineLabel, CGAffineTransform(scaleX: titles.titleLineScale, y: titles.titleLineScale))
        writer.alpha(titleLabel, titles.nameBlockAlpha * (1 - pose.overPhoto))
        writer.alpha(photoTitleLabel, pose.overPhoto)
        writer.alpha(titleLineLabel, titles.titleLineAlpha * (1 - pose.overPhoto))
        // The local page has no status or actions: the first section begins 24 pt below the expanded square.
        let contentShift = (width + 24 - contentRestY) * state.expand
        writer.boundsOriginY(contentContainer, -contentShift)
        writer.event { [weak self] in
            guard let self else { return }
            let overPhoto = pose.overPhoto >= 0.5 && !self.isEditingProfile
            if self.photoIsOver != overPhoto {
                self.photoIsOver = overPhoto
                DispatchQueue.main.async { [weak self] in self?.onPhotoAppearanceChanged(overPhoto) }
            }
            self.navigationBar?.updateRootBackdrop(progress: max(0, min(1, state.expand)), editing: self.isEditingProfile,
                                                   offset: state.offset, active: self.active)
        }
    }

    /// Optional: the core remains usable when the host has no reliable cutout rectangle.
    func setSuctionIsland(_ rect: CGRect?) {
        suctionIsland = rect
        view.setNeedsLayout()
    }

    private func applySuction(collapse: ProfileCollapse, pose: ProfilePhotoPose, scroll: CGFloat, writer: ProfileMotionWriter) {
        guard let island = suctionIsland, !suctionArea.isEmpty else {
            writer.hidden(suctionView, true)
            return
        }
        let circle = pose.isShown && scroll > 0 ? pose.photoRect : collapse.avatarFrame
        let localIsland = island.offsetBy(dx: -suctionArea.minX, dy: -suctionArea.minY)
        let localCenter = CGPoint(x: circle.midX - suctionArea.minX, y: circle.midY - suctionArea.minY)
        let paths = profileSuctionPaths(size: suctionArea.size, island: localIsland, avatarCenter: localCenter,
                                        avatarRadius: circle.width / 2, avatarCornerRadius: circle.width / 2,
                                        neck: profileSuctionNeck(suction: collapse.suction),
                                        screenScale: view.window?.screen.scale ?? UIScreen.main.scale)
        writer.hidden(suctionView, false)
        writer.center(suctionView, CGPoint(x: suctionArea.midX, y: suctionArea.midY + scroll))
        writer.alpha(suctionView, collapse.suctionAlpha * profileSuctionVisibility(photoGrowth: pose.photoGrowth, isPhotoShown: pose.isShown))
        suctionView.apply(size: suctionArea.size, paths: paths, darkening: collapse.darkening,
                          islandShade: collapse.islandShade, islandBottom: localIsland.maxY, writer: writer)
    }

    /// Supplies the upstream collapse model with the existing settings header's measured rest geometry.
    private func collapseInput(scroll: CGFloat) -> ProfileCollapseInput? {
        let width = min(view.bounds.width, 600)
        guard width > 0 else { return nil }
        let x = (view.bounds.width - width) / 2
        let nameY = topInset + avatarTop + 112 + 16 + 20
        let avatar = CGRect(x: view.bounds.midX - 56, y: topInset + avatarTop, width: 112, height: 112)
        let header = ProfileHeaderLayout(avatarFrame: avatar, nameCenterY: nameY,
            nameMaxWidth: max(0, width - 64), statusCenterY: nameY + 30, statusShiftX: 0,
            levelFrame: nil, buttonFrames: [], buttonLabelCenterY: 0, buttonColumnWidth: 0,
            statusBadgeFrame: nil, balancePillFrame: nil, musicIslandFrame: nil,
            leadingCardFrames: [], cardFrame: nil, contentBottom: topInset + avatarTop + 112 + 16 + 40 + 40)
        return ProfileCollapseInput(scroll: scroll, rowCenterY: topInset + avatarTop + 10,
            header: header, bandMinX: x, bandWidth: width, nameLineCount: measuredNameWidth > width - 64 ? 2 : 1,
            nameRestCenter: CGPoint(x: view.bounds.midX, y: nameY), island: suctionIsland,
            nameWidth: measuredNameWidth, titleNameWidth: measuredTitleWidth,
            statusWidth: 0, titleStatusWidth: 0, titleMaxWidth: min(180, width),
            titleRoomWidth: max(0, width - 136))
    }
}

private extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}
