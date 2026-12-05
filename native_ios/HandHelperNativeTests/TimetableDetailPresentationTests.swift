import SwiftUI
import UIKit
import XCTest
import Combine
@testable import HandHelperNative

final class TimetableDetailPresentationTests: XCTestCase {
    func testPresentationUsesOverlayOnPadAndFullScreenOnPhone() {
        XCTAssertFalse(TimetableDetailPresentationPolicy.usesFullScreen(for: .pad))
        XCTAssertTrue(TimetableDetailPresentationPolicy.usesFullScreen(for: .phone))
    }

    func testFullScreenDatePreservesCrossYearAndInvalidInput() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-05T00:00:00Z"))
        XCTAssertEqual(TimetableFullScreenDetailDisplay.date("2026-12-02", now: now, timeZone: zone), "12月2日 · 星期三")
        XCTAssertEqual(TimetableFullScreenDetailDisplay.date("2025-12-02", now: now, timeZone: zone), "2025年12月2日 · 星期二")
        XCTAssertEqual(TimetableFullScreenDetailDisplay.date("未知日期", now: now, timeZone: zone), "未知日期")
    }

    func testFullScreenTeacherFormattingKeepsStructureAndRawFallback() {
        var item = course(teacher: "教师甲、教师乙")
        item.teacherDetails = [CourseTeacher(name: "教师甲", title: "讲师", raw: "教师甲(讲师)"),
                               CourseTeacher(name: nil, title: nil, raw: "教师乙（职称未知）")]
        XCTAssertEqual(TimetableFullScreenDetailDisplay.teachers(item), [
            .init(name: "教师甲", title: "讲师"), .init(name: "教师乙（职称未知）", title: nil)
        ])
        item.teacherDetails = nil
        XCTAssertEqual(TimetableFullScreenDetailDisplay.teachers(item), [.init(name: "教师甲、教师乙", title: nil)])
    }
    func testZoomIdentityIncludesWeekPlacementAndSnapshot() {
        let base = TimetableDetailContext(authenticationRevision: 3, termID: 8, week: 2,
            snapshotRevision: 5, courseID: 11, placementIndex: 0)
        let nextWeek = TimetableDetailContext(authenticationRevision: 3, termID: 8, week: 3,
            snapshotRevision: 5, courseID: 11, placementIndex: 0)
        let anotherPlacement = TimetableDetailContext(authenticationRevision: 3, termID: 8, week: 2,
            snapshotRevision: 5, courseID: 11, placementIndex: 1)
        let refreshed = TimetableDetailContext(authenticationRevision: 3, termID: 8, week: 2,
            snapshotRevision: 6, courseID: 11, placementIndex: 0)
        let otherAccount = TimetableDetailContext(authenticationRevision: 4, termID: 8, week: 2,
            snapshotRevision: 5, courseID: 11, placementIndex: 0)
        XCTAssertEqual(Set([base, nextWeek, anotherPlacement, refreshed, otherAccount]).count, 5)
    }

    @MainActor
    func testFullScreenRouteDoesNotActivateOverlayAndActionWaitsForDismissal() throws {
        let detail = TimetableCourseDetailCoordinator()
        let identity = TimetableManualCourseIdentity(owner: "user:alice", ruleID: -7)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue,
                                  editableManualCourse: identity, usesFullScreen: true))
        let id = try XCTUnwrap(detail.route?.id)
        XCTAssertTrue(detail.isPresenting)
        XCTAssertFalse(detail.isOverlayPresenting)
        XCTAssertFalse(detail.open(course: course(), context: context, color: .blue, usesFullScreen: true))
        detail.markOpen(id: id)
        XCTAssertTrue(detail.beginAction(.edit, id: id))
        XCTAssertNil(detail.readyAction)
        detail.finish(id: id)
        XCTAssertEqual(detail.takeReadyAction()?.action, .edit)
    }

    @MainActor
    func testInvalidatedFullScreenRouteCannotDispatchPendingAction() throws {
        let detail = TimetableCourseDetailCoordinator()
        let identity = TimetableManualCourseIdentity(owner: "user:alice", ruleID: -7)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue,
                                  editableManualCourse: identity, usesFullScreen: true))
        let id = try XCTUnwrap(detail.route?.id)
        XCTAssertTrue(detail.beginAction(.delete, id: id))
        detail.invalidate(termID: context.termID, snapshotRevision: context.snapshotRevision + 1,
                          authenticationRevision: context.authenticationRevision)
        detail.finish(id: id)
        XCTAssertNil(detail.route)
        XCTAssertNil(detail.takeReadyAction())
    }
    func testOpeningStartsOnlyOnceForCurrentActiveRoute() {
        XCTAssertTrue(TimetableDetailMotion.mayStartOpening(routeMatches: true, phase: .opening,
                                                            alreadyStarted: false, closing: false))
        XCTAssertFalse(TimetableDetailMotion.mayStartOpening(routeMatches: false, phase: .opening,
                                                             alreadyStarted: false, closing: false))
        XCTAssertFalse(TimetableDetailMotion.mayStartOpening(routeMatches: true, phase: .opening,
                                                             alreadyStarted: true, closing: false))
        XCTAssertFalse(TimetableDetailMotion.mayStartOpening(routeMatches: true, phase: .closing,
                                                             alreadyStarted: false, closing: true))
        XCTAssertFalse(TimetableDetailMotion.mayStartOpening(routeMatches: true, phase: .open,
                                                             alreadyStarted: false, closing: false))
    }

    #if MOTION_PROBE
    @MainActor
    func testMotionProbeReportsOnlyOptedInSamplesAndMarksInterruptions() {
        let probe = MotionProbe.shared
        probe.setEnabled(false)
        probe.clear()
        probe.event("course tapped")
        XCTAssertTrue(probe.report(engine: "test").contains("samples=0"))
        probe.setEnabled(true)
        probe.event("course tapped")
        probe.event("geometry begin")
        probe.event("geometry end")
        probe.event("route begin")
        probe.event("route end")
        probe.event("detail measured")
        probe.event("morph enabled")
        probe.event("hide begin")
        probe.event("hide end")
        probe.event("opening scheduled")
        probe.event("opening start")
        probe.event("opening complete")
        probe.event("course tapped")
        probe.event("cancel")
        let report = probe.report(engine: "test")
        XCTAssertTrue(report.contains("Motion Probe v3"))
        XCTAssertTrue(report.contains("callback_delay_max_ms="))
        XCTAssertTrue(report.contains("samples=2"))
        XCTAssertTrue(report.contains("id=1 interrupted=false"))
        XCTAssertTrue(report.contains("id=2 interrupted=true"))
        XCTAssertTrue(report.contains("p95_ms=n/a"))
        XCTAssertTrue(report.contains("path=morph"))
        XCTAssertTrue(report.contains("geometry_begin_ms="))
        XCTAssertTrue(report.contains("detail_measured_ms="))
        XCTAssertTrue(report.contains("measure_appear_ms=n/a"))
        probe.setEnabled(false)
        probe.clear()
    }
    #endif
    @MainActor
    func testSourceVisibilityTracksSelectedContextUntilCloseCompletion() {
        let detail = TimetableCourseDetailCoordinator()
        let source = TimetableDetailSource(frame: CGRect(x: 10, y: 20, width: 80, height: 60),
            visibleFrame: CGRect(x: 0, y: 0, width: 390, height: 844),
            viewportSize: CGSize(width: 390, height: 844))
        let other = TimetableDetailContext(authenticationRevision: 3, termID: 8,
            week: 2, snapshotRevision: 5, courseID: 12, placementIndex: 1)
        let selectedVisibility = TimetableSourceVisibility(detail: detail, context: context)
        let otherVisibility = TimetableSourceVisibility(detail: detail, context: other)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue, source: source))
        let routeID = detail.route!.id
        XCTAssertFalse(selectedVisibility.isHidden)
        detail.hideSource(id: routeID)
        XCTAssertTrue(selectedVisibility.isHidden)
        XCTAssertFalse(otherVisibility.isHidden)
        XCTAssertTrue(detail.beginClose(id: routeID))
        XCTAssertTrue(selectedVisibility.isHidden)
        detail.finish(id: routeID)
        XCTAssertFalse(selectedVisibility.isHidden)
    }

    func testFlutterMotionCurveAndHandoffPhases() {
        XCTAssertEqual(TimetableDetailMotion.geometryProgress(0), 0)
        XCTAssertEqual(TimetableDetailMotion.geometryProgress(1), 1)
        XCTAssertEqual(TimetableDetailMotion.geometryProgress(0.5), 0.7756, accuracy: 0.001)
        XCTAssertEqual(TimetableDetailMotion.phase(0.18, from: 0.18, to: 0.34), 0, accuracy: 0.0001)
        XCTAssertEqual(TimetableDetailMotion.phase(0.26, from: 0.18, to: 0.34), 0.5, accuracy: 0.0001)
        XCTAssertEqual(TimetableDetailMotion.phase(0.45, from: 0.30, to: 0.45), 1, accuracy: 0.0001)
        let samples = (0...20).map { TimetableDetailMotion.geometryProgress(CGFloat($0) / 20) }
        XCTAssertTrue(zip(samples, samples.dropFirst()).allSatisfy { $0.0 <= $0.1 })
    }

    func testReverseRequiresSameValidSourceAndViewport() {
        let viewport = CGSize(width: 390, height: 844)
        let visible = CGRect(origin: .zero, size: viewport)
        let original = TimetableDetailSource(frame: CGRect(x: 10, y: 20, width: 80, height: 60),
                                            visibleFrame: visible, viewportSize: viewport)
        let shifted = TimetableDetailSource(frame: CGRect(x: 12, y: 20, width: 80, height: 60),
                                           visibleFrame: visible, viewportSize: viewport)
        XCTAssertTrue(TimetableDetailMotion.canReturn(to: original, current: original, viewport: viewport))
        XCTAssertFalse(TimetableDetailMotion.canReturn(to: original, current: shifted, viewport: viewport))
        XCTAssertFalse(TimetableDetailMotion.canReturn(to: original, current: nil, viewport: viewport))
        XCTAssertFalse(TimetableDetailMotion.canReturn(to: original, current: original,
                                                       viewport: CGSize(width: 844, height: 390)))
    }

    func testMorphSourceRejectsInvalidOrInvisibleGeometry() {
        let frame = CGRect(x: 10, y: 20, width: 80, height: 60)
        let viewport = CGSize(width: 390, height: 844)
        XCTAssertTrue(TimetableDetailSource(frame: frame, visibleFrame: CGRect(x: 0, y: 30, width: 390, height: 500), viewportSize: viewport).isValid)
        XCTAssertFalse(TimetableDetailSource(frame: frame, visibleFrame: CGRect(x: 0, y: 200, width: 390, height: 500), viewportSize: viewport).isValid)
        XCTAssertFalse(TimetableDetailSource(frame: .zero, visibleFrame: frame, viewportSize: viewport).isValid)
    }

    @MainActor
    func testHiddenSourceIsClearedOnInvalidationAndClose() {
        let detail = TimetableCourseDetailCoordinator()
        let source = TimetableDetailSource(frame: CGRect(x: 10, y: 20, width: 80, height: 60),
            visibleFrame: CGRect(x: 0, y: 0, width: 390, height: 844), viewportSize: CGSize(width: 390, height: 844))
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue, source: source))
        let firstID = detail.route!.id
        detail.hideSource(id: firstID)
        XCTAssertEqual(detail.hiddenSource, context)
        detail.invalidate(termID: nil, snapshotRevision: context.snapshotRevision, authenticationRevision: context.authenticationRevision)
        XCTAssertNil(detail.hiddenSource)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue, source: source))
        let secondID = detail.route!.id
        detail.hideSource(id: secondID)
        detail.finish(id: firstID)
        XCTAssertEqual(detail.hiddenSource, context)
        XCTAssertTrue(detail.beginClose(id: secondID))
        detail.finish(id: secondID)
        XCTAssertNil(detail.hiddenSource)
    }
    @MainActor
    func testClearDoesNotPublishWhenDetailIsAlreadyIdle() {
        let detail = TimetableCourseDetailCoordinator()
        var notifications = 0
        let observation = detail.objectWillChange.sink { _ in notifications += 1 }

        detail.clear()

        XCTAssertEqual(notifications, 0)
        withExtendedLifetime(observation) {}
    }

    private let context = TimetableDetailContext(authenticationRevision: 3, termID: 8,
                                                 week: 2, snapshotRevision: 5,
                                                 courseID: 11, placementIndex: 0)

    private func course(name: String = "完整课程名称", room: String? = "A101",
                        teacher: String? = "教师", weeks: String? = "2周") -> CourseSession {
        CourseSession(id: 11, name: name, date: "2026-09-08",
                      startDateTime: "2026-09-08T08:00:00", endDateTime: "2026-09-08T09:35:00",
                      room: room, teacher: teacher, weekExpression: weeks, source: "IMPORTED",
                      manualCourseID: nil, termID: 8, weekday: 2, startPeriod: 1, endPeriod: 2)
    }

    func testDetailFrameUsesContentHeightAndSafeArea() {
        let bounds = CGRect(x: 0, y: 0, width: 375, height: 812)
        let safe = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let short = TimetableDetailLayout.frame(in: bounds, safeArea: safe, preferredHeight: 240)
        let long = TimetableDetailLayout.frame(in: bounds, safeArea: safe, preferredHeight: 410)
        let capped = TimetableDetailLayout.frame(in: bounds, safeArea: safe, preferredHeight: 900)
        XCTAssertEqual(short.width, 343)
        XCTAssertEqual(short.height, 240)
        XCTAssertEqual(long.height, 410)
        XCTAssertEqual(capped.height, 520)
        XCTAssertEqual(short.midX, bounds.midX)
        XCTAssertGreaterThanOrEqual(capped.minY, 75)
        XCTAssertLessThanOrEqual(capped.maxY, 762)
    }

    func testSmallWindowCapsHeightWithinSafeArea() {
        let frame = TimetableDetailLayout.frame(
            in: CGRect(x: 0, y: 0, width: 320, height: 420),
            safeArea: UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0),
            preferredHeight: 900)
        XCTAssertEqual(frame.width, 288)
        XCTAssertEqual(frame.height, 304)
        XCTAssertEqual(frame.minY, 66)
        XCTAssertEqual(frame.maxY, 370)
    }

    func testDetailScrollsOnlyWhenContentExceedsAvailableViewport() {
        let bounds = CGRect(x: 0, y: 0, width: 375, height: 812)
        let safeArea = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let ordinary = TimetableDetailLayout.frame(in: bounds, safeArea: safeArea,
                                                    preferredHeight: 260)
        XCTAssertFalse(TimetableDetailLayout.needsScrolling(contentHeight: 260,
                                                             viewportHeight: ordinary.height))
        XCTAssertFalse(TimetableDetailLayout.needsScrolling(contentHeight: 260.5,
                                                             viewportHeight: ordinary.height))

        let long = TimetableDetailLayout.frame(in: bounds, safeArea: safeArea,
                                                preferredHeight: 700)
        XCTAssertTrue(TimetableDetailLayout.needsScrolling(contentHeight: 700,
                                                            viewportHeight: long.height))
        let small = TimetableDetailLayout.frame(
            in: CGRect(x: 0, y: 0, width: 320, height: 420),
            safeArea: UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0),
            preferredHeight: 400)
        XCTAssertTrue(TimetableDetailLayout.needsScrolling(contentHeight: 400,
                                                            viewportHeight: small.height))
    }

    func testNativeMotionUsesOneVisibleStateAndReducedMotionFallback() {
        XCTAssertEqual(TimetableDetailMotion.scale(visible: false, reduceMotion: false), 0.92)
        XCTAssertEqual(TimetableDetailMotion.verticalOffset(visible: false, reduceMotion: false), 10)
        XCTAssertEqual(TimetableDetailMotion.scale(visible: true, reduceMotion: false), 1)
        XCTAssertEqual(TimetableDetailMotion.verticalOffset(visible: true, reduceMotion: false), 0)
        XCTAssertEqual(TimetableDetailMotion.scale(visible: false, reduceMotion: true), 1)
        XCTAssertEqual(TimetableDetailMotion.verticalOffset(visible: false, reduceMotion: true), 0)
        XCTAssertLessThan(TimetableDetailMotion.reducedDuration, TimetableDetailMotion.openingDuration)
        XCTAssertEqual(TimetableDetailMotion.scrimOpacity(dark: false), 0.32)
        XCTAssertEqual(TimetableDetailMotion.scrimOpacity(dark: true), 0.42)
        XCTAssertEqual(TimetableDetailMotion.openingDuration, 0.32)
        XCTAssertEqual(TimetableDetailMotion.closingDuration, 0.22)
    }

    func testGlassMaterialAndAccessibleOpaqueSurfacePolicy() {
        XCTAssertEqual(TimetableDetailSurfaceKind.current(reduceTransparency: false,
                                                          increasedContrast: false,
                                                          supportsGlass: true), .glass)
        XCTAssertEqual(TimetableDetailSurfaceKind.current(reduceTransparency: false,
                                                          increasedContrast: false,
                                                          supportsGlass: false), .material)
        for supportsGlass in [false, true] {
            XCTAssertEqual(TimetableDetailSurfaceKind.current(reduceTransparency: true,
                                                              increasedContrast: false,
                                                              supportsGlass: supportsGlass), .opaque)
            XCTAssertEqual(TimetableDetailSurfaceKind.current(reduceTransparency: false,
                                                              increasedContrast: true,
                                                              supportsGlass: supportsGlass), .opaque)
        }
    }

    @MainActor
    func testOpeningCompletionOnlyAdvancesCurrentOpeningRoute() throws {
        let detail = TimetableCourseDetailCoordinator()
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue))
        let id = try XCTUnwrap(detail.route?.id)
        detail.markOpen(id: UUID())
        XCTAssertEqual(detail.phase, .opening)
        detail.markOpen(id: id)
        XCTAssertEqual(detail.phase, .open)
        XCTAssertTrue(detail.beginClose(id: id))
        detail.markOpen(id: id)
        XCTAssertEqual(detail.phase, .closing)
    }

    @MainActor
    func testOrdinaryCourseOpensCorrectDetailAndRejectsRepeat() throws {
        let detail = TimetableCourseDetailCoordinator()
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue))
        let route = try XCTUnwrap(detail.route)
        XCTAssertEqual(route.course.name, "完整课程名称")
        XCTAssertEqual(route.context, context)
        XCTAssertEqual(detail.phase, .opening)
        XCTAssertTrue(detail.isPresenting)
        XCTAssertFalse(detail.open(course: course(name: "其他课程"), context: context, color: .red))
        XCTAssertEqual(detail.route?.id, route.id)
    }

    @MainActor
    func testOnlyEditableManualDetailCanDispatchAnActionAfterClosing() throws {
        let detail = TimetableCourseDetailCoordinator()
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue))
        let readOnlyID = try XCTUnwrap(detail.route?.id)
        XCTAssertFalse(detail.beginAction(.edit, id: readOnlyID))
        XCTAssertNil(detail.readyAction)
        XCTAssertTrue(detail.beginClose(id: readOnlyID))
        detail.finish(id: readOnlyID)

        let identity = TimetableManualCourseIdentity(owner: "user:alice", ruleID: -7)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue,
                                  editableManualCourse: identity))
        let id = try XCTUnwrap(detail.route?.id)
        XCTAssertTrue(detail.beginAction(.delete, id: id))
        XCTAssertFalse(detail.beginAction(.delete, id: id))
        XCTAssertNil(detail.readyAction, "删除确认须等待浮层关闭")
        detail.finish(id: UUID())
        XCTAssertNil(detail.readyAction)
        detail.finish(id: id)
        let request = try XCTUnwrap(detail.takeReadyAction())
        XCTAssertEqual(request.action, .delete)
        XCTAssertEqual(request.identity, identity)
        XCTAssertEqual(request.context, context)
        XCTAssertNil(detail.takeReadyAction())
    }

    @MainActor
    func testDeleteConfirmationKeepsDetailVisibleAndCancelReturnsToIt() throws {
        let detail = TimetableCourseDetailCoordinator()
        let identity = TimetableManualCourseIdentity(owner: "user:alice", ruleID: -7)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue,
                                  editableManualCourse: identity))
        let id = try XCTUnwrap(detail.route?.id)
        XCTAssertTrue(detail.requestDelete(id: id))
        XCTAssertFalse(detail.requestDelete(id: id))
        XCTAssertEqual(detail.route?.id, id)
        XCTAssertEqual(detail.phase, .opening)
        XCTAssertNotNil(detail.pendingDelete)
        XCTAssertNil(detail.readyAction)

        detail.cancelDelete()
        XCTAssertNil(detail.pendingDelete)
        XCTAssertEqual(detail.route?.id, id)
        XCTAssertNil(detail.takeReadyAction())
        XCTAssertTrue(detail.requestDelete(id: id), "取消后可再次确认同一课程")
    }

    @MainActor
    func testConfirmDeleteDispatchesOnceAndInvalidationClearsPrompt() throws {
        let detail = TimetableCourseDetailCoordinator()
        let identity = TimetableManualCourseIdentity(owner: "user:alice", ruleID: -7)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue,
                                  editableManualCourse: identity))
        let id = try XCTUnwrap(detail.route?.id)
        XCTAssertTrue(detail.requestDelete(id: id))
        XCTAssertTrue(detail.confirmDelete())
        XCTAssertFalse(detail.confirmDelete())
        XCTAssertEqual(detail.route?.id, id)
        let request = try XCTUnwrap(detail.takeReadyAction())
        XCTAssertEqual(request.identity, identity)
        XCTAssertEqual(request.action, .delete)
        XCTAssertNil(detail.takeReadyAction())

        XCTAssertTrue(detail.requestDelete(id: id))
        detail.invalidate(termID: context.termID, snapshotRevision: context.snapshotRevision + 1,
                          authenticationRevision: context.authenticationRevision)
        XCTAssertNil(detail.pendingDelete)
        XCTAssertNil(detail.route)
        XCTAssertFalse(detail.confirmDelete())
    }

    @MainActor
    func testInvalidatedDetailDoesNotOpenEditorOrDeleteConfirmation() throws {
        let detail = TimetableCourseDetailCoordinator()
        let identity = TimetableManualCourseIdentity(owner: "user:alice", ruleID: -7)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue,
                                  editableManualCourse: identity))
        let id = try XCTUnwrap(detail.route?.id)
        XCTAssertTrue(detail.beginAction(.edit, id: id))
        detail.invalidate(termID: 9, snapshotRevision: 5, authenticationRevision: 3)
        detail.finish(id: id)
        XCTAssertNil(detail.takeReadyAction())
        XCTAssertEqual(detail.phase, .idle)
    }

    @MainActor
    func testOpeningCanBeClosedAndOldOpenCompletionIsIgnored() throws {
        let detail = TimetableCourseDetailCoordinator()
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue))
        let id = try XCTUnwrap(detail.route?.id)
        XCTAssertTrue(detail.beginClose(id: id))
        XCTAssertEqual(detail.phase, .closing)
        detail.markOpen(id: id)
        XCTAssertEqual(detail.phase, .closing)
        XCTAssertFalse(detail.beginClose(id: id))
        detail.finish(id: id)
        XCTAssertEqual(detail.phase, .idle)
        XCTAssertNil(detail.route)
        XCTAssertFalse(detail.isPresenting)
    }

    @MainActor
    func testOldCompletionCannotClearNewRoute() throws {
        let detail = TimetableCourseDetailCoordinator()
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue))
        let old = try XCTUnwrap(detail.route?.id)
        XCTAssertTrue(detail.beginClose(id: old))
        detail.finish(id: old)
        XCTAssertTrue(detail.open(course: course(name: "新课程"), context: context, color: .red))
        let current = try XCTUnwrap(detail.route?.id)
        detail.markOpen(id: old)
        detail.finish(id: old)
        XCTAssertEqual(detail.route?.id, current)
        XCTAssertEqual(detail.phase, .opening)
    }

    @MainActor
    func testAuthenticationTermAndSnapshotChangesClearDetail() {
        let detail = TimetableCourseDetailCoordinator()
        for (term, snapshot, authentication) in [(8, 5, 4), (9, 5, 3), (8, 6, 3)] {
            XCTAssertTrue(detail.open(course: course(), context: context, color: .blue))
            detail.invalidate(termID: term, snapshotRevision: snapshot,
                              authenticationRevision: authentication)
            XCTAssertNil(detail.route)
            XCTAssertEqual(detail.phase, .idle)
        }
    }

    @MainActor
    func testMatchingIdentityRetainsDetailAndPagerBlocksOpening() {
        let detail = TimetableCourseDetailCoordinator()
        detail.setPagerBusy(true)
        XCTAssertFalse(detail.open(course: course(), context: context, color: .blue))
        detail.setPagerBusy(false)
        XCTAssertTrue(detail.open(course: course(), context: context, color: .blue))
        detail.invalidate(termID: 8, snapshotRevision: 5, authenticationRevision: 3)
        XCTAssertNotNil(detail.route)
        detail.clear()
        XCTAssertNil(detail.route)
    }

    @MainActor
    func testLongTitleAndDynamicTypeIncreaseMeasuredContentHeight() {
        func height(name: String, room: String? = "A101", teacher: String? = "教师",
                    size: DynamicTypeSize, glassHeader: Bool = false) -> CGFloat {
            let view = TimetableDetailContent(course: course(name: name, room: room,
                                                             teacher: teacher), courseColor: .blue,
                                               focusTitle: false, onClose: {},
                                               glassHeader: glassHeader)
                .frame(width: 343)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.dynamicTypeSize, size)
            return UIHostingController(rootView: view)
                .sizeThatFits(in: CGSize(width: 343, height: 2_000)).height
        }
        let short = height(name: "机器学习", size: .medium)
        XCTAssertGreaterThan(short, 0)
        XCTAssertGreaterThan(height(name: String(repeating: "Python 数据分析与可视化技术", count: 4),
                                    size: .medium), short)
        XCTAssertGreaterThan(height(name: "机器学习", size: .accessibility2), short)
        XCTAssertGreaterThan(height(name: "机器学习",
                                    room: String(repeating: "教学楼与实验室", count: 8),
                                    teacher: String(repeating: "任课教师", count: 8),
                                    size: .medium), short)
        XCTAssertGreaterThan(height(name: "机器学习", size: .medium, glassHeader: true), short)
    }

    func testInformationRowsKeepFullValuesAndOptionalTeachingWeek() {
        let full = course(name: "Python 数据分析与可视化技术",
                          room: "综合实验楼 A101 与 B202", teacher: "张老师、李老师")
        let rows = TimetableDetailInformation.rows(for: full)
        XCTAssertEqual(rows.map(\.label), ["日期与时间", "教室", "任课教师", "教学周", "节次"])
        XCTAssertEqual(rows[0].value, "2026-09-08 · 08:00–09:35")
        XCTAssertEqual(rows[1].value, full.room ?? "")
        XCTAssertEqual(rows[2].value, full.teacher ?? "")
        XCTAssertEqual(rows[3].value, full.weekExpression ?? "")
        XCTAssertTrue(rows[3].isSecondary)
        XCTAssertEqual(rows[4].value, "第 1–2 节")
        XCTAssertEqual(full.name, "Python 数据分析与可视化技术")

        let noWeek = TimetableDetailInformation.rows(for: course(weeks: nil))
        XCTAssertFalse(noWeek.contains(where: { $0.label == "教学周" }))
    }
}
