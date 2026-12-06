import Foundation
import XCTest
@testable import HandHelperNative

final class AnalysisDataTests: XCTestCase {
    private let terms = #"[{"id":8,"source_term_id":"2025-2026-2","display_name":"2025-2026 第二学期","start_date":null,"is_current":true}]"#
    private let grades = #"[{"id":4,"term_id":8,"course_code":"C001","course_name":"机器学习","course_type":null,"credits":2.5,"score":"良好","final_exam_score":null,"usual_score":null,"grade_point":3.2,"weighted_grade_point":8,"exam_type":null,"makeup_flag":false,"retake_flag":true}]"#
    private let summary = #"{"total_courses":1,"total_credits":2.5,"earned_credits":2.5,"failed_courses":0,"average_score":71.25,"gpa":3.17,"gpa_note":"服务端估算"}"#

    @MainActor
    func testAssociationRequestsAreReusedAndInvalidated() async {
        let path = "/api/v1/grades/course-associations?term_id=8"
        let api = AnalysisAPIStub(responses: [path: "[]"])
        let state = await makeState(user: "alice", api: api)
        let store = GradeAssociationStore(state: state)
        store.load(termID: 8)
        store.load(termID: 8)
        for _ in 0..<100 where store.phases[8] == .loading { await Task.yield() }
        XCTAssertEqual(store.phases[8], .loaded([]))
        store.load(termID: 8)
        XCTAssertEqual(api.paths.filter { $0 == path }.count, 1)
        store.invalidate()
        XCTAssertNil(store.phases[8])
        store.load(termID: 8)
        for _ in 0..<100 where store.phases[8] == .loading { await Task.yield() }
        XCTAssertEqual(api.paths.filter { $0 == path }.count, 2)
    }

    @MainActor
    func testLateAssociationResponseCannotOverwriteNewGenerationOrOtherTerm() async {
        let api = AssociationControlledAPI()
        let state = await makeState(user: "alice", api: api)
        let store = GradeAssociationStore(state: state)
        store.load(termID: 8)
        for _ in 0..<100 where api.pending.count < 1 { await Task.yield() }
        store.invalidate()
        store.load(termID: 8)
        store.load(termID: 9)
        for _ in 0..<100 where api.pending.count < 3 { await Task.yield() }
        XCTAssertEqual(api.pending.count, 3)
        api.finish(index: 1, result: .success("[]"))
        api.finish(index: 2, result: .success("[]"))
        for _ in 0..<100 where store.phases[8] == .loading || store.phases[9] == .loading { await Task.yield() }
        api.finish(index: 0, result: .failure(APIError.connection))
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(store.phases[8], .loaded([]))
        XCTAssertEqual(store.phases[9], .loaded([]))
    }

    @MainActor
    func testAssociationFailureRetryAndUnsupportedAreDistinct() async {
        let api = AssociationControlledAPI()
        let state = await makeState(user: "alice", api: api)
        let store = GradeAssociationStore(state: state)
        store.load(termID: 8)
        for _ in 0..<100 where api.pending.count < 1 { await Task.yield() }
        api.finish(index: 0, result: .failure(APIError.connection))
        for _ in 0..<100 where store.phases[8] == .loading { await Task.yield() }
        if case .failed? = store.phases[8] {} else { XCTFail("网络错误应可重试") }
        store.load(termID: 8, force: true)
        for _ in 0..<100 where api.pending.count < 2 { await Task.yield() }
        api.finish(index: 1, result: .success("[]"))
        for _ in 0..<100 where store.phases[8] == .loading { await Task.yield() }
        XCTAssertEqual(store.phases[8], .loaded([]))
        store.load(termID: 9)
        for _ in 0..<100 where api.pending.count < 3 { await Task.yield() }
        api.finish(index: 2, result: .failure(APIError.invalidData(status: 404)))
        for _ in 0..<100 where store.phases[9] == .loading { await Task.yield() }
        XCTAssertEqual(store.phases[9], .unsupported)
    }

