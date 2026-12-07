import SwiftUI
import PhotosUI
import UIKit
import CoreImage

private struct AvatarEditorRoute: Identifiable {
    let id = UUID()
    let revision: Int
    let initialAvatar: Data?
    let initialSource: Data?
    let initialCrop: AvatarCropRect?
}

private struct AvatarCropRoute: Identifiable {
    let id = UUID()
    let source: Data
    let initialCrop: AvatarCropRect?
}

@MainActor
struct ProfileView: View {
    @ObservedObject var state: AppState
    let revision: Int
    let presentation: ProfilePresentation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.settingsNavigator) private var settingsNavigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var avatarRoute: AvatarEditorRoute?
    @State private var showNameEditor = false
    @State private var showLogout = false
    @State private var logoutRequested = false

    init(state: AppState, revision: Int, presentation: ProfilePresentation = .sheet) {
        self.state = state
        self.revision = revision
        self.presentation = presentation
    }

    var body: some View {
        Group {
            if presentation == .sheet { NavigationStack { content } }
            else { content }
        }
        .sheet(item: $avatarRoute) { route in
            AccountAvatarEditor(state: state, route: route)
                .modifier(AccountAvatarSheetSizing(isCrop: false))
        }
        .sheet(isPresented: $showNameEditor) {
            AccountNameEditor(state: state, revision: revision)
        }
        .alert("退出当前账号？", isPresented: $showLogout) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) {
                guard !logoutRequested,
                      (try? state.requireCurrentAccount(revision: revision)) != nil else { return }
                logoutRequested = true
                Task { await state.logout() }
            }
        } message: { Text("本机已保存的个人资料会保留，重新验证同一账号后可继续使用。") }
        .onChange(of: state.authenticationRevision) { _, current in
            guard current != revision else { return }
            avatarRoute = nil
            showNameEditor = false
            if presentation == .navigation, let settingsNavigator { settingsNavigator.pop() }
            else { dismiss() }
        }
    }

    private var content: some View {
        accountScroll
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("账户设置").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presentation == .sheet {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }

    @ViewBuilder private var accountScroll: some View {
        if #available(iOS 18.0, *), !reduceMotion, state.currentProfile.avatarData != nil {
            AccountPullAvatarPage(profile: state.currentProfile, profileError: state.profileError,
                                  logoutDisabled: logoutRequested,
                                  openAvatar: openAvatar, openName: { showNameEditor = true },
                                  logout: requestLogout)
        } else {
            staticAccountScroll
        }
    }

    private var staticAccountScroll: some View {
        ScrollView {
            VStack(spacing: 0) {
                avatarButton.padding(.top, 32)
                Button { showNameEditor = true } label: {
                    Text(state.currentProfile.resolvedDisplayName)
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                        .overlay(alignment: .trailing) {
                            Image(systemName: "pencil")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .offset(x: 24).accessibilityHidden(true)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("编辑名称，\(state.currentProfile.resolvedDisplayName)")
                .padding(.horizontal, 32).padding(.top, 16)
                if let profileError = state.profileError {
                    Text(profileError).font(.footnote).foregroundStyle(.red)
                        .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.top, 12)
                }
                Button(role: .destructive, action: requestLogout) {
                    Text("退出登录").frame(maxWidth: .infinity, minHeight: 52)
                }
                .disabled(logoutRequested)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 20).padding(.top, 40)
            }
            .frame(maxWidth: 600).frame(maxWidth: .infinity)
        }
    }

    private var avatarButton: some View {
        Button(action: openAvatar) {
            AccountAvatar(data: state.currentProfile.avatarData).frame(width: 112, height: 112)
        }
        .buttonStyle(.plain).accessibilityLabel("编辑头像")
    }

    private func openAvatar() {
        guard avatarRoute == nil, !showNameEditor,
              (try? state.requireCurrentAccount(revision: revision)) != nil else { return }
        let profile = state.currentProfile
        avatarRoute = AvatarEditorRoute(revision: revision, initialAvatar: profile.avatarData,
                                        initialSource: profile.avatarSourceData, initialCrop: profile.avatarCrop)
    }

    private func requestLogout() {
        guard (try? state.requireCurrentAccount(revision: revision)) != nil else { return }
        showLogout = true
    }
}

