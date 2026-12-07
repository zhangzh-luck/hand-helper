import SwiftUI
import UIKit

struct AccountAvatarHapticLatch {
    private(set) var didFire = false

    mutating func crossedThreshold(from old: CGFloat, to new: CGFloat, startingAt start: CGFloat) -> Bool {
        guard !didFire else { return false }
        let crossed = start < 0.5 ? (old < 0.5 && new >= 0.5) : (old >= 0.5 && new < 0.5)
        guard crossed else { return false }
        didFire = true
        return true
    }
}

/// Owns the scroll-driven state so changes during a drag stay within this page.
@available(iOS 18.0, *)
struct AccountPullAvatarPage: View {
    let profile: LocalProfile
    let profileError: String?
    let logoutDisabled: Bool
    let openAvatar: () -> Void
    let openName: () -> Void
    let logout: () -> Void

    @State private var progress: CGFloat = 0
    @State private var startProgress: CGFloat = 0
    @State private var startOffset: CGFloat = 0
    @State private var isTracking = false
    @State private var titleSize: CGSize = .zero
    @State private var avatarImage: UIImage?
    @State private var hapticLatch = AccountAvatarHapticLatch()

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
        _avatarImage = State(initialValue: profile.avatarData.flatMap(UIImage.init(data:)))
    }

    var body: some View {
        GeometryReader { viewport in
            let width = min(max(0, viewport.size.width), 600)
            let imageSide = width
            let topInset = max(0, viewport.frame(in: .global).minY)
            let defaultHeight = 160 + max(titleSize.height, 28)
            let expandedHeight = max(defaultHeight, imageSide - topInset)
            let headerHeight = defaultHeight + (expandedHeight - defaultHeight) * progress

            ScrollView {
                VStack(spacing: 0) {
                    header(width: width, imageSide: imageSide, topInset: topInset,
                           height: headerHeight)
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
                .frame(maxWidth: 600).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.always, axes: .vertical)
            .scrollClipDisabled()
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                guard isTracking else { return }
                let delta = startOffset - offset
                let next = min(1, max(0, startProgress + delta / pullDistance))
                if hapticLatch.crossedThreshold(from: progress, to: next, startingAt: startProgress) {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                }
                progress = next
            }
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting {
                    isTracking = true
                    hapticLatch = AccountAvatarHapticLatch()
                    startProgress = progress
                    let offset = context.geometry.contentOffset.y + context.geometry.contentInsets.top
                    startOffset = progress > 0 ? offset : min(offset, 0)
                } else if isTracking {
                    isTracking = false
                    let velocity = context.velocity?.dy ?? 0
                    let projection = min(0.2, max(-0.2, -velocity * 0.00015))
                    let target: CGFloat = progress + projection >= 0.5 ? 1 : 0
                    withAnimation(.spring(duration: 0.35, bounce: 0.08)) { progress = target }
                }
            }
            .onAppear { loadAvatar() }
            .onChange(of: profile.avatarData) { _, _ in loadAvatar() }
            .onChange(of: profile.avatarSourceData) { _, _ in loadAvatar() }
            .onChange(of: profile.avatarCrop) { _, _ in loadAvatar() }
        }
        .toolbarColorScheme(progress > 0.5 ? .dark : nil, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("账户设置").font(.headline)
                    .opacity(max(0, min(1, 1 - progress)))
                    .accessibilityHidden(progress >= 1)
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
                guard !isTracking else { return }
                openAvatar()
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
            .buttonStyle(.plain).accessibilityLabel("编辑头像")
            .position(x: width / 2, y: imageY)

            Button {
                guard !isTracking else { return }
                openName()
            } label: {
                Text(profile.resolvedDisplayName)
                    .font(.title.weight(progress > 0.5 ? .semibold : .bold)).multilineTextAlignment(.center)
                    .foregroundStyle(progress > 0.5 ? Color.white : Color.primary)
                    .overlay(alignment: .trailing) {
                        Image(systemName: "pencil").font(.subheadline)
                            .foregroundStyle(progress > 0.5 ? Color.white.opacity(0.8) : Color.secondary)
                            .offset(x: 24).accessibilityHidden(true)
                    }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { titleSize = $0 }
                    .frame(maxWidth: max(0, width - 64))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑名称，\(profile.resolvedDisplayName)")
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
