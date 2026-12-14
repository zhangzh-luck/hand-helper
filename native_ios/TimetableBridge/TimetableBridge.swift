import Foundation

struct AcademicTimetableEntry: Codable, Identifiable {
    var id: Int { index }
    let index: Int
    let weekday: Int
    let name: String
    let teacher: String?
    let classroom: String?
    let classLabel: String?
    let weeks: [Int]
    let startPeriod: Int
    let endPeriod: Int
}

struct AcademicTimetablePage: Codable {
    let term: String
    let week: String
    let entries: [AcademicTimetableEntry]
    let notes: [String]
}

struct TimetableBridge: Codable, Identifiable {
    let id: UUID
    let expires: Date
    var page: AcademicTimetablePage?

    enum Issue: LocalizedError {
        case unavailable, expired, invalid
        var errorDescription: String? {
            switch self {
            case .unavailable: return "无法使用共享容器。请检查签名是否保留 App Groups，或改用 Excel 导入。"
            case .expired: return "请先在航的助手的「课表导入」中启动 Safari 导入，再分享课表。"
            case .invalid: return "课表数据不完整，请确认选择了正确的学期和全部周次。"
            }
        }
    }

    private static func file() throws -> URL {
        guard let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.5e7e951f5e3f59e7.1"
        ) else { throw Issue.unavailable }
        let folder = root.appendingPathComponent("Library/Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("SafariTimetable.json")
    }

    static func begin() throws -> UUID {
        let draft = TimetableBridge(id: UUID(), expires: Date().addingTimeInterval(1800))
        try draft.write()
        return draft.id
    }

    static func read() throws -> TimetableBridge {
        let url = try file()
        guard let data = try? Data(contentsOf: url), data.count <= 1_000_000,
              let draft = try? JSONDecoder().decode(Self.self, from: data),
              draft.expires > Date() else {
            try? FileManager.default.removeItem(at: url)
            throw Issue.expired
        }
        return draft
    }

    static func discard(_ id: UUID) {
        guard (try? read().id) == id, let url = try? file() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func save(_ timetable: AcademicTimetablePage) throws {
        guard try Self.read().id == id else { throw Issue.expired }
        var draft = self
        draft.page = timetable
        try draft.write()
    }

    private func write() throws {
        let data = try JSONEncoder().encode(self)
        guard data.count <= 1_000_000 else { throw Issue.invalid }
        try data.write(to: Self.file(), options: [.atomic, .completeFileProtection])
    }

    static func decode(_ json: String) throws -> AcademicTimetablePage {
        guard json.utf8.count <= 900_000,
              let page = try? JSONDecoder().decode(AcademicTimetablePage.self, from: Data(json.utf8)),
              page.term.range(of: #"^20\d{2}-20\d{2}-[12]$"#, options: .regularExpression) != nil,
              page.week.isEmpty, (1...500).contains(page.entries.count), page.notes.count <= 100,
              page.notes.allSatisfy({ $0.count <= 1000 }),
              page.entries.enumerated().allSatisfy({ index, entry in
                  entry.index == index && (1...7).contains(entry.weekday) &&
                  entry.startPeriod >= 1 && entry.startPeriod <= entry.endPeriod && entry.endPeriod <= 13 &&
                  !entry.name.isEmpty && !entry.weeks.isEmpty && entry.weeks.count <= 60 &&
                  entry.weeks.allSatisfy { (1...60).contains($0) }
              }) else { throw Issue.invalid }
        return page
    }
}