private struct AccountAvatarSheetSizing: ViewModifier {
    let isCrop: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            if UIDevice.current.userInterfaceIdiom == .pad {
                if isCrop { content.presentationSizing(.page) }
                else { content.presentationSizing(.form) }
            } else {
                content.presentationDetents([.large])
            }
        } else {
            content
        }
    }
}

private struct AccountAvatar: View {
    let data: Data?
    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().scaledToFit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .tertiarySystemFill)).clipShape(Circle())
    }
}

/// A single draft owns the name and all three avatar fields until the user confirms.
@MainActor
struct ProfileUnifiedEditor: View {
    @ObservedObject var state: AppState
    let revision: Int
    @Environment(\.settingsNavigator) private var navigator
    @Environment(\.colorScheme) private var colorScheme
    private let initialProfile: LocalProfile
    @State private var draft: LocalProfile
    @State private var name: String
    @State private var avatarRoute: AvatarEditorRoute?
    @State private var saving = false
    @State private var error: String?

    init(state: AppState, revision: Int) {
        self.state = state
        self.revision = revision
        self.initialProfile = state.currentProfile
        _draft = State(initialValue: state.currentProfile)
        _name = State(initialValue: state.currentProfile.resolvedDisplayName)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !saving && !trimmedName.isEmpty && trimmedName.utf16.count <= 64 }
    private var brand: Color {
        colorScheme == .dark ? Color(red: 166 / 255, green: 154 / 255, blue: 242 / 255)
                             : Color(red: 112 / 255, green: 101 / 255, blue: 196 / 255)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                AccountAvatar(data: draft.avatarData).frame(width: 112, height: 112)
                    .accessibilityLabel("个人头像")
                Button("更改头像") { openAvatar() }
                VStack(alignment: .leading, spacing: 8) {
                    TextField("显示名称", text: $name)
                        .textContentType(.nickname).autocorrectionDisabled()
                        .padding(16)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 14))
                    Text("头像和显示名称仅保存在此设备。")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
                .padding(.top, 8)
            }
            .padding(.top, 32).padding(.horizontal, 20).padding(.bottom, 32)
            .frame(maxWidth: 600).frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { navigator?.pop() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("取消")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { save() } label: { Image(systemName: "checkmark") }
                    .foregroundStyle(brand).disabled(!canSave).accessibilityLabel("确认")
            }
        }
        .sheet(item: $avatarRoute) { route in
            AccountAvatarEditor(state: state, route: route) { avatar, source, crop in
                draft = ProfileDraftState.updatingAvatar(avatar, source: source, crop: crop, in: draft)
            }
            .modifier(AccountAvatarSheetSizing(isCrop: false))
        }
        .onChange(of: state.authenticationRevision) { _, current in
            guard current != revision else { return }
            avatarRoute = nil
            navigator?.pop()
        }
        .alert("保存失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func openAvatar() {
        guard avatarRoute == nil, (try? state.requireCurrentAccount(revision: revision)) != nil else { return }
        avatarRoute = AvatarEditorRoute(revision: revision, initialAvatar: draft.avatarData,
                                        initialSource: draft.avatarSourceData, initialCrop: draft.avatarCrop)
    }

    private func save() {
        guard canSave else { return }
        saving = true
        do {
            _ = try state.requireCurrentAccount(revision: revision)
            let result = ProfileDraftState.unifiedCandidate(draft: draft, name: name, original: initialProfile)
            try state.saveLocalProfile(result, revision: revision)
            navigator?.pop()
        } catch {
            saving = false
            self.error = error.localizedDescription
        }
    }
}

