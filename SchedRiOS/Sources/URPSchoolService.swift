import Foundation

// MARK: - 数据模型

struct ScoreRecord: Identifiable, Hashable {
    let id = UUID()
    var course: String
    var score: String
    var credit: String
    var gpa: String
    var nature: String
    var teacher: String
    var term: String
    var code: String
}

struct ExamRecord: Identifiable, Hashable {
    let id = UUID()
    var course: String
    var timeText: String
    var place: String
    var seat: String
    var name: String
    var teacher: String
}

struct FreeRoom: Identifiable, Hashable {
    let id = UUID()
    var classroom: String
    var seats: String
    var floor: String
}

struct FreeBuilding: Identifiable, Hashable {
    let id = UUID()
    var no: String
    var name: String
    var rooms: [FreeRoom]
}

// MARK: - HTML 表格

struct HTMLCell {
    var text: String
    var colspan: Int
    var rowspan: Int
}

enum HTMLTable {
    /// 把带 rowspan/colspan 的行展开成规整文本网格（对齐 urp_bridge.py 的 _grid）
    static func grids(in html: String) -> [[[String]]] {
        tables(in: html).map { grid(rows: $0) }
    }

    static func tables(in html: String) -> [[[HTMLCell]]] {
        var result: [[[HTMLCell]]] = []
        for tableBody in blocks(in: html, tag: "table") {
            let rows = cellsRows(in: tableBody)
            if !rows.isEmpty { result.append(rows) }
        }
        return result
    }

    /// 取 <tag>…</tag> 之间的内容（不处理嵌套，教务页面够用）
    private static func blocks(in html: String, tag: String) -> [String] {
        var out: [String] = []
        var searchStart = html.startIndex
        let open = "<" + tag
        let close = "</" + tag + ">"
        while let openRange = html.range(of: open, options: .caseInsensitive, range: searchStart..<html.endIndex) {
            guard let openEnd = html.range(of: ">", range: openRange.upperBound..<html.endIndex) else { break }
            guard let closeRange = html.range(of: close, options: .caseInsensitive, range: openEnd.upperBound..<html.endIndex) else { break }
            out.append(String(html[openEnd.upperBound..<closeRange.lowerBound]))
            searchStart = closeRange.upperBound
        }
        return out
    }

    private static func cellsRows(in table: String) -> [[HTMLCell]] {
        var rows: [[HTMLCell]] = []
        for rowHTML in blocks(in: table, tag: "tr") {
            var cells: [HTMLCell] = []
            for cellHTML in cellBlocks(in: rowHTML) {
                cells.append(cellHTML)
            }
            if !cells.isEmpty { rows.append(cells) }
        }
        return rows
    }

    /// td / th 一起扫
    private static func cellBlocks(in row: String) -> [HTMLCell] {
        var out: [HTMLCell] = []
        var index = row.startIndex
        let lower = row.lowercased()
        while index < row.endIndex {
            let tdRange = lower.range(of: "<td", range: index..<row.endIndex)
            let thRange = lower.range(of: "<th", range: index..<row.endIndex)
            let start: Range<String.Index>
            if let tdRange, let thRange {
                start = tdRange.lowerBound < thRange.lowerBound ? tdRange : thRange
            } else if let tdRange {
                start = tdRange
            } else if let thRange {
                start = thRange
            } else {
                break
            }
            let tagName = (tdRange.map { start.lowerBound == $0.lowerBound } ?? false) ? "td" : "th"
            guard let openEnd = row.range(of: ">", range: start.upperBound..<row.endIndex) else { break }
            guard let closeRange = lower.range(of: "</" + tagName + ">", range: openEnd.upperBound..<row.endIndex) else { break }

            let attrText = String(row[start.upperBound..<openEnd.lowerBound])
            let body = String(row[openEnd.upperBound..<closeRange.lowerBound])
            out.append(HTMLCell(text: plainText(body),
                                colspan: attribute("colspan", in: attrText) ?? 1,
                                rowspan: attribute("rowspan", in: attrText) ?? 1))
            index = closeRange.upperBound
        }
        return out
    }

    private static func attribute(_ name: String, in attributes: String) -> Int? {
        guard let range = attributes.range(of: name, options: .caseInsensitive) else { return nil }
        let tail = attributes[range.upperBound...]
        guard let eq = tail.firstIndex(of: "=") else { return nil }
        let value = attributes[attributes.index(after: eq)...]
            .drop { $0 == "\"" || $0 == "'" || $0 == " " }
            .prefix { $0.isNumber }
        return Int(value)
    }