    @MainActor
    func testIdentityChangeAndReplacementServiceIsolateLateResponse() async {
        let oldAPI = AssociationControlledAPI()
        let oldState = await makeState(user: "alice", api: oldAPI)
        let oldStore = GradeAssociationStore(state: oldState)
        oldStore.load(termID: 8)
        for _ in 0..<100 where oldAPI.pending.isEmpty { await Task.yield() }
        oldState.handleUnauthorized()
        oldStore.invalidate()
        let newAPI = AssociationControlledAPI()
        let newState = await makeState(user: "bob", api: newAPI)
        let newStore = GradeAssociationStore(state: newState)
        newStore.load(termID: 8)
        for _ in 0..<100 where newAPI.pending.isEmpty { await Task.yield() }
        newAPI.finish(index: 0, result: .success("[]"))
        for _ in 0..<100 where newStore.phases[8] == .loading { await Task.yield() }
        oldAPI.finish(index: 0, result: .failure(APIError.connection))
        for _ in 0..<10 { await Task.yield() }
        XCTAssertNil(oldStore.phases[8])
        XCTAssertEqual(newStore.phases[8], .loaded([]))
    }

    func testPersistedGradeAndSummaryDecodeWithoutClientRecalculation() throws {
        let grade = try XCTUnwrap(JSONDecoder().decode([GradeRecord].self, from: Data(grades.utf8)).first)
        XCTAssertEqual(grade.courseName, "机器学习")
        XCTAssertEqual(grade.score, "良好")
        XCTAssertNil(grade.finalExamScore)
        XCTAssertTrue(grade.retakeFlag)
        let value = try JSONDecoder().decode(GradeSummary.self, from: Data(summary.utf8))
        XCTAssertEqual(value.averageScore, 71.25)
        XCTAssertEqual(value.gpa, 3.17)
        XCTAssertEqual(value.gpaNote, "服务端估算")
    }

    func testAIProviderSettingsNeverDecodesOrStoresPlaintextKey() throws {
        let response = #"{"configured":true,"provider":"APIKEY.FAN","base_url":"https://api.apikey.fan/v1","model":"model-a","api_key_hint":"••••abcd","available_models":["model-a","model-b"],"models_synced_at":"2026-11-08T00:00:00","requires_apikey_fan_migration":false}"#
        let setting = try JSONDecoder().decode(AIProviderSettings.self, from: Data(response.utf8))
        XCTAssertTrue(setting.configured)
        XCTAssertEqual(setting.apiKeyHint, "••••abcd")
        XCTAssertEqual(setting.availableModels, ["model-a", "model-b"])
        XCTAssertFalse(setting.requiresAPIKeyFanMigration)
    }

    @MainActor
    func testRefreshUsesActualPathsAndCacheIsAccountScoped() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let api = AnalysisAPIStub(responses: [
            "/api/v1/terms": terms,
            "/api/v1/grades?term_id=8": grades,
            "/api/v1/grades/summary?term_id=8": summary,
            "/api/v1/grades/ai-analyses?term_id=8": "[]"
        ])
        let alice = await makeState(user: "alice", api: api)
        let aliceOwner = try alice.requireCurrentAccount(revision: alice.authenticationRevision)
        let repo = AnalysisRepository(state: alice, api: api, directory: folder)
        let snapshot = try await repo.refresh(owner: aliceOwner, revision: alice.authenticationRevision)
        XCTAssertEqual(snapshot.byTerm[8]?.grades.first?.courseName, "机器学习")
        XCTAssertEqual(api.paths, ["/api/v1/terms", "/api/v1/grades?term_id=8",
                                   "/api/v1/grades/summary?term_id=8",
                                   "/api/v1/grades/ai-analyses?term_id=8"])
        XCTAssertEqual(try repo.cached(owner: aliceOwner, revision: alice.authenticationRevision), snapshot)

