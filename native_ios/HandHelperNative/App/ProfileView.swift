import PhotosUI
import SwiftUI
import UIKit

enum ProfileDraftState {
    static func unifiedCandidate(draft: LocalProfile, name: String, original: LocalProfile) -> LocalProfile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = draft
        result.displayName = trimmed == original.resolvedDisplayName ? original.displayName : trimmed
        return result
    }

    static func updatingName(_ name: String, in latest: LocalProfile) -> LocalProfile {
        var result = latest
        result.displayName = name
        return result
    }

    static func updatingAvatar(_ avatar: Data?, source: Data? = nil, crop: AvatarCropRect? = nil,
                               in latest: LocalProfile) -> LocalProfile {
        var result = latest
        result.avatarData = avatar
        result.avatarSourceData = avatar == nil ? nil : source
        result.avatarCrop = avatar == nil ? nil : crop
        return result
    }

    static func candidate(original: LocalProfile, name: String, avatar: Data?) -> LocalProfile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedName = trimmed == original.resolvedDisplayName ? original.displayName : trimmed
        var result = original
        result.displayName = savedName
        if avatar != original.avatarData {
            result.avatarData = avatar
            result.avatarSourceData = nil
            result.avatarCrop = nil
        }
        return result
    }

    static func isDirty(original: LocalProfile, name: String, avatar: Data?) -> Bool {
        candidate(original: original, name: name, avatar: avatar) != original
    }
}

enum ProfilePresentation: Equatable {
    case sheet, navigation
}

enum AccountSettingsConfirmation: Equatable {
    case removeAvatar, discardChanges

    var title: String {
        switch self {
        case .removeAvatar: "移除头像？"
        case .discardChanges: "放弃未保存的修改？"
        }
    }
}

enum AccountSettingsAlert: Equatable {
    case logout(hasUnsavedChanges: Bool)
    case profileError(String)
    case discardChanges

    var title: String {
        switch self {
        case .logout: "退出当前账号？"
        case .profileError: "个人资料操作失败"
        case .discardChanges: AccountSettingsConfirmation.discardChanges.title
        }
    }

    var message: String {
        switch self {
        case .logout(let hasUnsavedChanges):
            return hasUnsavedChanges
                ? "未保存的头像或显示名称修改将被放弃。本机已保存的个人资料会保留。"
                : "本机已保存的个人资料会保留，重新验证同一账号后可继续使用。"
        case .profileError(let message):
            return message
        case .discardChanges:
            return ""
        }
    }
}