    static func plainText(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: "<br>", with: " ", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "<br/>", with: " ", options: .caseInsensitive)
        var result = ""
        var depth = 0
        for char in text {
            if char == "<" { depth += 1; continue }
            if char == ">" { depth = max(0, depth - 1); continue }
            if depth == 0 { result.append(char) }
        }
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"]
        for (key, value) in entities {
            result = result.replacingOccurrences(of: key, with: value, options: .caseInsensitive)
        }
        return result
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func grid(rows: [[HTMLCell]]) -> [[String]] {
        var grid: [[String]] = []
        var pending: [Int: (String, Int)] = [:]
        for row in rows {
            var line: [String] = []
            var col = 0
            var cells = row
            while !cells.isEmpty || pending[col] != nil {
                if let (text, left) = pending[col] {
                    line.append(text)
                    if left > 1 {
                        pending[col] = (text, left - 1)
                    } else {
                        pending.removeValue(forKey: col)
                    }
                    col += 1
                    continue
                }
                if cells.isEmpty { break }
                let cell = cells.removeFirst()
                for i in 0..<max(cell.colspan, 1) {
                    line.append(cell.text)
                    if cell.rowspan > 1 {
                        pending[col + i] = (cell.text, cell.rowspan - 1)
                    }
                }
                col += max(cell.colspan, 1)
            }
            grid.append(line)
        }
        return grid
    }
}

// MARK: - 教务扩展（成绩 / 考试 / 空闲教室）

extension URPService {