        let bob = await makeState(user: "bob", api: api)
        let bobOwner = try bob.requireCurrentAccount(revision: bob.authenticationRevision)
        XCTAssertNil(try AnalysisRepository(state: bob, api: api, directory: folder)
            .cached(owner: bobOwner, revision: bob.authenticationRevision))
        let rotatedAlice = await makeState(user: "alice", api: api, cookie: "session=rotated")
        XCTAssertNotNil(try AnalysisRepository(state: rotatedAlice, api: api, directory: folder)
            .cached(owner: aliceOwner, revision: rotatedAlice.authenticationRevision))
    }

    @MainActor
    func testFailedHistoryMarkerPreventsDeleteRequest() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let blocked = parent.appendingPathComponent("not-a-directory")
        try Data("file".utf8).write(to: blocked)
        let api = AnalysisAPIStub(responses: [:])
        let state = await makeState(user: "alice", api: api)
        let owner = try state.requireCurrentAccount(revision: state.authenticationRevision)
        let repo = AnalysisRepository(state: state, api: api, directory: blocked)
        do {
            try await repo.deleteAnalysisHistory(termID: 8, owner: owner, revision: state.authenticationRevision)
            XCTFail("Deletion must not be sent if the marker cannot be persisted")
        } catch {}
        XCTAssertFalse(api.paths.contains { $0.contains("#DELETE") })
    }

    @MainActor
    func testHistoryCacheDoesNotCrossAccountOrService() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let api = AnalysisAPIStub(responses: [
            "/api/v1/terms": terms, "/api/v1/grades?term_id=8": grades,
            "/api/v1/grades/summary?term_id=8": summary,
            "/api/v1/grades/ai-analyses?term_id=8": "[]"
        ])
        let alice = await makeState(user: "alice", api: api)
        let bob = await makeState(user: "bob", api: api)
        let aliceOwner = try alice.requireCurrentAccount(revision: alice.authenticationRevision)
        let bobOwner = try bob.requireCurrentAccount(revision: bob.authenticationRevision)
        let first = URL(string: "https://first.example")!
        let second = URL(string: "https://second.example")!
        let repo = AnalysisRepository(state: alice, api: api, directory: folder, baseURL: first)
        _ = try await repo.refresh(owner: aliceOwner, revision: alice.authenticationRevision)
        XCTAssertNil(try AnalysisRepository(state: alice, api: api, directory: folder, baseURL: second)
            .cached(owner: aliceOwner, revision: alice.authenticationRevision))
        XCTAssertNil(try AnalysisRepository(state: bob, api: api, directory: folder, baseURL: first)
            .cached(owner: bobOwner, revision: bob.authenticationRevision))
    }

    @MainActor
    func testCancelledOldRefreshCannotClearHistoryDirtyMarker() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let api = DelayedHistoryAPI(responses: [
            "/api/v1/terms": terms, "/api/v1/grades?term_id=8": grades,
            "/api/v1/grades/summary?term_id=8": summary
        ])
        let state = await makeState(user: "alice", api: api)
        let revision = state.authenticationRevision
        let owner = try state.requireCurrentAccount(revision: revision)
        let repo = AnalysisRepository(state: state, api: api, directory: folder)
        let refresh = Task { try await repo.refresh(owner: owner, revision: revision) }
        await fulfillment(of: [api.historyStarted], timeout: 3)
        guard api.historyContinuation != nil else {
            refresh.cancel()
            XCTFail("History request did not start")
            return
        }
        refresh.cancel()
        try await repo.deleteAnalysisHistory(termID: 8, owner: owner, revision: revision)
        api.finishHistory()
        do {
            _ = try await refresh.value
            XCTFail("A cancelled old refresh must not publish its snapshot")
        } catch {}
        XCTAssertNil(try repo.cached(owner: owner, revision: revision))
    }

    @MainActor
    func testHistoryDeletionTimeoutDisconnectAndCancellationFailClosed() async throws {
        let failures: [Error] = [APIError.timeout, APIError.connection, CancellationError()]
        for failure in failures {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let api = AnalysisAPIStub(responses: [
                "/api/v1/terms": terms, "/api/v1/grades?term_id=8": grades,
                "/api/v1/grades/summary?term_id=8": summary,
                "/api/v1/grades/ai-analyses?term_id=8": "[]"
            ])
            let state = await makeState(user: "alice", api: api)
            let revision = state.authenticationRevision
            let owner = try state.requireCurrentAccount(revision: revision)
            let repo = AnalysisRepository(state: state, api: api, directory: folder)
            _ = try await repo.refresh(owner: owner, revision: revision)
            api.deleteError = failure
            do {
                try await repo.deleteAnalysisHistory(termID: 8, owner: owner, revision: revision)
                XCTFail("An uncertain deletion must not report success")
            } catch {}
            let restarted = AnalysisRepository(state: state, api: api, directory: folder)
            XCTAssertNil(try restarted.cached(owner: owner, revision: revision))
            api.deleteError = nil
            _ = try await restarted.refresh(owner: owner, revision: revision)
            XCTAssertNotNil(try restarted.cached(owner: owner, revision: revision))
        }
    }

    @MainActor
    func testSuccessfulDeletionWithUnwritableSnapshotFailsClosedAcrossRestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let history = #"[{"id":1,"term_id":8,"content":"旧报告","provider":"test","model":"test","created_at":"2026-01-01T00:00:00Z","cached":false}]"#
        let historyPath = "/api/v1/grades/ai-analyses?term_id=8"
        let api = AnalysisAPIStub(responses: [
            "/api/v1/terms": terms, "/api/v1/grades?term_id=8": grades,
            "/api/v1/grades/summary?term_id=8": summary, historyPath: history,
            historyPath + "#DELETE": #"{"deleted":1}"#
        ])
        let state = await makeState(user: "alice", api: api)
        let revision = state.authenticationRevision
        let owner = try state.requireCurrentAccount(revision: revision)
        let repo = AnalysisRepository(state: state, api: api, directory: folder)
        _ = try await repo.refresh(owner: owner, revision: revision)
        let cache = folder.appendingPathComponent("analysis_native_snapshot_v1.json")
        let original = try Data(contentsOf: cache)
        api.onDelete = {
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        }
        try await repo.deleteAnalysisHistory(termID: 8, owner: owner, revision: revision)
        XCTAssertEqual(try Data(contentsOf: cache), original, "Both cache rewrite and removal should fail")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let restarted = AnalysisRepository(state: state, api: api, directory: folder)
        XCTAssertNil(try restarted.cached(owner: owner, revision: revision))
        api.onDelete = nil
        api.responses[historyPath] = "[]"
        _ = try await restarted.refresh(owner: owner, revision: revision)
        XCTAssertEqual(try restarted.cached(owner: owner, revision: revision)?.byTerm[8]?.history.count, 0)
    }

    @MainActor
    func testHistoryDeletionUncertainOutcomeBlocksOfflineCacheUntilRefresh() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let api = AnalysisAPIStub(responses: [
            "/api/v1/terms": terms,
            "/api/v1/grades?term_id=8": grades,
            "/api/v1/grades/summary?term_id=8": summary,
            "/api/v1/grades/ai-analyses?term_id=8": "[]"
        ])
        let state = await makeState(user: "alice", api: api)
        let revision = state.authenticationRevision
        let owner = try state.requireCurrentAccount(revision: revision)
        let repo = AnalysisRepository(state: state, api: api, directory: folder)
        _ = try await repo.refresh(owner: owner, revision: revision)
        do {
            try await repo.deleteAnalysisHistory(termID: 8, owner: owner, revision: revision)
            XCTFail("The invalid response must not be treated as a confirmed deletion")
        } catch {}
        let restarted = AnalysisRepository(state: state, api: api, directory: folder)
        XCTAssertNil(try restarted.cached(owner: owner, revision: revision))
        _ = try await restarted.refresh(owner: owner, revision: revision)
        XCTAssertNotNil(try restarted.cached(owner: owner, revision: revision))
    }

    @MainActor
    func testAIJobUsesIdempotencyAndPersistsAccountScopedRecoveryMetadata() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = ###"{"term_id":8,"content":"## 报告","provider":"test","model":"model","created_at":"2026-09-08T10:00:00","cached":false}"###
        let job = ###"{"job_id":"job-1","term_id":8,"input_hash":"hash","provider":"test","model":"model","status":"succeeded","reused":false,"cached":false,"attempt":1,"created_at":"2026-09-08T10:00:00","updated_at":"2026-09-08T10:00:01","started_at":"2026-09-08T10:00:00","finished_at":"2026-09-08T10:00:01","error_code":null,"error_message":null,"analysis_id":4,"analysis":{"term_id":8,"content":"## 报告","provider":"test","model":"model","created_at":"2026-09-08T10:00:00","cached":false}}"###
        let api = AnalysisAPIStub(responses: [
            "/api/v1/terms": terms,
            "/api/v1/grades?term_id=8": grades,
            "/api/v1/grades/summary?term_id=8": summary,
            "/api/v1/grades/ai-analyses?term_id=8": "[]",
            "/api/v1/grades/ai-analysis/jobs?term_id=8&force_refresh=true": job,
            "/api/v1/grades?term_id=8#DELETE": #"{"term_id":8,"grades_deleted":1,"analyses_deleted":1}"#
        ])
        let state = await makeState(user: "alice", api: api)
        let revision = state.authenticationRevision
        let owner = try state.requireCurrentAccount(revision: revision)
        let repo = AnalysisRepository(state: state, api: api, directory: folder)
        _ = try await repo.refresh(owner: owner, revision: revision)
        XCTAssertFalse(api.paths.contains(where: { $0.contains("ai-analysis?") }),
                       "普通加载不能主动生成 AI 报告")
        let draft = PersistedGradeAIJob(termID: 8, idempotencyKey: "stable-key",
                                        forceRefresh: true, job: nil, createdAt: Date())
        try repo.savePersistedJob(draft, owner: owner, revision: revision)
        let generated = try await repo.createAnalysisJob(termID: 8, force: true, idempotencyKey: "stable-key")
        XCTAssertEqual(generated.analysis?.content, "## 报告")
        XCTAssertTrue(api.paths.contains(where: { $0.hasPrefix("/api/v1/grades/ai-analysis/jobs?term_id=8&force_refresh=true") }))
        let saved = PersistedGradeAIJob(termID: 8, idempotencyKey: "stable-key",
                                        forceRefresh: true, job: generated, createdAt: draft.createdAt)
        try repo.savePersistedJob(saved, owner: owner, revision: revision)
        XCTAssertEqual(try repo.persistedJobs(owner: owner, revision: revision).first?.job?.jobID, "job-1")

        let bob = await makeState(user: "bob", api: api)
        let bobOwner = try bob.requireCurrentAccount(revision: bob.authenticationRevision)
        let bobRepository = AnalysisRepository(state: bob, api: api, directory: folder)
        XCTAssertTrue(try bobRepository.persistedJobs(owner: bobOwner, revision: bob.authenticationRevision).isEmpty)
        let bobDraft = PersistedGradeAIJob(termID: 9, idempotencyKey: "bob-key",
                                           forceRefresh: false, job: nil, createdAt: Date())
        try bobRepository.savePersistedJob(bobDraft, owner: bobOwner, revision: bob.authenticationRevision)
        XCTAssertEqual(try bobRepository.persistedJobs(owner: bobOwner, revision: bob.authenticationRevision).first?.id,
                       "bob-key")
        XCTAssertEqual(try repo.persistedJobs(owner: owner, revision: revision).first?.job?.jobID, "job-1",
                       "Saving Bob's recovery metadata must not overwrite Alice's job.")

        try await repo.deleteGrades(termID: 8, owner: owner, revision: revision)
        XCTAssertNil(try repo.cached(owner: owner, revision: revision)?.byTerm[8])
        XCTAssertTrue(api.paths.contains("/api/v1/grades?term_id=8#DELETE"))
    }

    @MainActor
    func testCachedTermsSwitchWithoutAnotherRequestAndLateResponseCannotRestoreOldAccount() async throws {
        let api = AnalysisAPIStub(responses: [:])
        let state = await makeState(user: "alice", api: api)
        state.selectedTab = .analysis
        let current = try XCTUnwrap(JSONDecoder().decode([TermInfo].self,
            from: Data(terms.utf8)).first)
        let second = TermInfo(id: 9, sourceTermID: "2026-2027-1",
                              displayName: "下一学期", startDate: nil, isCurrent: false)
        let grade = try XCTUnwrap(JSONDecoder().decode([GradeRecord].self,
            from: Data(grades.utf8)).first)
        let value = try JSONDecoder().decode(GradeSummary.self, from: Data(summary.utf8))
        let cached = AnalysisSnapshot(terms: [current, second], byTerm: [
            8: AnalysisTermData(grades: [grade], summary: value, history: []),
            9: AnalysisTermData(grades: [], summary: value, history: [])
        ], savedAt: Date(timeIntervalSince1970: 0))
        let repository = AnalysisDelayedRepository(snapshot: cached)
        let model = AnalysisViewModel(state: state, repository: repository)
        model.loadIfNeeded()
        XCTAssertEqual(model.selectedTermID, 8)
        model.selectTerm(9)
        XCTAssertEqual(model.selectedTermID, 9)
        XCTAssertEqual(model.selectedData?.grades.count, 0)
        await fulfillment(of: [repository.started], timeout: 3)
        state.selectedTab = .today
        state.selectedTab = .analysis
        model.loadIfNeeded()
        XCTAssertEqual(repository.refreshCalls, 1)
        await state.logout()
        model.authenticationDidChange()
        repository.finish()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertNil(model.snapshot)
        XCTAssertNil(model.selectedTermID)
    }

    @MainActor
    func testDurableJobPollingPersistsOneKeyAndPublishesSucceededReport() async throws {
        let term = try XCTUnwrap(JSONDecoder().decode([TermInfo].self, from: Data(terms.utf8)).first)
        let grade = try XCTUnwrap(JSONDecoder().decode([GradeRecord].self, from: Data(grades.utf8)).first)
        let summary = try JSONDecoder().decode(GradeSummary.self, from: Data(summary.utf8))
        let snapshot = AnalysisSnapshot(terms: [term], byTerm: [
            term.id: AnalysisTermData(grades: [grade], summary: summary, history: [])
        ], savedAt: Date())
        let repository = AnalysisJobRepository(snapshot: snapshot, terminalStatus: .succeeded)
        let api = AnalysisAPIStub(responses: [:])
        let state = await makeState(user: "alice", api: api)
        state.selectedTab = .analysis
        let model = AnalysisViewModel(state: state, repository: repository)
        model.loadIfNeeded()
        for _ in 0..<10 { await Task.yield() }

        let completed = expectation(description: "durable job completes")
        model.generateAnalysis {
            XCTAssertEqual($0.content, "## 异步报告")
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 3)
        XCTAssertEqual(repository.createCalls, 1)
        XCTAssertEqual(repository.pollCalls, 1)
        XCTAssertEqual(model.currentAnalysis?.content, "## 异步报告")
        XCTAssertFalse(model.analyzing)
        XCTAssertTrue(repository.saved.isEmpty, "terminal jobs are removed after their report is persisted server-side")
    }

    @MainActor
    func testUnknownJobRequiresExplicitQueryWithoutCreatingAnotherTask() async throws {
        let term = try XCTUnwrap(JSONDecoder().decode([TermInfo].self, from: Data(terms.utf8)).first)
        let grade = try XCTUnwrap(JSONDecoder().decode([GradeRecord].self, from: Data(grades.utf8)).first)
        let summary = try JSONDecoder().decode(GradeSummary.self, from: Data(summary.utf8))
        let snapshot = AnalysisSnapshot(terms: [term], byTerm: [
            term.id: AnalysisTermData(grades: [grade], summary: summary, history: [])
        ], savedAt: Date())
        let repository = AnalysisJobRepository(snapshot: snapshot, terminalStatus: .unknown)
        let api = AnalysisAPIStub(responses: [:])
        let state = await makeState(user: "alice", api: api)
        state.selectedTab = .analysis
        let model = AnalysisViewModel(state: state, repository: repository)
        model.loadIfNeeded()
        for _ in 0..<10 { await Task.yield() }

        model.generateAnalysis { _ in XCTFail("Unknown jobs must not publish a report") }
        for _ in 0..<100 where repository.pollCalls == 0 { await Task.yield() }
        XCTAssertEqual(repository.createCalls, 1)
        XCTAssertTrue(model.analysisJobNeedsManualAttention)
        XCTAssertEqual(repository.saved.count, 1, "Unknown jobs remain resumable by their original job ID.")

        model.resumeAnalysisJob()
        for _ in 0..<100 where repository.pollCalls < 2 { await Task.yield() }
        XCTAssertEqual(repository.createCalls, 1, "Manual status retry must not create a new billable job.")
    }

    @MainActor
    func testVisibilityRestoreReadsPersistedJobsOncePerAnalysisEntry() async throws {
        let term = try XCTUnwrap(JSONDecoder().decode([TermInfo].self, from: Data(terms.utf8)).first)
        let summary = try JSONDecoder().decode(GradeSummary.self, from: Data(summary.utf8))
        let snapshot = AnalysisSnapshot(terms: [term], byTerm: [
            term.id: AnalysisTermData(grades: [], summary: summary, history: [])
        ], savedAt: Date())
        let repository = AnalysisJobRepository(snapshot: snapshot, terminalStatus: .succeeded)
        let state = await makeState(user: "alice", api: AnalysisAPIStub(responses: [:]))
        state.selectedTab = .analysis
        let model = AnalysisViewModel(state: state, repository: repository)

        XCTAssertTrue(model.visibilityDidChange(true))
        XCTAssertEqual(repository.persistedReads, 1,
                       "The tab-entry path must restore durable jobs once, not once per wrapper call.")
    }

    @MainActor
    func testAISettingsLoadAndUserModelSelection() async {
        let settings = #"{"configured":true,"provider":"APIKEY.FAN","base_url":"https://api.apikey.fan/v1","model":"model-a","api_key_hint":"••••abcd","available_models":["model-a","model-b"],"models_synced_at":null,"requires_apikey_fan_migration":false}"#
        let api = AnalysisAPIStub(responses: ["/api/v1/ai/settings": settings])
        let state = await makeState(user: "alice", api: api)
        let model = AIModelSettingsModel(state: state)
        model.load()
        for _ in 0..<100 where !model.ready { await Task.yield() }
        XCTAssertTrue(model.ready)
        XCTAssertEqual(api.paths.filter { $0 == "/api/v1/ai/settings/model" }.count, 0)
        XCTAssertNil(model.message)
        model.selectSavedModel("model-a")
        XCTAssertEqual(api.paths.filter { $0 == "/api/v1/ai/settings/model" }.count, 0)
        model.selectSavedModel("model-b")
        model.selectSavedModel("model-b")
        for _ in 0..<100 where model.switching { await Task.yield() }
        XCTAssertEqual(api.paths.filter { $0 == "/api/v1/ai/settings/model" }.count, 1)
        XCTAssertEqual(model.message, "模型已切换。")
    }

    @MainActor
    private func makeState(user: String, api: any APIClientProtocol, cookie: String? = nil) async -> AppState {
        let preferences = UserDefaults(suiteName: UUID().uuidString)!
        let state = AppState(api: api, sessionStore: AnalysisSessionStub(cookie: cookie ?? "session=\(user)"),
                             authentication: AnalysisAuthStub(user: user), preferences: preferences)
        await state.restoreSession()
        return state
    }
}

