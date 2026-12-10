import SwiftUI
import UIKit

@MainActor
struct SettingsView: View {
    @ObservedObject var state: AppState
    @Environment(\.settingsNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var avatarImageCache = SettingsAvatarImageCache()
    @StateObject private var editorAvatarCache = SettingsAvatarImageCache()
    @State private var showLogout = false
    @State private var logoutRequested = false
    @State private var editDraft: LocalProfile?
    @State private var initialProfile: LocalProfile?
    @State private var editName = ""
    @State private var editRevision = 0
    @State private var avatarRoute: AvatarEditorRoute?
    @State private var saving = false
    @State private var editError: String?
    @State private var customEdgeAvailable = false
    @State private var profilePhotoIsOver = false
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var rootBarHeight: CGFloat = 60
    private var isEditing: Bool { editDraft != nil }
    private var brand: Color {
        colorScheme == .dark ? Color(red: 166 / 255, green: 154 / 255, blue: 242 / 255)
                             : Color(red: 112 / 255, green: 101 / 255, blue: 196 / 255)
    }
    private var canSave: Bool {
        let name = editName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !saving && !name.isEmpty && name.utf16.count <= 64
    }

    var body: some View {
        lifecyclePage
        .alert("退出当前账号？", isPresented: $showLogout) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) {
                guard !logoutRequested,
                      (try? state.requireCurrentAccount(revision: state.authenticationRevision)) != nil else { return }
                logoutRequested = true
                Task { await state.logout() }
            }
        } message: { Text("本机已保存的个人资料会保留，重新验证同一账号后可继续使用。") }
        .task { avatarImageCache.update(data: state.currentProfile.avatarData) }
        .onChange(of: state.currentProfile.avatarData) { _, data in avatarImageCache.update(data: data) }
        .onChange(of: editDraft?.avatarData) { _, data in editorAvatarCache.update(data: data) }
    }

    private var lifecyclePage: some View {
        settingsPage
        .sheet(item: $avatarRoute) { route in
            AccountAvatarEditor(state: state, route: route) { avatar, source, crop in
                guard let draft = editDraft, (try? state.requireCurrentAccount(revision: editRevision)) != nil else { return }
                editDraft = ProfileDraftState.updatingAvatar(avatar, source: source, crop: crop, in: draft)
            }
            .modifier(AccountAvatarSheetSizing(isCrop: false))
        }
        .alert("保存失败", isPresented: Binding(get: { editError != nil }, set: { if !$0 { editError = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(editError ?? "") }
        .onChange(of: state.authenticationRevision) { _, revision in
            if isEditing && revision != editRevision { endEditing() }
        }
        .onChange(of: state.selectedTab) { _, tab in
            if tab != .settings && isEditing { endEditing() }
            updateStaticBackdrop()
        }
        .onAppear { updateStaticBackdrop() }
        .onChange(of: scenePhase) { _, _ in updateStaticBackdrop() }
        .onChange(of: reduceMotion) { _, _ in updateStaticBackdrop() }
        .onChange(of: dynamicTypeSize) { _, _ in updateStaticBackdrop() }
        .onChange(of: state.currentProfile.avatarData) { _, _ in updateStaticBackdrop() }
        .onChange(of: isEditing) { _, _ in updateStaticBackdrop() }
        .onDisappear {
            if avatarRoute == nil && isEditing { endEditing() }
        }
    }

    private var settingsPage: some View {
        Group {
            if #available(iOS 18.0, *), !reduceMotion, !dynamicTypeSize.isAccessibilitySize, state.currentProfile.avatarData != nil {
                #if TELEGRAM_PROFILE_V2
                TelegramSettingsPage(profile: editDraft ?? state.currentProfile, editing: isEditing,
                                     active: state.selectedTab == .settings && scenePhase == .active,
                                     barHeight: navigator?.usesCustomNavigation == true ? rootBarHeight : nil,
                                     navigationBar: navigator?.usesCustomNavigation == true ? navigator?.rootBar : nil,
                                     content: AnyView(activeContent), onPhotoAppearanceChanged: { profilePhotoIsOver = $0 })
                    .accessibilityIdentifier("HANDHELPER_TELEGRAM_PROFILE_V2_ACTIVE")
                    .toolbarColorScheme(profilePhotoIsOver ? .dark : nil, for: .navigationBar)
                #else
                AccountPullAvatarPage(profile: editDraft ?? state.currentProfile, isEditing: isEditing,
                                      authenticationRevision: state.authenticationRevision,
                                      isActive: state.selectedTab == .settings && scenePhase == .active,
                                      rootBarHeight: navigator?.usesCustomNavigation == true ? rootBarHeight : nil) { activeContent }
                #endif
            } else {
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        staticHeader.id("settings-avatar-header")
                        activeContent.padding(.top, isEditing ? 14 : 40)
                    }
                    .frame(maxWidth: 600).frame(maxWidth: .infinity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: isEditing)
                }
                .modifier(AccountSoftScrollEdge(customActive: customEdgeAvailable && state.selectedTab == .settings))
                .onChange(of: isEditing) { _, editing in
                    if editing { withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo("settings-avatar-header", anchor: .top) } }
                }
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(navigator?.usesCustomNavigation == true ? .hidden : .visible, for: .navigationBar)
        .overlay(alignment: .top) {
            if let navigator, navigator.usesCustomNavigation {
                SettingsRootBarHost(bar: navigator.rootBar, item: rootNavigationItem)
                    .frame(height: rootBarHeight)
            }
        }
        .toolbar {
            if navigator?.usesCustomNavigation != true && isEditing {
                ToolbarItem(placement: .topBarLeading) {
                    Button { endEditing() } label: { Image(systemName: "xmark") }.accessibilityLabel("取消")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if #available(iOS 26.0, *) {
                        Button { saveProfile() } label: { Image(systemName: "checkmark") }
                            .buttonStyle(.borderedProminent).tint(brand)
                            .disabled(!canSave).accessibilityLabel("确认")
                    } else {
                        Button { saveProfile() } label: { Image(systemName: "checkmark") }
                            .foregroundStyle(brand).disabled(!canSave).accessibilityLabel("确认")
                    }
                }
            } else if navigator?.usesCustomNavigation != true {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑") { beginEditing() }
                }
            }
        }
    }

    private var rootNavigationItem: SettingsPageNavigationItem {
        if isEditing {
            let cancel = SettingsPageNavigationItem.Action(title: "取消", systemImage: "xmark") { endEditing() }
            let confirm = SettingsPageNavigationItem.Action(title: "确认", systemImage: "checkmark", enabled: canSave, prominent: true) { saveProfile() }
            return SettingsPageNavigationItem(title: "", leading: [cancel], trailing: [confirm])
        }
        let edit = SettingsPageNavigationItem.Action(title: "编辑", systemImage: "") { beginEditing() }
        return SettingsPageNavigationItem(title: "", trailing: [edit])
    }

    private func updateStaticBackdrop() {
        guard let navigator, navigator.usesCustomNavigation else { return }
        if #available(iOS 18.0, *), !reduceMotion, !dynamicTypeSize.isAccessibilitySize, state.currentProfile.avatarData != nil { return }
        navigator.rootBar.onRootBlurAvailabilityChanged = { available in
            DispatchQueue.main.async { customEdgeAvailable = available }
        }
        navigator.rootBar.updateRootBackdrop(progress: 0, editing: isEditing, offset: 0,
                                             active: state.selectedTab == .settings && scenePhase == .active)
    }

    private var staticHeader: some View {
        VStack(spacing: 16) {
            Group {
                if let image = isEditing ? editorAvatarCache.image : avatarImageCache.image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(.secondary)
                }
            }
            .frame(width: 112, height: 112)
            .background(Color(uiColor: .tertiarySystemFill)).clipShape(Circle())
            .accessibilityLabel("个人头像")
            if !isEditing {
                Text(state.currentProfile.resolvedDisplayName)
                    .font(.title.bold()).multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .transition(.opacity)
            }
        }
        .padding(.top, navigator?.usesCustomNavigation == true ? SettingsAvatarHeaderLayout.avatarTop(barHeight: rootBarHeight) : 32)
        .modifier(SettingsRowFrameProbe(name: "个人资料头部"))
    }

    private var activeContent: some View {
        ZStack {
            if isEditing { editContent.transition(.opacity) }
            else { settingsContent.transition(.opacity) }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: isEditing)
    }

    private var editContent: some View {
        VStack(spacing: 16) {
            if #available(iOS 26.0, *) {
                Button("更改头像") { openAvatarEditor() }
                    .foregroundStyle(brand).buttonStyle(.glass).buttonBorderShape(.capsule)
            } else {
                Button("更改头像") { openAvatarEditor() }.foregroundStyle(brand)
            }
            VStack(alignment: .leading, spacing: 8) {
                TextField("显示名称", text: $editName)
                    .textContentType(.nickname).autocorrectionDisabled().padding(16)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                Text("头像和显示名称仅保存在此设备。")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 32)
    }

    private func beginEditing() {
        let revision = state.authenticationRevision
        guard !isEditing, (try? state.requireCurrentAccount(revision: revision)) != nil else { return }
        let profile = state.currentProfile
        editRevision = revision
        initialProfile = profile
        editName = profile.resolvedDisplayName
        editorAvatarCache.update(data: profile.avatarData)
        state.isSettingsProfileEditing = true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { editDraft = profile }
    }

    private func endEditing() {
        avatarRoute = nil
        initialProfile = nil
        saving = false
        editError = nil
        state.isSettingsProfileEditing = false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { editDraft = nil }
    }

    private func openAvatarEditor() {
        guard let draft = editDraft, avatarRoute == nil,
              (try? state.requireCurrentAccount(revision: editRevision)) != nil else { return }
        avatarRoute = AvatarEditorRoute(revision: editRevision, initialAvatar: draft.avatarData,
                                        initialSource: draft.avatarSourceData, initialCrop: draft.avatarCrop)
    }

    private func saveProfile() {
        guard canSave, let draft = editDraft, let original = initialProfile else { return }
        saving = true
        do {
            _ = try state.requireCurrentAccount(revision: editRevision)
            let result = ProfileDraftState.unifiedCandidate(draft: draft, name: editName, original: original)
            try state.saveLocalProfile(result, revision: editRevision)
            endEditing()
        } catch {
            saving = false
            editError = error.localizedDescription
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let error = state.profileError {
                Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal, 4)
            }
            settingsGroup("偏好设置") {
                settingsRow("时间设置", symbol: "clock", color: .systemBlue) {
                    navigator?.push(title: "时间设置") { AcademicTimeView(state: state) }
                }
                settingsDivider
                settingsRow("个性化", symbol: "paintpalette", color: .systemPurple) {
                    navigator?.push(title: "个性化") { PersonalizationView(state: state) }
                }
                settingsDivider
                settingsRow("生活首页", symbol: "house", color: .systemOrange) {
                    navigator?.push(title: "生活首页") { LifeHomeSettingsView(state: state) }
                }
            }
            settingsGroup("数据与助手") {
                settingsRow("数据与导入", symbol: "square.and.arrow.down", color: .systemTeal) {
                    navigator?.push(title: "数据与导入") { DataImportView(state: state) }
                }
                settingsDivider
                settingsRow("AI 模型配置", symbol: "sparkles", color: .systemIndigo) {
                    navigator?.push(title: "AI 模型配置") { AIModelSettingsView(state: state) }
                }
                settingsDivider
                SettingsNavigationButton {
                    navigator?.push(title: "关于航的助手") { AboutHandHelperView() }
                } label: {
                    SettingsNavigationRow(title: "关于航的助手", assetName: "BrandMark")
                }
                .padding(.horizontal, 16)
                .modifier(SettingsRowFrameProbe(name: "关于航的助手"))
            }
            Button(role: .destructive) {
                guard (try? state.requireCurrentAccount(revision: state.authenticationRevision)) != nil else { return }
                showLogout = true
            } label: {
                Text("退出登录").frame(maxWidth: .infinity, minHeight: 52)
            }
            .disabled(logoutRequested)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
        .padding(.horizontal, 20).padding(.bottom, 32)
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote).foregroundStyle(.secondary).padding(.leading, 16)
            VStack(spacing: 0, content: content)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var settingsDivider: some View {
        Color.clear.frame(height: 0).overlay(alignment: .top) { Divider().padding(.leading, 58) }
    }

    private func settingsRow(_ title: String, symbol: String, color: UIColor, action: @escaping () -> Void) -> some View {
        SettingsNavigationButton(action: action) {
            SettingsNavigationRow(title: title, symbol: symbol, color: Color(uiColor: color))
        }
        .padding(.horizontal, 16)
        .modifier(SettingsRowFrameProbe(name: title))
    }
}

