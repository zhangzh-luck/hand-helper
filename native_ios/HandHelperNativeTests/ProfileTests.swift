import XCTest
import ImageIO
import UIKit
@testable import HandHelperNative

final class ProfileTests: XCTestCase {
    func testAvatarPullFromTopAllowsReverseAndTransfersRemainingScroll() {
        var open = AccountAvatarPullSession()
        XCTAssertNil(open.move(120, expanded: false))
        XCTAssertEqual(open.move(121, expanded: false), true)
        XCTAssertNil(open.move(-50, expanded: true))
        XCTAssertEqual(open.move(-55, expanded: true), false)
        XCTAssertEqual(open.offset(-55, expanded: false, maxOffset: 500), 0)
        XCTAssertEqual(open.offset(-85, expanded: false, maxOffset: 500), 30)
        XCTAssertEqual(open.offset(-30, expanded: false, maxOffset: 500), 0)
        XCTAssertNil(open.release(-85, velocity: -2000, expanded: false))
    }

    func testAvatarPullFromScrolledListCountsOnlyTravelPastTop() {
        var pull = AccountAvatarPullSession(startOffset: 300, maxOffset: 600)
        XCTAssertEqual(pull.offset(100, expanded: false, maxOffset: 600), 200)
        XCTAssertNil(pull.move(300, expanded: false))
        XCTAssertEqual(pull.offset(300, expanded: false, maxOffset: 600), 0)
        XCTAssertNil(pull.move(420, expanded: false))
        XCTAssertEqual(pull.move(421, expanded: false), true)
        XCTAssertEqual(pull.move(249, expanded: true), false)
        XCTAssertEqual(pull.offset(219, expanded: false, maxOffset: 600), 30)
        XCTAssertNil(pull.move(369, expanded: false))
        XCTAssertEqual(pull.move(370, expanded: false), true)
        XCTAssertNil(pull.release(370, velocity: 2000, expanded: true))
    }

    func testAvatarPullUnfinishedAndOverscrollReattachment() {
        var pull = AccountAvatarPullSession(startOffset: 300, maxOffset: 600)
        XCTAssertNil(pull.move(380, expanded: false))
        XCTAssertNil(pull.release(380, velocity: 0, expanded: false))
        let overscroll: CGFloat = 25
        let travel = AccountAvatarPullSession.inverseResistance(overscroll)
        XCTAssertEqual(AccountAvatarPullSession.resistance(travel), overscroll, accuracy: 0.001)
        let caught = AccountAvatarPullSession(startOffset: -overscroll, maxOffset: 600)
        XCTAssertEqual(caught.pull(0), travel, accuracy: 0.001)
        let endCaught = AccountAvatarPullSession(startOffset: 625, maxOffset: 600)
        XCTAssertEqual(endCaught.offset(0, expanded: false, maxOffset: 600), 625, accuracy: 0.001)
    }

    func testAvatarPullReleaseProjectionRequiresMovementAndCannotRepeat() {
        var pull = AccountAvatarPullSession()
        XCTAssertNil(pull.release(0, velocity: 4000, expanded: false))
        XCTAssertEqual(pull.release(40, velocity: 1500, expanded: false), true)
        XCTAssertNil(pull.release(-100, velocity: -2000, expanded: true))
        var close = AccountAvatarPullSession()
        XCTAssertEqual(close.release(-30, velocity: -1000, expanded: true), false)
    }

    @MainActor
    func testAvatarStretchOwnershipAndReversalKeepCurrentProgress() {
        let motion = AccountAvatarMotion()
        _ = motion.begin()
        motion.trackStretch(40)
        XCTAssertTrue(motion.isTrackingPull)
        XCTAssertEqual(motion.stretch, 6, accuracy: 0.001)
        motion.drag(to: 0.4)
        motion.toggle(to: true)
        XCTAssertEqual(motion.target, 1)
        motion.toggle(to: false)
        XCTAssertEqual(motion.target, 0)
        XCTAssertEqual(motion.progress, 0.4, accuracy: 0.001)
        XCTAssertEqual(motion.stretch, 6, accuracy: 0.001)
        motion.endPull()
        XCTAssertFalse(motion.isTrackingPull)
        _ = motion.begin()
        XCTAssertTrue(motion.isTrackingPull)
        XCTAssertEqual(motion.stretch, 6, accuracy: 0.001)
        motion.settleForDisappearance()
    }