@MainActor
private struct AccountNameEditor: View {
    @ObservedObject var state: AppState
    let revision: Int
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var error: String?
    @FocusState private var nameFocused: Bool
    init(state: AppState, revision: Int) {
        self.state = state; self.revision = revision
        _name = State(initialValue: state.currentProfile.resolvedDisplayName)
    }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !trimmed.isEmpty && trimmed.utf16.count <= 64 && trimmed != state.currentProfile.resolvedDisplayName
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("显示名称", text: $name)
                    .textContentType(.nickname).autocorrectionDisabled()
                    .focused($nameFocused)
            }
                .navigationTitle("编辑名称").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("确认") { save() }.disabled(!canSave)
                    }
                }
        }
        .modifier(AccountNameSheetSizing())
        .task { nameFocused = true }
        .alert("保存失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
    private func save() {
        guard canSave else { return }
        do {
            _ = try state.requireCurrentAccount(revision: revision)
            let latest = ProfileDraftState.updatingName(trimmed, in: state.currentProfile)
            try state.saveLocalProfile(latest, revision: revision)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct AccountNameSheetSizing: ViewModifier {
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @ViewBuilder func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            if #available(iOS 18.0, *) {
                content.presentationSizing(.form.fitted(horizontal: false, vertical: true))
            } else {
                content
            }
        } else if verticalSizeClass == .compact {
            content.presentationDetents([.large])
        } else {
            content.presentationDetents([.medium])
        }
    }
}