    // 会跟随跳转的会话：页面抓取需要它来判断「被踢回登录页」
    private var pageSession: URLSession {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: config)
    }

    private func fullURL(_ path: String) -> URL {
        URL(string: baseURL.absoluteString + path) ?? baseURL
    }

    private func stripHash(_ path: String) -> String {
        if let hash = path.firstIndex(of: "#") { return String(path[path.startIndex..<hash]) }
        return path
    }

    private func looksLikeLogin(_ html: String) -> Bool {
        if html.isEmpty { return true }
        let lower = html.lowercased()
        if lower.contains("j_spring_security_check") || lower.contains("j_captcha") { return true }
        if lower.contains("id=\"tokenvalue\"") { return true }
        if html.count < 3000 && (html.contains("用户登录") || html.contains("请登录")) { return true }
        return false
    }

    func fetchHTML(_ path: String, referer: String = "") async throws -> String {
        var request = URLRequest(url: fullURL(stripHash(path)))
        request.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue(referer.isEmpty ? baseURL.absoluteString + "/index" : baseURL.absoluteString + referer,
                         forHTTPHeaderField: "Referer")

        let (data, response) = try await pageSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URPError.server("页面返回异常") }
        let finalURL = (http.url?.absoluteString ?? "").lowercased()
        if finalURL.contains("/login") || finalURL.contains("gotologin") {
            throw URPError.sessionInvalid
        }
        guard http.statusCode == 200 else {
            throw URPError.server("\(path) 返回 HTTP \(http.statusCode)")
        }
        let html = String(data: data, encoding: .utf8) ?? ""
        if looksLikeLogin(html) {
            throw URPError.sessionInvalid
        }
        return html
    }

    func fetchJSON(_ path: String, referer: String) async throws -> Any {
        var request = URLRequest(url: fullURL(stripHash(path)))
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue(baseURL.absoluteString + (referer.isEmpty ? "/index" : referer),
                         forHTTPHeaderField: "Referer")

        let (data, response) = try await pageSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URPError.server("接口返回异常") }
        if let finalURL = http.url?.absoluteString.lowercased(),
           finalURL.contains("/login") || finalURL.contains("gotologin") {
            throw URPError.sessionInvalid
        }
        guard http.statusCode == 200 else {
            throw URPError.server("接口返回 HTTP \(http.statusCode)")
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("{") || text.hasPrefix("[") else {
            if looksLikeLogin(text) { throw URPError.sessionInvalid }
            throw URPError.server("接口返回了非 JSON 内容")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []) else {
            throw URPError.server("JSON 解析失败")
        }
        return object
    }

    // MARK: 成绩

    private static let scoreIndexPaths = [
        "/student/integratedQuery/scoreQuery/allPassingScores/index",
        "/student/integratedQuery/scoreQuery/schemeScores/index",
        "/student/integratedQuery/scoreQuery/thisTermScores/index"
    ]

    func fetchScores() async throws -> [ScoreRecord] {
        var items: [ScoreRecord] = []

        for indexPath in Self.scoreIndexPaths {
            let html: String
            do {
                html = try await fetchHTML(indexPath)
            } catch {
                continue
            }
            guard let callback = Self.callbackURL(in: html) else { continue }
            guard let object = try? await fetchJSON(callback, referer: indexPath) else { continue }
            items = Self.scoreItems(from: object)
            if !items.isEmpty { break }
        }

        if items.isEmpty {
            // 兜底：有的部署直接给 HTML 表格
            for indexPath in Self.scoreIndexPaths {
                guard let html = try? await fetchHTML(indexPath) else { continue }
                items = URPParser.scoreTable(in: html)
                if !items.isEmpty { break }
            }
        }
        if items.isEmpty {
            throw URPError.server("成绩页已打开，但没有取到成绩数据（可能本学期还没发布）")
        }
        return items
    }

    /// 成绩页是空壳，真正的 callback 里带每会话随机的路径段
    static func callbackURL(in html: String) -> String? {
        let patterns = [
            "var\\s+url\\s*=\\s*[\"']([^\"']*?callback[^\"']*)[\"']",
            "[\"'](/student/[^\"']*?/callback)[\"']"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            if let match = regex.firstMatch(in: html, options: [], range: range),
               match.numberOfRanges > 1,
               let valueRange = Range(match.range(at: 1), in: html) {
                return String(html[valueRange])
            }
        }
        return nil
    }

    /// {"lnList":[{zxjxjhh, cjList:[{courseName, cj, credit, gradePointScore, ...}]}]}
    static func scoreItems(from object: Any) -> [ScoreRecord] {
        guard let root = object as? [String: Any],
              let groups = root["lnList"] as? [[String: Any]] else { return [] }
        var out: [ScoreRecord] = []
        for group in groups {
            let term = (group["zxjxjhh"] as? String) ?? ""
            guard let rows = group["cjList"] as? [[String: Any]] else { continue }
            for row in rows {
                let course = stringValue(row["courseName"])
                if course.isEmpty { continue }
                var score = stringValue(row["cj"])
                if score.isEmpty { score = stringValue(row["zscj"]) }
                if score.isEmpty { score = stringValue(row["courseScore"]) }
                if score.hasSuffix(".0") { score = String(score.dropLast(2)) }
                let idObject = row["id"] as? [String: Any]
                out.append(ScoreRecord(course: course,
                                       score: score,
                                       credit: stringValue(row["credit"]),
                                       gpa: stringValue(row["gradePointScore"]),
                                       nature: stringValue(row["courseAttributeName"]),
                                       teacher: stringValue(row["attendClassTeacher"]),
                                       term: term,
                                       code: stringValue(idObject?["courseNumber"])))
            }
        }
        return out
    }

    static func stringValue(_ value: Any?) -> String {
        if let text = value as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    // MARK: 考试

    func fetchExams() async throws -> [ExamRecord] {
        let fixedPaths = ["/student/examinationManagement/examPlan/index"]
        var items: [ExamRecord] = []

        for path in fixedPaths {
            guard let html = try? await fetchHTML(path) else { continue }
            items = URPParser.examTable(in: html)
            if !items.isEmpty { break }
        }

        if items.isEmpty {
            // 固定入口没数据时，从登录后的菜单里找「考试安排」
            let menuPaths = (try? await discoverExamPaths()) ?? []
            for path in menuPaths where !fixedPaths.contains(path) {
                guard let html = try? await fetchHTML(path) else { continue }
                items = URPParser.examTable(in: html)
                if !items.isEmpty { break }
            }
        }
        if items.isEmpty {
            throw URPError.server("考试页已打开，但没解析到考试记录（可能本学期未发布）")
        }
        return items
    }

    private func discoverExamPaths() async throws -> [String] {
        var links: [(String, String)] = []
        for page in ["/index", "/student/index"] {
            guard let html = try? await fetchHTML(page) else { continue }
            links.append(contentsOf: URPParser.anchorLinks(in: html))
            if links.count > 40 { break }
        }
        let keywords = ["examPlan", "examinationManagement", "考试"]
        var paths: [String] = []
        for (text, href) in links {
            let hay = text + " " + href
            guard keywords.contains(where: { hay.lowercased().contains($0.lowercased()) }) else { continue }
            var path = href
            if let scheme = path.range(of: "http", options: .caseInsensitive) {
                if let slash = path[scheme.lowerBound...].firstIndex(of: "/") {
                    path = String(path[slash...])
                }
            }
            guard path.hasPrefix("/"), !paths.contains(path) else { continue }
            paths.append(path)
        }
        return paths
    }

    // MARK: 空闲教室

    func fetchFreeClassrooms(campusNo: String, campusName: String,
                             sections: String, dayplus: Int,
                             needSwitch: Bool = true) async throws -> [FreeBuilding] {
        if needSwitch && !campusNo.isEmpty {
            var switchRequest = URLRequest(url: fullURL("/student/teachingResources/freeClassroom/today"))
            switchRequest.httpMethod = "POST"
            switchRequest.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            switchRequest.setValue(baseURL.absoluteString + "/student/teachingResources/freeClassroom/index",
                                   forHTTPHeaderField: "Referer")
            switchRequest.httpBody = Self.formEncoded([("position", campusNo + "_n"), ("xqm", campusName)])
            _ = try? await pageSession.data(for: switchRequest)
        }

        var fetchRequest = URLRequest(url: fullURL("/student/teachingResources/freeClassroom/today/" +
                                                   sections + "?dayplus=" + String(dayplus)))
        fetchRequest.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        fetchRequest.setValue(baseURL.absoluteString + "/student/teachingResources/freeClassroom/index",
                              forHTTPHeaderField: "Referer")

        let (data, response) = try await pageSession.data(for: fetchRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URPError.server("空闲教室接口返回异常")
        }
        let text = String(decoding: data, as: UTF8.self)
        if looksLikeLogin(text) { throw URPError.sessionInvalid }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []),
              let root = object as? [String: Any],
              let list = root["spareroomObjList"] as? [[String: Any]] else {
            throw URPError.server("空闲教室数据格式异常")
        }

        var buildings: [FreeBuilding] = []
        for building in list {
            let rooms = (building["claroom"] as? [[String: Any]] ?? []).compactMap { room -> FreeRoom? in
                let name = Self.stringValue(room["classroom"])
                if name.isEmpty { return nil }
                return FreeRoom(classroom: name,
                                seats: Self.stringValue(room["classNumberOfSeats"]),
                                floor: Self.stringValue(room["szlc"]))
            }
            if rooms.isEmpty { continue }
            buildings.append(FreeBuilding(no: Self.stringValue(building["acmcBuilding"]),
                                          name: Self.stringValue(building["acmcBuildingName"]),
                                          rooms: rooms))
        }
        return buildings
    }
}

