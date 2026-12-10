import SwiftUI
import UIKit

/// Settings V2 positions the avatar's top ten points above the bar row center.
enum SettingsAvatarHeaderLayout {
    static let avatarSide: CGFloat = 112
    static func avatarTop(barHeight: CGFloat) -> CGFloat { max(0, barHeight / 2 - 10) }
}

enum AccountAvatarSnap {
    enum Feedback { case expand, collapse }
    static let expandThreshold: CGFloat = 0.35
    static let collapseThreshold: CGFloat = 0.65
    static let minimumDrag: CGFloat = 0.03

    static func allowsTracking(startedExpanded: Bool, offset: CGFloat) -> Bool {
        startedExpanded || offset <= 1
    }

    static func target(startedExpanded: Bool, startProgress: CGFloat, progress: CGFloat,
                       velocity: CGFloat?) -> Bool {
        guard abs(progress - startProgress) >= minimumDrag else { return startedExpanded }
        let projection = min(0.2, max(-0.2, -(velocity ?? 0) * 0.00015))
        let projected = progress + projection
        return startedExpanded ? projected > collapseThreshold : projected >= expandThreshold
    }

    static func feedback(startedExpanded: Bool, targetExpanded: Bool) -> Feedback? {
        guard startedExpanded != targetExpanded else { return nil }
        return targetExpanded ? .expand : .collapse
    }
}

struct AccountSoftScrollEdge: ViewModifier {
    var customActive = false
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(customActive, for: .top)
        } else {
            content
        }
    }
}

/// Owns the scroll-driven state so changes during a drag stay within this page.
@available(iOS 18.0, *)
struct AccountPullAvatarPage: View {
    @Environment(\.settingsNavigator) private var settingsNavigator
    let profile: LocalProfile
    let profileError: String?
    let logoutDisabled: Bool
    let openAvatar: () -> Void
    let openName: () -> Void
    let logout: () -> Void
    private let settingsContent: AnyView?
    private let isEditing: Bool
    private let authenticationRevision: Int
    private let isActive: Bool
    private let rootBarHeight: CGFloat?

    @State private var progress: CGFloat = 0
    @State private var startProgress: CGFloat = 0
    @State private var startOffset: CGFloat = 0
    @State private var isTracking = false
    @State private var canTrackAvatar = false
    @State private var nativePhotoIsExpanded = false
    @State private var titleSize: CGSize = .zero
    @State private var avatarImage: UIImage?
    @State private var isExpanded = false
    @State private var startedExpanded = false
    @State private var expandFeedback = UIImpactFeedbackGenerator(style: .rigid)
    @State private var collapseFeedback = UIImpactFeedbackGenerator(style: .soft)

    private let pullDistance: CGFloat = 140

    init(profile: LocalProfile, profileError: String?, logoutDisabled: Bool,
         openAvatar: @escaping () -> Void, openName: @escaping () -> Void,
         logout: @escaping () -> Void) {
        self.profile = profile
        self.profileError = profileError
        self.logoutDisabled = logoutDisabled
        self.openAvatar = openAvatar
        self.openName = openName
        self.logout = logout
        self.settingsContent = nil
        self.isEditing = false
        self.authenticationRevision = 0
        self.isActive = true
        self.rootBarHeight = nil
        _avatarImage = State(initialValue: profile.avatarData.flatMap(UIImage.init(data:)))
    }

    init<Content: View>(profile: LocalProfile, isEditing: Bool = false, authenticationRevision: Int = 0, isActive: Bool = true, rootBarHeight: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.profile = profile
        self.profileError = nil
        self.logoutDisabled = false
        self.openAvatar = {}
        self.openName = {}
        self.logout = {}
        self.settingsContent = AnyView(content())
        self.isEditing = isEditing
        self.authenticationRevision = authenticationRevision
        self.isActive = isActive
        self.rootBarHeight = rootBarHeight
        _avatarImage = State(initialValue: profile.avatarData.flatMap(UIImage.init(data:)))
    }