private final class DelayedHistoryAPI: APIClientProtocol {
    let responses: [String: String]
    let historyStarted = XCTestExpectation(description: "Old history request started")
    var historyContinuation: CheckedContinuation<String, Error>?
    init(responses: [String: String]) { self.responses = responses }
    func request<Value: Decodable>(_ method: String, path: String, body: Data?,
                                    preserveSessionOnPasswordError: Bool) async throws -> Value {
        let json: String
        if method == "DELETE" {
            json = #"{"deleted":1}"#
        } else if path == "/api/v1/grades/ai-analyses?term_id=8" {
            json = try await withCheckedThrowingContinuation {
                historyContinuation = $0
                historyStarted.fulfill()
            }
        } else if let response = responses[path] {
            json = response
        } else {
            throw APIError.invalidResponse
        }
        return try JSONDecoder().decode(Value.self, from: Data(json.utf8))
    }
    func finishHistory() {
        historyContinuation?.resume(returning: "[]")
        historyContinuation = nil
    }
}

private final class AssociationControlledAPI: APIClientProtocol {
    var pending: [CheckedContinuation<String, Error>?] = []
    func request<Value: Decodable>(_ method: String, path: String, body: Data?,
                                   preserveSessionOnPasswordError: Bool) async throws -> Value {
        let json: String = try await withCheckedThrowingContinuation { continuation in pending.append(continuation) }
        return try JSONDecoder().decode(Value.self, from: Data(json.utf8))
    }
    func finish(index: Int, result: Result<String, Error>) {
        guard pending.indices.contains(index), let continuation = pending[index] else { return }
        pending[index] = nil
        continuation.resume(with: result)
    }
}