// MARK: - 表格解析（考试 / 成绩兜底）

extension URPParser {

    private static let examAliases: [String: [String]] = [
        "course": ["课程", "考试科目", "科目", "课程名称"],
        "time": ["考试时间", "时间", "考试日期", "日期"],
        "place": ["考场", "考试地点", "地点", "教室"],
        "seat": ["座位", "座位号", "座号"],
        "name": ["考试名称", "场次", "批次", "考试批次", "类型"],
        "credit": ["学分"],
        "teacher": ["教师", "任课教师", "监考"]
    ]

    private static let scoreAliases: [String: [String]] = [
        "course": ["课程", "课程名称", "科目"],
        "score": ["总成绩", "成绩", "最终成绩", "总评成绩"],
        "credit": ["学分"],
        "gpa": ["绩点", "学分绩点", "GPA"],
        "point": ["成绩点"],
        "nature": ["课程性质", "性质", "课程类别", "类别"],
        "teacher": ["教师", "任课教师"],
        "term": ["学期", "开课学期"],
        "code": ["课程号", "课程代码", "课程编号"]
    ]

    static func anchorLinks(in html: String) -> [(String, String)] {
        guard let regex = try? NSRegularExpression(pattern: "<a\\b[^>]*href\\s*=\\s*[\"']([^\"']+)[\"'][^>]*>(.*?)</a>",
                                                   options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        var out: [(String, String)] = []
        var seen = Set<String>()
        for match in regex.matches(in: html, options: [], range: range) {
            guard match.numberOfRanges > 2,
                  let hrefRange = Range(match.range(at: 1), in: html),
                  let textRange = Range(match.range(at: 2), in: html) else { continue }
            let href = String(html[hrefRange]).trimmingCharacters(in: .whitespaces)
            let text = HTMLTable.plainText(String(html[textRange]))
            if href.isEmpty || href.hasPrefix("javascript") || href.hasPrefix("#") || href.hasPrefix("mailto") {
                continue
            }
            let key = text + "|" + href
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append((text, href))
        }
        return out
    }

    static func examTable(in html: String) -> [ExamRecord] {
        var best: [ExamRecord] = []
        for grid in HTMLTable.grids(in: html) {
            guard grid.count >= 2 else { continue }
            guard let mapped = headerMap(grid, aliases: examAliases) else { continue }
            let headerRow = mapped.0
            let mapping = mapped.1
            var items: [ExamRecord] = []
            for row in grid[(headerRow + 1)...] {
                guard looksLikeDataRow(row) else { continue }
                let course = cell(row, mapping["course"])
                let timeText = cell(row, mapping["time"])
                if course.isEmpty && timeText.isEmpty { continue }
                items.append(ExamRecord(course: course,
                                        timeText: timeText,
                                        place: cell(row, mapping["place"]),
                                        seat: cell(row, mapping["seat"]),
                                        name: cell(row, mapping["name"]),
                                        teacher: cell(row, mapping["teacher"])))
            }
            if items.count > best.count { best = items }
        }
        return best
    }

    static func scoreTable(in html: String) -> [ScoreRecord] {
        var best: [ScoreRecord] = []
        for grid in HTMLTable.grids(in: html) {
            guard grid.count >= 2 else { continue }
            guard let mapped = headerMap(grid, aliases: scoreAliases) else { continue }
            let headerRow = mapped.0
            let mapping = mapped.1
            var items: [ScoreRecord] = []
            for row in grid[(headerRow + 1)...] {
                guard looksLikeDataRow(row) else { continue }
                let course = cell(row, mapping["course"])
                if course.isEmpty { continue }
                items.append(ScoreRecord(course: course,
                                         score: cell(row, mapping["score"]),
                                         credit: cell(row, mapping["credit"]),
                                         gpa: cell(row, mapping["gpa"]),
                                         nature: cell(row, mapping["nature"]),
                                         teacher: cell(row, mapping["teacher"]),
                                         term: cell(row, mapping["term"]),
                                         code: cell(row, mapping["code"])))
            }
            if items.count > best.count { best = items }
        }
        return best
    }

    /// 先精确匹配，再按「长别名优先」的包含匹配（对齐 urp_bridge.py 的两轮策略）
    static func headerMap(_ grid: [[String]], aliases: [String: [String]]) -> (Int, [String: Int])? {
        for (index, row) in grid.prefix(6).enumerated() {
            let texts = row.map { $0.trimmingCharacters(in: .whitespaces) }
            if texts.allSatisfy({ $0.isEmpty }) { continue }

            var mapping: [String: Int] = [:]
            var used = Set<Int>()

            for (field, words) in aliases {
                for (col, text) in texts.enumerated() where !used.contains(col) {
                    if text.isEmpty { continue }
                    if words.contains(text) {
                        mapping[field] = col
                        used.insert(col)
                        break
                    }
                }
            }
            for (field, words) in aliases where mapping[field] == nil {
                for word in words.sorted(by: { $0.count > $1.count }) {
                    for (col, text) in texts.enumerated() where !used.contains(col) {
                        if text.isEmpty { continue }
                        if text.contains(word) {
                            mapping[field] = col
                            used.insert(col)
                            break
                        }
                    }
                    if mapping[field] != nil { break }
                }
            }
            if mapping.count >= max(2, aliases.count / 3) {
                return (index, mapping)
            }
        }
        return nil
    }

    static func cell(_ row: [String], _ index: Int?) -> String {
        guard let index, index >= 0, index < row.count else { return "" }
        return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func looksLikeDataRow(_ row: [String]) -> Bool {
        let joined = row.joined()
        if joined.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        if joined.allSatisfy({ $0.isNumber || $0 == " " }) { return false }
        let distinct = Set(row.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        if distinct.count <= 1, let only = distinct.first {
            if only.contains("暂无") || only == "——" || only == "--" || only == "-" { return false }
        }
        return true
    }
}