#if DEBUG || SETTINGS_LAYOUT_TESTING
struct SettingsRowFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}
#endif

struct SettingsRowFrameProbe: ViewModifier {
    let name: String
    @ViewBuilder func body(content: Content) -> some View {
        #if DEBUG || SETTINGS_LAYOUT_TESTING
        content.background {
            GeometryReader { proxy in
                Color.clear.preference(key: SettingsRowFramesKey.self, value: [name: proxy.frame(in: .global)])
            }
        }
        #else
        content
        #endif
    }
}
/// Decodes only when avatar bytes change; rendering the Settings row never decodes image data.
@MainActor
final class SettingsAvatarImageCache: ObservableObject {
    @Published private(set) var image: UIImage?
    private var sourceData: Data?

    func update(data: Data?) {
        guard data != sourceData else { return }
        sourceData = data
        image = data.flatMap { UIImage(data: $0) }
    }
}

private struct AboutHandHelperView: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
    }

    var body: some View {
        content.navigationTitle("关于航的助手").navigationBarTitleDisplayMode(.inline)
    }

    private var content: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    Image("BrandMark")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(.white.opacity(0.7), lineWidth: 1)
                        }
                        .shadow(color: Color.accentColor.opacity(0.24), radius: 10, y: 5)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("航的助手")
                            .font(.title3.weight(.bold))
                        Text("Hand Helper")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("版本 \(version)（Build \(build)）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.thinMaterial, in: Capsule())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(18)
                .background(Color.accentColor.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            Section("应用说明") {
                Text("为个人使用场景设计的课程表与成绩分析助手。课程和成绩通过你主动导入的文件获取。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                AboutInfoRow(title: "使用范围", detail: "仅供本人使用", symbol: "person.crop.circle")
                AboutInfoRow(title: "数据处理", detail: "主动导入文件，由已登录后端解析并保存", symbol: "arrow.triangle.2.circlepath")
            }

            Section("帮助中心") {
                DisclosureGroup("导入打印课表") {
                    Text("在教务系统保存 .xls 打印课表，进入“数据与导入”选择文件；首次导入后设置学期第一周周一。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                DisclosureGroup("导入成绩分析") {
                    Text("选择 .xls 或 HTML 成绩文件，检查预览并确认导入。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                DisclosureGroup("使用 AI 成绩分析") {
                    Text("先配置 HTTPS 模型服务、模型和 API Key，再到分析页主动生成分析建议。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            }

            Section("隐私与安全") {
                AboutInfoRow(title: "本地资料", detail: "头像、显示名称和壁纸保存在此设备。", symbol: "iphone")
                AboutInfoRow(title: "导入文件", detail: "原始课表和成绩文件仅用于当次解析，不作为文件持久保存。", symbol: "doc.badge.arrow.up")
                AboutInfoRow(title: "后端服务", detail: "确认导入后，解析后的课程和成绩保存在已登录后端，用于课表和成绩功能。", symbol: "server.rack")
                AboutInfoRow(title: "第三方 AI", detail: "仅在你主动生成分析时，当前学期必要的课程和成绩信息会发送至已配置的模型服务。", symbol: "sparkles")
                AboutInfoRow(title: "模型密钥", detail: "API Key 由后端安全保存，客户端不会通过读取配置回显明文。", symbol: "key")
            }

            Section("版本信息") {
                LabeledContent("客户端", value: "原生 iOS")
                LabeledContent("版本", value: version)
                LabeledContent("Build", value: build)
            }
        }
    }
}

private struct AboutInfoRow: View {
    let title: String
    let detail: String
    let symbol: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .frame(width: 28, height: 20)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