    func testAvatarBlurOpacityAndInvalidation() {
        XCTAssertEqual(AccountAvatarBlur.opacity(0), 0)
        XCTAssertEqual(AccountAvatarBlur.opacity(0.05), 0)
        XCTAssertEqual(AccountAvatarBlur.opacity(0.30), 0.5, accuracy: 0.001)
        XCTAssertEqual(AccountAvatarBlur.opacity(0.55), 1, accuracy: 0.001)
        var generation = AccountAvatarBlurGeneration()
        let old = generation.advance()
        let current = generation.advance()
        XCTAssertFalse(generation.isCurrent(old))
        XCTAssertTrue(generation.isCurrent(current))
        _ = generation.advance()
        XCTAssertFalse(generation.isCurrent(current))
    }

    func testAvatarBlurRejectsInvalidTargetAndRendersImage() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.red.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let source = try XCTUnwrap(image.cgImage)
        XCTAssertNil(AccountAvatarBlur.render(source, targetWidth: 0, displayScale: 2))
        let result = try XCTUnwrap(AccountAvatarBlur.render(source, targetWidth: 64, displayScale: 1))
        XCTAssertEqual(result.width, 64)
        XCTAssertEqual(result.height, 64)
    }

    @MainActor
    func testAvatarFingerMovementAndScrollHandoff() {
        let partial = AccountAvatarMotion.dragResult(start: 1, translation: -70)
        XCTAssertEqual(partial.progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(partial.remainingScroll, 0, accuracy: 0.001)
        let handoff = AccountAvatarMotion.dragResult(start: 1, translation: -175)
        XCTAssertEqual(handoff.progress, 0, accuracy: 0.001)
        XCTAssertEqual(handoff.remainingScroll, 35, accuracy: 0.001)
        let reversed = AccountAvatarMotion.dragResult(start: 1, translation: -35)
        XCTAssertEqual(reversed.progress, 0.75, accuracy: 0.001)
    }

    @MainActor
    func testAvatarMotionNewGestureStartsFromCurrentValue() {
        let motion = AccountAvatarMotion()
        motion.drag(to: 0.4)
        motion.expandFromTap()
        XCTAssertEqual(motion.begin(), 0.4, accuracy: 0.001)
        motion.drag(to: 0.3)
        XCTAssertEqual(motion.progress, 0.3, accuracy: 0.001)
        motion.stop()
    }

    func testAvatarSnapThresholdsAndVelocityProjection() {
        XCTAssertFalse(AccountAvatarSnap.target(startedExpanded: false, startProgress: 0, progress: 0.34, velocity: nil))
        XCTAssertTrue(AccountAvatarSnap.target(startedExpanded: false, startProgress: 0, progress: 0.35, velocity: nil))
        XCTAssertTrue(AccountAvatarSnap.target(startedExpanded: true, startProgress: 1, progress: 0.66, velocity: nil))
        XCTAssertFalse(AccountAvatarSnap.target(startedExpanded: true, startProgress: 1, progress: 0.65, velocity: nil))
        XCTAssertTrue(AccountAvatarSnap.target(startedExpanded: false, startProgress: 0, progress: 0.25, velocity: -1000))
        XCTAssertFalse(AccountAvatarSnap.target(startedExpanded: false, startProgress: 0, progress: 0.4, velocity: 1000))
        XCTAssertFalse(AccountAvatarSnap.target(startedExpanded: true, startProgress: 1, progress: 0.75, velocity: 1000))
        XCTAssertTrue(AccountAvatarSnap.target(startedExpanded: true, startProgress: 1, progress: 0.6, velocity: -1000))
    }

    func testAvatarSnapDoesNotChangeOrTriggerFeedbackWithoutEffectiveDrag() {
        let unchangedClosed = AccountAvatarSnap.target(startedExpanded: false, startProgress: 0, progress: 0.02, velocity: -5000)
        let unchangedOpen = AccountAvatarSnap.target(startedExpanded: true, startProgress: 1, progress: 0.98, velocity: 5000)
        XCTAssertFalse(unchangedClosed)
        XCTAssertTrue(unchangedOpen)
        XCTAssertNil(AccountAvatarSnap.feedback(startedExpanded: false, targetExpanded: unchangedClosed))
        XCTAssertNil(AccountAvatarSnap.feedback(startedExpanded: true, targetExpanded: unchangedOpen))
        XCTAssertEqual(AccountAvatarSnap.feedback(startedExpanded: false, targetExpanded: true), .expand)
        XCTAssertEqual(AccountAvatarSnap.feedback(startedExpanded: true, targetExpanded: false), .collapse)
        let reversed = AccountAvatarSnap.target(startedExpanded: false, startProgress: 0, progress: 0.1, velocity: nil)
        XCTAssertNil(AccountAvatarSnap.feedback(startedExpanded: false, targetExpanded: reversed))
    }

    func testAvatarTrackingRequiresTopUnlessAlreadyExpanded() {
        XCTAssertTrue(AccountAvatarSnap.allowsTracking(startedExpanded: false, offset: 0))
        XCTAssertFalse(AccountAvatarSnap.allowsTracking(startedExpanded: false, offset: 10))
        XCTAssertTrue(AccountAvatarSnap.allowsTracking(startedExpanded: true, offset: 10))
    }

    @MainActor
    func testDefaultSaveAvatarRemovalAndRestart() throws {
        let folder = try temporaryFolder()
        let session = ProfileTestSessionStore()
        let account = VerifiedAccountContext()
        let store = LocalProfileStore(session: session, account: account, directory: folder)
        session.save(cookie: "session=alice")
        XCTAssertThrowsError(try store.load())
        try account.confirm(username: "Alice", cookie: "session=alice")
        XCTAssertEqual(try store.load(), .empty)
        XCTAssertEqual(try store.load().resolvedDisplayName, "航的助手")

        let avatar = try sampleAvatar()
        let saved = try store.save(LocalProfile(displayName: "  小航  ", avatarData: avatar))
        XCTAssertEqual(saved.displayName, "小航")
        XCTAssertEqual(saved.avatarData, avatar)
        let restarted = LocalProfileStore(session: session, account: account, directory: folder)
        XCTAssertEqual(try restarted.load(), saved)
        try restarted.save(LocalProfile(displayName: "新名字", avatarData: nil))
        XCTAssertEqual(try restarted.load().displayName, "新名字")
        XCTAssertNil(try restarted.load().avatarData)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
    }

    @MainActor
    func testVerifiedOwnerIsolationAndCookieRotation() throws {
        let folder = try temporaryFolder()
        let session = ProfileTestSessionStore()
        let account = VerifiedAccountContext()
        let store = LocalProfileStore(session: session, account: account, directory: folder)
        session.save(cookie: "session=alice")
        try account.confirm(username: "alice", cookie: "session=alice")
        try store.save(LocalProfile(displayName: "Alice", avatarData: try sampleAvatar()))

        session.save(cookie: "session=rotated")
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.save(.empty))
        try account.confirm(username: "alice", cookie: "session=rotated")
        XCTAssertEqual(try store.load().displayName, "Alice")

        account.clear()
        session.clear()
        XCTAssertThrowsError(try store.load())
        session.save(cookie: "session=bob")
        XCTAssertThrowsError(try store.load())
        try account.confirm(username: "bob", cookie: "session=bob")
        XCTAssertEqual(try store.load(), .empty)
        try store.save(LocalProfile(displayName: "Bob", avatarData: nil))
        session.save(cookie: "session=alice-new")
        XCTAssertThrowsError(try store.load())
        try account.confirm(username: "ALICE", cookie: "session=alice-new")
        XCTAssertEqual(try store.load().displayName, "Alice")
        session.save(cookie: "session=bob-new")
        try account.confirm(username: "bob", cookie: "session=bob-new")
        XCTAssertEqual(try store.load().displayName, "Bob")
    }

    @MainActor
    func testInvalidNameCorruptFileAndFailedWrite() throws {
        let folder = try temporaryFolder()
        let session = ProfileTestSessionStore()
        let account = VerifiedAccountContext()
        session.save(cookie: "session=alice")
        try account.confirm(username: "alice", cookie: "session=alice")
        let store = LocalProfileStore(session: session, account: account, directory: folder)
        XCTAssertThrowsError(try store.save(LocalProfile(displayName: "   ", avatarData: nil)))
        XCTAssertThrowsError(try store.save(LocalProfile(displayName: String(repeating: "字", count: 65), avatarData: nil)))
        XCTAssertThrowsError(try store.save(LocalProfile(displayName: String(repeating: "😀", count: 33), avatarData: nil)))
        XCTAssertThrowsError(try store.save(LocalProfile(displayName: nil, avatarData: Data([1, 2, 3]))))
        try store.save(LocalProfile(displayName: "Alice", avatarData: nil))
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try Data("corrupt".utf8).write(to: file)
        XCTAssertThrowsError(try store.load())

        let invalidDirectory = folder.appendingPathComponent("not-a-directory")
        try Data([1]).write(to: invalidDirectory)
        let unwritable = LocalProfileStore(session: session, account: account, directory: invalidDirectory)
        XCTAssertThrowsError(try unwritable.save(LocalProfile(displayName: "Alice", avatarData: nil)))
    }

    @MainActor
    func testAppStateLoadsOnlyAfterVerificationAndClearsOnLogoutAndSwitch() async throws {
        let folder = try temporaryFolder()
        let preferences = testPreferences()
        defer { preferences.removePersistentDomain(forName: preferencesSuite(preferences)) }
        let session = ProfileTestSessionStore()
        let auth = ProfileTestAuthentication()
        session.save(cookie: "session=alice")
        let state = AppState(api: MockAPIClient(), sessionStore: session, authentication: auth,
                             preferences: preferences, profileDirectory: folder)
        XCTAssertEqual(state.currentProfile, .empty)
        XCTAssertNil(state.homeAvatar)
        XCTAssertThrowsError(try state.saveLocalProfile(LocalProfile(displayName: "非法", avatarData: nil), revision: 0))
        await state.restoreSession()
        XCTAssertEqual(state.entry, .main)
        let aliceRevision = state.authenticationRevision
        let avatar = try sampleAvatar()
        try state.saveLocalProfile(LocalProfile(displayName: "Alice", avatarData: avatar), revision: aliceRevision)
        XCTAssertEqual(state.currentProfile.displayName, "Alice")
        XCTAssertNotNil(state.homeAvatar)

        await state.logout()
        XCTAssertEqual(state.currentProfile, .empty)
        XCTAssertNil(state.homeAvatar)
        XCTAssertThrowsError(try state.saveLocalProfile(.empty, revision: aliceRevision))
        await state.login(username: "bob", password: "fixture")
        XCTAssertEqual(state.currentProfile, .empty)
        XCTAssertNil(state.homeAvatar)
        XCTAssertThrowsError(try state.saveLocalProfile(.empty, revision: aliceRevision))
        await state.logout()
        await state.login(username: "alice", password: "fixture")
        XCTAssertEqual(state.currentProfile.displayName, "Alice")
        XCTAssertNotNil(state.homeAvatar)
    }

    @MainActor
    func testFailedSaveDoesNotPublishDraftAndOldRevisionIsRejected() async throws {
        let folder = try temporaryFolder()
        let preferences = testPreferences()
        defer { preferences.removePersistentDomain(forName: preferencesSuite(preferences)) }
        let session = ProfileTestSessionStore()
        let auth = ProfileTestAuthentication()
        let state = AppState(api: MockAPIClient(), sessionStore: session, authentication: auth,
                             preferences: preferences, profileDirectory: folder)
        await state.login(username: "alice", password: "fixture")
        let oldRevision = state.authenticationRevision
        XCTAssertThrowsError(try state.saveLocalProfile(LocalProfile(displayName: "   ", avatarData: nil), revision: oldRevision))
        XCTAssertEqual(state.currentProfile, .empty)

        await state.logout()
        await state.login(username: "bob", password: "fixture")
        XCTAssertThrowsError(try state.saveLocalProfile(LocalProfile(displayName: "旧请求", avatarData: nil), revision: oldRevision))
        XCTAssertEqual(state.currentProfile, .empty)
        let bobRevision = state.authenticationRevision
        try state.saveLocalProfile(LocalProfile(displayName: "Bob", avatarData: nil), revision: bobRevision)
        XCTAssertEqual(state.currentProfile.displayName, "Bob")
    }

    @MainActor
    func testAppStateCookieRotationReloadsOnlyVerifiedOwnerProfile() async throws {
        let folder = try temporaryFolder()
        let preferences = testPreferences()
        defer { preferences.removePersistentDomain(forName: preferencesSuite(preferences)) }
        let session = ProfileTestSessionStore()
        let state = AppState(api: MockAPIClient(), sessionStore: session,
                             authentication: ProfileTestAuthentication(),
                             preferences: preferences, profileDirectory: folder)
        await state.login(username: "alice", password: "fixture")
        try state.saveLocalProfile(LocalProfile(displayName: "Alice", avatarData: try sampleAvatar()),
                                   revision: state.authenticationRevision)
        let previousRevision = state.authenticationRevision
        session.save(cookie: "session=rotated")
        XCTAssertFalse(state.canAccessPrivateData)
        XCTAssertThrowsError(try state.saveLocalProfile(.empty, revision: previousRevision))
        await state.reverifyRotatedSession()
        XCTAssertTrue(state.canAccessPrivateData)
        XCTAssertEqual(state.currentProfile.displayName, "Alice")
        XCTAssertNotNil(state.homeAvatar)
        XCTAssertNotEqual(state.authenticationRevision, previousRevision)
    }

    @MainActor
    func testAppStateWriteFailureKeepsPublishedProfile() async throws {
        let root = try temporaryFolder()
        let invalidDirectory = root.appendingPathComponent("file-instead-of-directory")
        try Data([1]).write(to: invalidDirectory)
        let preferences = testPreferences()
        defer { preferences.removePersistentDomain(forName: preferencesSuite(preferences)) }
        let state = AppState(api: MockAPIClient(), sessionStore: ProfileTestSessionStore(),
                             authentication: ProfileTestAuthentication(),
                             preferences: preferences, profileDirectory: invalidDirectory)
        await state.login(username: "alice", password: "fixture")
        XCTAssertEqual(state.currentProfile, .empty)
        XCTAssertThrowsError(try state.saveLocalProfile(
            LocalProfile(displayName: "未保存", avatarData: nil), revision: state.authenticationRevision))
        XCTAssertEqual(state.currentProfile, .empty)
        XCTAssertNil(state.homeAvatar)
    }

    @MainActor
    func testCorruptProfileFallsBackWithoutBlockingVerifiedAccount() async throws {
        let folder = try temporaryFolder()
        let preferences = testPreferences()
        defer { preferences.removePersistentDomain(forName: preferencesSuite(preferences)) }
        let session = ProfileTestSessionStore()
        let state = AppState(api: MockAPIClient(), sessionStore: session,
                             authentication: ProfileTestAuthentication(),
                             preferences: preferences, profileDirectory: folder)
        await state.login(username: "alice", password: "fixture")
        try state.saveLocalProfile(LocalProfile(displayName: "Alice", avatarData: nil),
                                   revision: state.authenticationRevision)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder,
                                    includingPropertiesForKeys: nil).first)
        try Data("corrupt".utf8).write(to: file)
        await state.logout()
        await state.login(username: "alice", password: "fixture")
        XCTAssertEqual(state.entry, .main)
        XCTAssertEqual(state.currentProfile, .empty)
        XCTAssertNotNil(state.profileError)
    }

    func testDraftCancelAndDefaultNameAreNotImplicitlySaved() {
        let original = LocalProfile.empty
        XCTAssertFalse(ProfileDraftState.isDirty(original: original, name: "航的助手", avatar: nil))
        XCTAssertNil(ProfileDraftState.candidate(original: original, name: "航的助手", avatar: nil).displayName)
        XCTAssertTrue(ProfileDraftState.isDirty(original: original, name: "小航", avatar: nil))
        XCTAssertEqual(original, .empty) // Cancelling discards the candidate without mutating the source.

        let saved = LocalProfile(displayName: "原名称", avatarData: Data([1]))
        let newAvatar = Data([2])
        let draft = ProfileDraftState.candidate(original: saved, name: "新名称", avatar: newAvatar)
        XCTAssertTrue(ProfileDraftState.isDirty(original: saved, name: "新名称", avatar: newAvatar))
        XCTAssertEqual(draft.avatarData, newAvatar)
        XCTAssertEqual(saved.avatarData, Data([1]))
        XCTAssertEqual(saved.displayName, "原名称")
        XCTAssertNil(ProfileDraftState.candidate(original: saved, name: "原名称", avatar: nil).avatarData)
    }

    func testIndependentProfileUpdatesPreserveLatestOtherField() {
        let latest = LocalProfile(displayName: "最新名称", avatarData: Data([2]))
        let renamed = ProfileDraftState.updatingName("新名称", in: latest)
        XCTAssertEqual(renamed.displayName, "新名称")
        XCTAssertEqual(renamed.avatarData, Data([2]))
        let avatarUpdated = ProfileDraftState.updatingAvatar(Data([3]), in: latest)
        XCTAssertEqual(avatarUpdated.displayName, "最新名称")
        XCTAssertEqual(avatarUpdated.avatarData, Data([3]))
        XCTAssertNil(ProfileDraftState.updatingAvatar(nil, in: latest).avatarData)
    }

    @MainActor
    func testOriginalAvatarAndCropPersistAcrossRecropAndNameChange() async throws {
        let folder = try temporaryFolder()
        let session = ProfileTestSessionStore()
        let account = VerifiedAccountContext()
        session.save(cookie: "session=alice")
        try account.confirm(username: "alice", cookie: "session=alice")
        let store = LocalProfileStore(session: session, account: account, directory: folder)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600), format: format).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 400, y: 0, width: 400, height: 600))
        }
        let original = try await AvatarImageProcessor.prepare(XCTUnwrap(image.jpegData(compressionQuality: 0.9)))
        let left = CGRect(x: 0, y: 0, width: 0.75, height: 1)
        let right = CGRect(x: 0.25, y: 0, width: 0.75, height: 1)
        let first = try await AvatarImageProcessor.crop(original, normalizedRect: left)
        let initial = ProfileDraftState.updatingAvatar(first, source: original, crop: AvatarCropRect(left),
                                                       in: LocalProfile(displayName: "名称", avatarData: nil))
        try store.save(initial)
        let restarted = LocalProfileStore(session: session, account: account, directory: folder)
        XCTAssertEqual(try restarted.load(), initial)
        let source = try XCTUnwrap(restarted.load().avatarSourceData)
        let decoded = try XCTUnwrap(UIImage(data: source))
        XCTAssertEqual(decoded.size.width / decoded.size.height, 4.0 / 3.0, accuracy: 0.01)
        let second = try await AvatarImageProcessor.crop(source, normalizedRect: right)
        XCTAssertNotEqual(first, second)
        let discarded = ProfileDraftState.updatingAvatar(second, source: source, crop: AvatarCropRect(right), in: initial)
        XCTAssertNotEqual(discarded, initial)
        XCTAssertEqual(try restarted.load(), initial) // Cancelling does not save the draft.
        let unified = ProfileDraftState.unifiedCandidate(draft: discarded, name: "统一名称", original: initial)
        XCTAssertEqual(unified.avatarSourceData, source)
        XCTAssertEqual(unified.avatarCrop, AvatarCropRect(right))
        XCTAssertEqual(unified.displayName, "统一名称")
        XCTAssertEqual(try restarted.load(), initial) // Editing and cancelling remain in memory.
        let invalid = ProfileDraftState.unifiedCandidate(draft: unified, name: "   ", original: initial)
        XCTAssertThrowsError(try restarted.save(invalid))
        XCTAssertEqual(try restarted.load(), initial)
        XCTAssertEqual(unified.avatarSourceData, source) // Failed save leaves the draft intact.
        try restarted.save(unified)
        XCTAssertEqual(try restarted.load(), unified)
        let renamed = ProfileDraftState.updatingName("新名称", in: try restarted.load())
        try restarted.save(renamed)
        XCTAssertEqual(try restarted.load().avatarSourceData, original)
        XCTAssertEqual(try restarted.load().avatarCrop, AvatarCropRect(right))
        try restarted.save(ProfileDraftState.updatingAvatar(nil, in: try restarted.load()))
        XCTAssertNil(try restarted.load().avatarSourceData)
        XCTAssertNil(try restarted.load().avatarCrop)
    }

    @MainActor
    func testLegacyAvatarHasNoInventedOriginalOrCrop() throws {
        let avatar = try sampleAvatar()
        let json = try JSONSerialization.data(withJSONObject: ["displayName": "旧头像", "avatarData": avatar.base64EncodedString()])
        let legacy = try JSONDecoder().decode(LocalProfile.self, from: json)
        XCTAssertEqual(legacy.avatarData, avatar)
        XCTAssertNil(legacy.avatarSourceData)
        XCTAssertNil(legacy.avatarCrop)
        let renamed = ProfileDraftState.updatingName("新名称", in: legacy)
        XCTAssertEqual(renamed.avatarData, avatar)
        XCTAssertNil(renamed.avatarSourceData)
    }

    func testAccountLogoutConfirmationWarnsAboutUnsavedProfileChanges() {
        XCTAssertEqual(AccountSettingsAlert.logout(hasUnsavedChanges: true).title, "退出当前账号？")
        XCTAssertTrue(AccountSettingsAlert.logout(hasUnsavedChanges: true).message
            .contains("未保存的头像或显示名称修改将被放弃"))
        XCTAssertTrue(AccountSettingsAlert.logout(hasUnsavedChanges: false).message
            .contains("本机已保存的个人资料会保留"))
        XCTAssertEqual(AccountSettingsConfirmation.removeAvatar.title, "移除头像？")
        XCTAssertEqual(AccountSettingsConfirmation.discardChanges.title, "放弃未保存的修改？")
        XCTAssertEqual(AccountSettingsAlert.discardChanges.title, "放弃未保存的修改？")
        XCTAssertTrue(AccountSettingsAlert.discardChanges.message.isEmpty)
        XCTAssertEqual(AccountSettingsAlert.profileError("测试错误").message, "测试错误")
    }

    func testAvatarPreviewPanIsBoundedAndReclampsForRotation() {
        let image = CGSize(width: 512, height: 512)
        let portrait = CGSize(width: 300, height: 500)
        XCTAssertEqual(AvatarPreviewGeometry.boundedOffset(
            CGSize(width: 100, height: 100), image: image, viewport: portrait, scale: 1), .zero)
        XCTAssertEqual(AvatarPreviewGeometry.boundedOffset(
            CGSize(width: 500, height: -500), image: image, viewport: portrait, scale: 2),
            CGSize(width: 150, height: -50))
        let landscape = CGSize(width: 500, height: 300)
        XCTAssertEqual(AvatarPreviewGeometry.boundedOffset(
            CGSize(width: 150, height: -50), image: image, viewport: landscape, scale: 2),
            CGSize(width: 50, height: -50))
        XCTAssertEqual(AvatarPreviewGeometry.boundedOffset(
            CGSize(width: 50, height: 50), image: .zero, viewport: portrait, scale: 2), .zero)
        XCTAssertEqual(AvatarPreviewGeometry.boundedOffset(
            CGSize(width: 500, height: 500), image: CGSize(width: 1200, height: 600),
            viewport: portrait, scale: 2), CGSize(width: 150, height: 0))
    }

    @MainActor
    func testAvatarProcessingProducesSquareBoundedJPEG() async throws {
        let source = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        }
        let data = try XCTUnwrap(source.jpegData(compressionQuality: 0.9))
        let prepared = try await AvatarImageProcessor.prepare(data)
        let result = try await AvatarImageProcessor.crop(prepared,
            normalizedRect: CGRect(x: 0.125, y: 0, width: 0.75, height: 1))
        let decoded = try XCTUnwrap(UIImage(data: result))
        XCTAssertEqual(decoded.size.width, 512)
        XCTAssertEqual(decoded.size.height, 512)
        XCTAssertLessThanOrEqual(result.count, 1_000_000)
        do { _ = try await AvatarImageProcessor.prepare(Data(repeating: 1, count: 15_000_001)); XCTFail("Expected size limit") }
        catch AvatarImageError.oversizedSource {} catch { XCTFail("Unexpected error: \(error)") }
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func testPreferences() -> UserDefaults {
        let suite = "ProfileTests.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        preferences.set(suite, forKey: "profile_test_suite")
        return preferences
    }

    private func preferencesSuite(_ preferences: UserDefaults) -> String {
        preferences.dictionaryRepresentation()["profile_test_suite"] as? String ?? ""
    }

    @MainActor
    private func sampleAvatar() throws -> Data {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
        }
        let data = try XCTUnwrap(image.jpegData(compressionQuality: 0.8))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let type = try XCTUnwrap(CGImageSourceGetType(source))
        XCTAssertTrue(CFEqual(type, "public.jpeg" as CFString))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 512)
        XCTAssertEqual(decoded.height, 512)
        XCTAssertLessThanOrEqual(data.count, 1_000_000)
        return data
    }
}

private final class ProfileTestSessionStore: SessionStore {
    private(set) var cookie: String?
    func save(cookie: String) { self.cookie = cookie }
    @discardableResult func clear() -> Bool { cookie = nil; return true }
}

private final class ProfileTestAuthentication: AuthenticationClientProtocol {
    func login(username: String, password: String) async throws -> (cookie: String, identity: VerifiedIdentity) {
        ("session=\(username)", VerifiedIdentity(authenticated: true, username: username))
    }
    func verify(cookie: String) async throws -> VerifiedIdentity {
        VerifiedIdentity(authenticated: true, username: "alice")
    }
    func logout(cookie: String) async throws {}
}