@MainActor
private final class AnalysisDelayedRepository: AnalysisRepositoryProtocol {
    let snapshot: AnalysisSnapshot
    let started = XCTestExpectation(description: "Refresh started")
    private var continuation: CheckedContinuation<AnalysisSnapshot, Error>?
    private(set) var refreshCalls = 0

    init(snapshot: AnalysisSnapshot) { self.snapshot = snapshot }
    func cached(owner: String, revision: Int) throws -> AnalysisSnapshot? { snapshot }
    func refresh(owner: String, revision: Int) async throws -> AnalysisSnapshot {
        refreshCalls += 1
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            started.fulfill()
        }
    }
    func finish() {
        continuation?.resume(returning: snapshot)
        continuation = nil
    }
    func createAnalysisJob(termID: Int, force: Bool, idempotencyKey: String) async throws -> GradeAIJob {
        throw APIError.invalidConfiguration
    }
    func analysisJob(id: String) async throws -> GradeAIJob {
        throw APIError.invalidConfiguration
    }
    func cancelAnalysisJob(id: String) async throws -> GradeAIJob {
        throw APIError.invalidConfiguration
    }
    func persistedJobs(owner: String, revision: Int) throws -> [PersistedGradeAIJob] { [] }
    func savePersistedJob(_ job: PersistedGradeAIJob, owner: String, revision: Int) throws {}
    func removePersistedJob(id: String, owner: String, revision: Int) throws {}
    func deleteGrades(termID: Int, owner: String, revision: Int) async throws {
        throw APIError.invalidConfiguration
    }
}