@MainActor
private struct AccountAvatarEditor: View {
    @ObservedObject var state: AppState
    let route: AvatarEditorRoute
    private let onApply: ((Data?, Data?, AvatarCropRect?) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Data?
    @State private var draftSource: Data?
    @State private var draftCrop: AvatarCropRect?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var cropRoute: AvatarCropRoute?
    @State private var busy = false
    @State private var error: String?
    @State private var background = Color(white: 0.72)
    @State private var foreground = Color.black
    @State private var usesLightForeground = false
    @State private var generation = 0
    init(state: AppState, route: AvatarEditorRoute,
         onApply: ((Data?, Data?, AvatarCropRect?) -> Void)? = nil) {
        self.state = state; self.route = route
        self.onApply = onApply
        _draft = State(initialValue: route.initialAvatar)
        _draftSource = State(initialValue: route.initialSource)
        _draftCrop = State(initialValue: route.initialCrop)
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        let avatarSide = max(0, min(geometry.size.width * 0.72, 360))
                        ZStack {
                            AccountAvatar(data: draft)
                                .frame(width: avatarSide, height: avatarSide)
                            if draft != nil {
                                removeAvatarButton
                                    .position(x: avatarSide * (0.5 + 0.5 / sqrt(2)),
                                              y: avatarSide * (0.5 - 0.5 / sqrt(2)))
                            }
                        }
                        .frame(width: avatarSide, height: avatarSide)
                        customizeButton
                        photoPicker.padding(.top, 12)
                        if busy { ProgressView() }
                    }
                    .foregroundStyle(foreground)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80).padding(.bottom, 32)
                }
                .overlay(alignment: .top) {
                    HStack {
                        control("xmark", label: "取消") {
                            generation += 1
                            dismiss()
                        }
                        Spacer()
                        control("checkmark", label: "确认") { save() }.disabled(busy)
                    }.padding(.horizontal, 16).padding(.top, 8)
                }
            }
        }
        .preferredColorScheme(usesLightForeground ? .dark : .light)
        .interactiveDismissDisabled(true)
        .onAppear { updateColor() }
        .onChange(of: draft) { _, _ in updateColor() }
        .onChange(of: selectedPhoto) { _, item in selectPhoto(item) }
        .sheet(item: $cropRoute) { crop in
            AvatarCropView(source: crop.source, circularPreview: true, initialCrop: crop.initialCrop) { cropped, rect in
                guard (try? state.requireCurrentAccount(revision: route.revision)) != nil else { return }
                draft = cropped
                draftSource = crop.source
                draftCrop = rect
                cropRoute = nil
            }
            .modifier(AccountAvatarSheetSizing(isCrop: true))
        }
        .alert("头像操作失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
    @ViewBuilder private func control(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
        }.foregroundStyle(foreground).accessibilityLabel(label)
        if #available(iOS 26.0, *) { button.buttonStyle(.glass).buttonBorderShape(.circle).frame(width: 44, height: 44) }
        else { button.buttonStyle(.plain).frame(width: 44, height: 44).background(foreground.opacity(0.15), in: Circle()) }
    }
    @ViewBuilder private var removeAvatarButton: some View {
        let button = Button { draft = nil; draftSource = nil; draftCrop = nil } label: {
            Image(systemName: "minus").font(.system(size: 14, weight: .semibold))
                .frame(width: 18, height: 18)
        }.foregroundStyle(foreground).accessibilityLabel("移除头像")
        if #available(iOS 26.0, *) {
            button.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.mini)
                .frame(width: 44, height: 44).contentShape(Circle())
        } else {
            button.buttonStyle(.plain).frame(width: 32, height: 32)
                .background(foreground.opacity(0.18), in: Circle()).frame(width: 44, height: 44).contentShape(Circle())
        }
    }
    @ViewBuilder private var customizeButton: some View {
        let button = Button {
            if let source = draftSource ?? draft {
                cropRoute = AvatarCropRoute(source: source, initialCrop: draftSource == nil ? nil : draftCrop)
            }
        } label: {
            Text("自定义").font(.system(size: 16, weight: .medium))
                .padding(.horizontal, 12)
        }
        .disabled(draft == nil || busy)
        if #available(iOS 26.0, *) {
            button.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
        } else {
            button.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
        }
    }
    private var photoPicker: some View {
        VStack(spacing: 10) {
            Text("照片").font(.subheadline.weight(.medium))
            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.system(size: 23, weight: .medium))
                        .frame(width: 60, height: 60)
                        .background(foreground.opacity(0.15), in: Circle())
                    Text("从相册选择").font(.footnote)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityLabel("从相册选择")
        }
    }
    private func save() {
        guard !busy else { return }
        do {
            _ = try state.requireCurrentAccount(revision: route.revision)
            if let onApply {
                onApply(draft, draftSource, draftCrop)
                dismiss()
                return
            }
            let latest = ProfileDraftState.updatingAvatar(draft, source: draftSource, crop: draftCrop,
                                                         in: state.currentProfile)
            try state.saveLocalProfile(latest, revision: route.revision)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
    private func selectPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        generation += 1
        let token = generation
        busy = true
        Task {
            defer { if token == generation { busy = false; selectedPhoto = nil } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { return }
                let prepared = try await AvatarImageProcessor.prepare(data)
                guard token == generation else { return }
                _ = try state.requireCurrentAccount(revision: route.revision)
                cropRoute = AvatarCropRoute(source: prepared, initialCrop: nil)
            } catch {
                guard token == generation, (try? state.requireCurrentAccount(revision: route.revision)) != nil else { return }
                self.error = error.localizedDescription
            }
        }
    }
    private func updateColor() {
        guard let draft, let image = UIImage(data: draft), let ci = CIImage(image: image),
              let filter = CIFilter(name: "CIAreaAverage") else {
            background = Color(white: 0.72); foreground = .black; usesLightForeground = false; return
        }
        filter.setValue(ci, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: ci.extent), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage else { return }
        var pixel: [UInt8] = [0, 0, 0, 0]
        CIContext(options: [.workingColorSpace: NSNull()]).render(output, toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let r = Double(pixel[0]) / 255, g = Double(pixel[1]) / 255, b = Double(pixel[2]) / 255
        background = Color(red: r, green: g, blue: b)
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        usesLightForeground = luminance <= 0.179
        foreground = usesLightForeground ? .white : .black
    }
}