    @ViewBuilder var body: some View {
        if let settingsContent {
            GeometryReader { viewport in
                AccountNativeScroll(profile: profile, authenticationRevision: authenticationRevision, editing: isEditing,
                                    topInset: max(0, viewport.frame(in: .global).minY),
                                    avatarTop: rootBarHeight.map(SettingsAvatarHeaderLayout.avatarTop(barHeight:)) ?? 32,
                                    navigationBar: settingsNavigator?.usesCustomNavigation == true ? settingsNavigator?.rootBar : nil,
                                    isActive: isActive,
                                    content: settingsContent) { nativePhotoIsExpanded = $0 }
            }
            .toolbarColorScheme(nativePhotoIsExpanded ? .dark : nil, for: .navigationBar)
        } else {
            legacyBody
        }
    }

    private var legacyBody: some View {
        GeometryReader { viewport in
            let width = min(max(0, viewport.size.width), 600)
            let imageSide = width
            let topInset = max(0, viewport.frame(in: .global).minY)
            let defaultHeight = 160 + max(titleSize.height, 28)
            let expandedHeight = max(defaultHeight, imageSide - topInset)
            let headerHeight = defaultHeight + (expandedHeight - defaultHeight) * progress

            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header(width: width, imageSide: imageSide, topInset: topInset,
                           height: headerHeight)
                        .id("settings-avatar-header")
                        .modifier(SettingsRowFrameProbe(name: "个人资料头部"))
                    if let settingsContent {
                        settingsContent.padding(.top, 40 - 16 * progress)
                    } else {
                    if let profileError {
                        Text(profileError).font(.footnote).foregroundStyle(.red)
                            .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.top, 12)
                    }
                    Button(role: .destructive) {
                        guard !isTracking else { return }
                        logout()
                    } label: {
                        Text("退出登录").frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .disabled(logoutDisabled)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 20).padding(.top, 40 - 16 * progress)
                    }
                }
                .frame(maxWidth: 600).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.always, axes: .vertical)
            .scrollClipDisabled()
            .modifier(AccountSoftScrollEdge())
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                guard !isEditing, isTracking, canTrackAvatar else { return }
                let delta = startOffset - offset
                if !startedExpanded && offset >= 0 { progress = 0; return }
                progress = min(1, max(0, startProgress + delta / pullDistance))
            }
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting {
                    guard !isEditing else { return }
                    isTracking = true
                    startedExpanded = isExpanded
                    startProgress = progress
                    expandFeedback.prepare()
                    collapseFeedback.prepare()
                    let offset = context.geometry.contentOffset.y + context.geometry.contentInsets.top
                    canTrackAvatar = AccountAvatarSnap.allowsTracking(startedExpanded: isExpanded, offset: offset)
                    startOffset = progress > 0 ? offset : min(offset, 0)
                } else if isTracking {
                    isTracking = false
                    guard canTrackAvatar else { return }
                    canTrackAvatar = false
                    let targetExpanded = AccountAvatarSnap.target(startedExpanded: startedExpanded,
                        startProgress: startProgress, progress: progress, velocity: context.velocity?.dy)
                    switch AccountAvatarSnap.feedback(startedExpanded: startedExpanded, targetExpanded: targetExpanded) {
                    case .expand: expandFeedback.impactOccurred(intensity: 0.9)
                    case .collapse: collapseFeedback.impactOccurred(intensity: 0.6)
                    case nil: break
                    }
                    isExpanded = targetExpanded
                    withAnimation(.spring(duration: 0.35, bounce: 0.08)) { progress = targetExpanded ? 1 : 0 }
                }
            }
            .onAppear { loadAvatar() }
            .onChange(of: profile.avatarData) { _, _ in loadAvatar() }
            .onChange(of: profile.avatarSourceData) { _, _ in loadAvatar() }
            .onChange(of: profile.avatarCrop) { _, _ in loadAvatar() }
            .onChange(of: isEditing) { _, editing in
                if editing {
                    isTracking = false
                    canTrackAvatar = false
                    withAnimation(.easeInOut(duration: 0.3)) {
                        progress = 0
                        isExpanded = false
                        proxy.scrollTo("settings-avatar-header", anchor: .top)
                    }
                }
            }
            }
        }
        .toolbarColorScheme(progress > 0.5 ? .dark : nil, for: .navigationBar)
        .toolbar {
            if settingsContent == nil {
            ToolbarItem(placement: .principal) {
                Text("账户设置").font(.headline)
                    .opacity(max(0, min(1, 1 - progress)))
                    .accessibilityHidden(progress >= 1)
            }
            }
        }
    }

    private func header(width: CGFloat, imageSide: CGFloat, topInset: CGFloat, height: CGFloat) -> some View {
        let side = 112 + (imageSide - 112) * progress
        let imageY = (32 + 56) * (1 - progress) + (imageSide / 2 - topInset) * progress
        let defaultNameY = 160 + max(titleSize.height, 28) / 2
        let expandedNameY = imageSide - topInset - 18 - max(titleSize.height, 28) / 2
        let nameX = width / 2 * (1 - progress) + (16 + titleSize.width / 2) * progress
        return ZStack(alignment: .topLeading) {
            Button {
                guard !isTracking, !isEditing else { return }
                if settingsContent == nil { openAvatar() }
                else { withAnimation(.spring(duration: 0.35, bounce: 0.08)) { progress = 1; isExpanded = true } }
            } label: {
                Group {
                    if let avatarImage { Image(uiImage: avatarImage).resizable().scaledToFill() }
                    else { Color(uiColor: .tertiarySystemFill) }
                }
                .frame(width: side, height: side)
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                        .frame(height: side * 0.4).opacity(progress).allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: side / 2 * (1 - progress), style: .circular))
            }
            .buttonStyle(.plain).accessibilityLabel(settingsContent == nil ? "编辑头像" : "展开头像")
            .allowsHitTesting(!isEditing)
            .position(x: width / 2, y: imageY)

            Button {
                guard !isTracking else { return }
                if settingsContent == nil { openName() }
            } label: {
                Text(profile.resolvedDisplayName)
                    .font(.title.weight(progress > 0.5 ? .semibold : .bold)).multilineTextAlignment(.center)
                    .foregroundStyle(progress > 0.5 ? Color.white : Color.primary)
                    .overlay(alignment: .trailing) {
                        if settingsContent == nil { Image(systemName: "pencil").font(.subheadline)
                            .foregroundStyle(progress > 0.5 ? Color.white.opacity(0.8) : Color.secondary)
                            .offset(x: 24).accessibilityHidden(true)
                        }
                    }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { titleSize = $0 }
                    .frame(maxWidth: max(0, width - 64))
            }
            .buttonStyle(.plain)
            .allowsHitTesting(settingsContent == nil)
            .opacity(isEditing ? 0 : 1)
            .accessibilityHidden(isEditing)
            .accessibilityLabel(settingsContent == nil ? "编辑名称，\(profile.resolvedDisplayName)" : profile.resolvedDisplayName)
            .position(x: nameX, y: defaultNameY * (1 - progress) + expandedNameY * progress)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .zIndex(1)
    }

    private func loadAvatar() {
        // The persisted source is orientation-corrected. Crop once, outside scrolling,
        // so the enlarged image retains the user's chosen composition.
        if let source = profile.avatarSourceData, let rect = profile.avatarCrop, rect.isValid,
           let image = UIImage(data: source)?.cgImage {
            let crop = rect.rect
            let side = max(1, min(Int((crop.width * CGFloat(image.width)).rounded(.down)),
                                  Int((crop.height * CGFloat(image.height)).rounded(.down))))
            let x = max(0, min(Int((crop.minX * CGFloat(image.width)).rounded()), image.width - side))
            let y = max(0, min(Int((crop.minY * CGFloat(image.height)).rounded()), image.height - side))
            if let cropped = image.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y),
                                                      width: CGFloat(side), height: CGFloat(side))) {
                let result = UIImage(cgImage: cropped)
                avatarImage = result.preparingForDisplay() ?? result
                return
            }
        }
        let result = profile.avatarData.flatMap(UIImage.init(data:))
        avatarImage = result?.preparingForDisplay() ?? result
    }
}