private final class AnalysisAPIStub: APIClientProtocol {
    var responses: [String: String]
    var onDelete: (() throws -> Void)?
    var deleteError: Error?
    var paths: [String] = []
    init(responses: [String: String]) { self.responses = responses }
    func request<Value: Decodable>(_ method: String, path: String, body: Data?,
                                    preserveSessionOnPasswordError: Bool) async throws -> Value {
        let key = method == "DELETE" ? path + "#DELETE" : path
        paths.append(key)
        if method == "DELETE" {
            try onDelete?()
            if let deleteError { throw deleteError }
        }
        guard let response = responses[key] ?? responses.first(where: { key.hasPrefix($0.key) })?.value else {
            throw APIError.invalidResponse
        }
        return try JSONDecoder().decode(Value.self, from: Data(response.utf8))
    }
}

@MainActor
private final class AnalysisJobRepository: AnalysisRepositoryProtocol {
    let snapshot: AnalysisSnapshot
    let terminalStatus: GradeAIJob.Status
    var saved: [PersistedGradeAIJob] = []
    var createCalls = 0
    var pollCalls = 0
    var persistedReads = 0

    init(snapshot: AnalysisSnapshot, terminalStatus: GradeAIJob.Status) {
        self.snapshot = snapshot
        self.terminalStatus = terminalStatus
    }

