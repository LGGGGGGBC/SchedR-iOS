import Foundation
import Security

// MARK: - 本地数据

struct Dataset: Codable {
    var courses: [Course] = []
    var semester: Semester = .guess
    var account: String = ""
    var lastSyncAt: Date?
    var loggedIn: Bool = false
}

final class CourseStore: ObservableObject {
    @Published var courses: [Course] = []
    @Published var semester: Semester = .guess
    @Published var account: String = ""
    @Published var loggedIn: Bool = false
    @Published var lastSyncAt: Date?
    @Published var syncError: String?
    @Published var isSyncing: Bool = false

    private let folderURL: URL
    private let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        folderURL = base.appendingPathComponent("SchedR", isDirectory: true)
        fileURL = folderURL.appendingPathComponent("dataset.json")
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        load()
    }

    // MARK: 读取/保存

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let dataset = try? decoder.decode(Dataset.self, from: data) else { return }
        courses = dataset.courses
        semester = dataset.semester
        account = dataset.account
        lastSyncAt = dataset.lastSyncAt
        loggedIn = dataset.loggedIn
    }

    func save() {
        let dataset = Dataset(courses: courses,
                              semester: semester,
                              account: account,
                              lastSyncAt: lastSyncAt,
                              loggedIn: loggedIn)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        guard let data = try? encoder.encode(dataset) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: 派生状态

    var currentWeek: Int { WeekCalculator.currentWeek(startDate: semester.effectiveStart) }

    var hasCourses: Bool { !courses.isEmpty }

    /// 课表里出现过的最大周次，用于周次选择器上界
    var maxWeek: Int {
        let maxInCourses = courses.compactMap { $0.weeks.max() }.max() ?? 20
        return max(20, maxInCourses)
    }

    func courses(week: Int, weekDay: Int? = nil) -> [Course] {
        courses
            .filter { $0.active(week: week) }
            .filter { weekDay == nil || $0.weekDay == weekDay }
            .sorted { lhs, rhs in
                if lhs.startSection != rhs.startSection { return lhs.startSection < rhs.startSection }
                return lhs.name < rhs.name
            }
    }

    // MARK: 变更

    func apply(courses newCourses: [Course], semester newSemester: Semester, account newAccount: String) {
        courses = newCourses
        semester = newSemester
        account = newAccount
        loggedIn = true
        lastSyncAt = Date()
        syncError = nil
        save()
    }

    func markLoggedIn(_ value: Bool) {
        loggedIn = value
        save()
    }

    func updateStartDate(_ date: Date?) {
        semester.startDate = date
        save()
    }

    func clearAll() {
        courses = []
        lastSyncAt = nil
        syncError = nil
        loggedIn = false
        save()
        KeychainStore.delete()
    }

    func rememberPassword(_ password: String) {
        KeychainStore.save(password: password, account: account.isEmpty ? "schedr" : account)
    }

    func recalledPassword() -> String {
        KeychainStore.read(account: account.isEmpty ? "schedr" : account)
    }
}

// MARK: - 钥匙串

enum KeychainStore {
    private static let service = "com.lggggggbc.schedr.password"

    static func save(password: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        guard let data = password.data(using: .utf8) else { return }
        var attributes = query
        attributes[kSecValueData as String] = data
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func read(account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let password = String(data: data, encoding: .utf8) else { return "" }
        return password
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
    }
}