    func cached(owner: String, revision: Int) throws -> AnalysisSnapshot? { snapshot }
    func refresh(owner: String, revision: Int) async throws -> AnalysisSnapshot { snapshot }
    func createAnalysisJob(termID: Int, force: Bool, idempotencyKey: String) async throws -> GradeAIJob {
        createCalls += 1
        return job(status: .queued)
    }
    func analysisJob(id: String) async throws -> GradeAIJob {
        pollCalls += 1
        return job(status: terminalStatus)
    }
    func cancelAnalysisJob(id: String) async throws -> GradeAIJob { job(status: .cancelled) }
    func persistedJobs(owner: String, revision: Int) throws -> [PersistedGradeAIJob] {
        persistedReads += 1
        return saved
    }
    func savePersistedJob(_ job: PersistedGradeAIJob, owner: String, revision: Int) throws {
        saved.removeAll { $0.id == job.id || $0.idempotencyKey == job.idempotencyKey }
        saved.append(job)
    }
    func removePersistedJob(id: String, owner: String, revision: Int) throws {
        saved.removeAll { $0.id == id }
    }
    func deleteGrades(termID: Int, owner: String, revision: Int) async throws {}

    private func job(status: GradeAIJob.Status) -> GradeAIJob {
        let analysis = status == .succeeded
            ? GradeAIAnalysis(id: 1, termID: snapshot.terms[0].id, content: "## 异步报告",
                              provider: "test", model: "model", createdAt: "2026-11-08T00:00:00", cached: false)
            : nil
        return GradeAIJob(jobID: "job-1", termID: snapshot.terms[0].id, inputHash: "hash",
                          provider: "test", model: "model", status: status, reused: false, cached: false,
                          attempt: 1, createdAt: "2026-11-08T00:00:00", updatedAt: "2026-11-08T00:00:00",
                          startedAt: nil, finishedAt: nil,
                          errorCode: status == .failed ? "UPSTREAM_ERROR" : nil,
                          errorMessage: status == .failed ? "模型服务失败" : nil,
                          analysisID: analysis?.id, analysis: analysis)
    }
}

private final class AnalysisSessionStub: SessionStore {
    var cookie: String?
    init(cookie: String) { self.cookie = cookie }
    func save(cookie: String) { self.cookie = cookie }
    @discardableResult func clear() -> Bool { cookie = nil; return true }
}

private final class AnalysisAuthStub: AuthenticationClientProtocol {
    let user: String
    init(user: String) { self.user = user }
    func login(username: String, password: String) async throws -> (cookie: String, identity: VerifiedIdentity) {
        ("session=\(username)", VerifiedIdentity(authenticated: true, username: username))
    }
    func verify(cookie: String) async throws -> VerifiedIdentity {
        VerifiedIdentity(authenticated: true, username: user)
    }
    func logout(cookie: String) async throws {}
}
