import Foundation
import CryptoKit

// MARK: - 模型

struct SeatRoomInfo: Identifiable, Hashable {
    let id: String
    var name: String
    var openText: String
    var capacity: Int
}

struct SeatSlot: Identifiable, Hashable {
    let id: String
    var start: String
    var end: String
    var freeSeats: Int
    var paused: Bool

    var unavailable: Bool { freeSeats <= 0 || paused }
}

struct SeatPlan {
    var slots: [SeatSlot]
    var capacity: Int
    var startSeatNum: Int
    var reserves: [Int: [(Int64, Int64)]]
    var disabled: Set<Int>

    static let empty = SeatPlan(slots: [], capacity: 0, startSeatNum: 1, reserves: [:], disabled: [])

    func isBusy(seat: Int, startMs: Int64, endMs: Int64) -> Bool {
        guard let list = reserves[seat] else { return false }
        return list.contains { $0.0 < endMs && $0.1 > startMs }
    }
}

// MARK: - 座位预约配置

enum SeatConfig {
    private static let seatKey = "seat.seatId"
    private static let fidKey = "seat.fidEnc"

    static var seatId: String {
        get { UserDefaults.standard.string(forKey: seatKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: seatKey) }
    }

    static var fidEnc: String {
        get { UserDefaults.standard.string(forKey: fidKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: fidKey) }
    }

    static var ready: Bool { !seatId.isEmpty }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: seatKey)
        UserDefaults.standard.removeObject(forKey: fidKey)
    }

    /// 从「学习通里复制出来的预约链接」里抠 seatId / fidEnc
    static func parse(_ link: String) -> Bool {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var seat = XueiService.param(trimmed, "seatId") ?? ""
        let fid = XueiService.param(trimmed, "fidEnc") ?? XueiService.param(trimmed, "deptIdEnc") ?? ""
        if seat.isEmpty {
            if trimmed.allSatisfy({ $0.isNumber }) { seat = trimmed }
        }
        guard !seat.isEmpty else { return false }
        seatId = seat
        if !fid.isEmpty { fidEnc = fid }
        return true
    }
}

// MARK: - 座位预约

final class SeatService {
    static let shared = SeatService()

    private let base = "https://reserve.chaoxing.com"
    private let office = "https://office.chaoxing.com"
    private let userAgent = "Mozilla/5.0 (Linux; Android 14; Pixel 7 Build/UQ1A; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/124.0.0.0 Mobile Safari/537.36"

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 28
        return URLSession(configuration: config)
    }()

    private var lastSaltPage = ""

    // MARK: 只读

    func rooms(day: String) async throws -> [SeatRoomInfo] {
        let url = base + "/data/apps/seatengine/room/list?cpage=1&pageSize=100" +
            "&firstLevelName=&secondLevelName=&thirdLevelName=&day=" + day +
            "&deptIdEnc=" + SeatConfig.fidEnc + "&seatId=" + SeatConfig.seatId
        let text = try await get(url)
        guard let root = json(text),
              let data = root["data"] as? [String: Any],
              let list = data["seatRoomList"] as? [[String: Any]] else { return [] }

        let weekdayKey = Self.weekKey(day)
        return list.compactMap { item in
            let id = Self.string(item["id"])
            guard !id.isEmpty else { return nil }
            let name = ["firstLevelName", "secondLevelName", "thirdLevelName"]
                .compactMap { Self.string(item[$0]) }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            let special = item["seatEngineSpecialTime"] as? [String: Any]
            let start = Self.string(special?[weekdayKey + "StartTime"])
            let end = Self.string(special?[weekdayKey + "EndTime"])
            return SeatRoomInfo(id: id,
                                name: name.isEmpty ? "区域 " + id : name,
                                openText: (start.isEmpty || end.isEmpty) ? "" : start + "-" + end,
                                capacity: Self.int(item["capacity"]))
        }
    }

    func plan(roomId: String, day: String) async throws -> SeatPlan {
        let text = try await post(base + "/data/apps/seatengine/room/info",
                                  form: ["id": roomId, "toDay": day, "queryReserve": "true"],
                                  referer: selectURL(roomId: roomId, day: day))
        guard let root = json(text), let data = root["data"] as? [String: Any] else { return .empty }

        let room = data["seatRoom"] as? [String: Any]
        let config = data["seatConfig"] as? [String: Any]
        let rawUnit = Self.int(config?["timeUnit"])
        let unit = rawUnit > 0 ? rawUnit : 30
        let allowNow = Self.int(config?["allowReserveNow"])
        let capacity = Self.int(room?["capacity"])
        let startSeat = max(Self.int(room?["startSeatNum"]), 1)

        var reserves: [Int: [(Int64, Int64)]] = [:]
        if let map = data["groupedReservesMap"] as? [String: Any] {
            for (key, value) in map {
                guard let seat = Int(key.trimmingCharacters(in: .whitespaces)) else { continue }
                guard let rows = value as? [[String: Any]] else { continue }
                var list: [(Int64, Int64)] = []
                for row in rows {
                    if let start = Self.int64(row["startTime"]), let end = Self.int64(row["endTime"]) {
                        list.append((start, end))
                    }
                }
                if !list.isEmpty { reserves[seat] = list }
            }
        }

        var disabled = Set<Int>()
        if let attributes = data["seatAttributes"] as? [[String: Any]] {
            for item in attributes {
                let seat = Self.int(item["seatNum"])
                let reservable = item["isReserve"] == nil ? 1 : Self.int(item["isReserve"])
                if reservable == 0 { disabled.insert(seat) }
            }
        }

        let key = Self.weekKey(day)
        let special = room?["seatEngineSpecialTime"] as? [String: Any]
        var startText = Self.string(special?[key + "StartTime"])
        var endText = Self.string(special?[key + "EndTime"])
        if startText.count < 5 || endText.count < 5 {
            startText = Self.string(room?["visitStartTime"])
            endText = Self.string(room?["visitEndTime"])
        }
        guard startText.count >= 5, endText.count >= 5 else { return .empty }

        var pauses: [(Int, Int)] = []
        func pauseRange(_ object: [String: Any]?) -> [(Int, Int)] {
            guard let array = object?[key + "PauseTimes"] as? [[String: Any]] else { return [] }
            return array.compactMap { item in
                let start = Self.string(item["startTime"])
                let end = Self.string(item["endTime"])
                guard start.count >= 5, end.count >= 5 else { return nil }
                return (Self.minutes(start), Self.minutes(end))
            }
        }
        pauses = pauseRange(special)
        if pauses.isEmpty { pauses = pauseRange(config?["commonTimeConfig"] as? [String: Any]) }

        var nowMinutes = -1
        if let serverNow = Self.int64(data["serverNow"]) {
            nowMinutes = Self.minutesOfDay(epochMs: serverNow, day: day)
        }

        var slots: [SeatSlot] = []
        let openStart = Self.minutes(startText)
        let openEnd = Self.minutes(endText)
        var cursor = openStart
        while cursor + unit <= openEnd {
            let a = Self.clock(cursor)
            let b = Self.clock(cursor + unit)
            let past: Bool
            if nowMinutes < 0 {
                past = false
            } else if allowNow <= 1 {
                past = cursor + unit <= nowMinutes
            } else {
                past = cursor <= nowMinutes
            }
            if !past {
                let startMs = Self.msAt(day: day, minutes: cursor)
                let endMs = Self.msAt(day: day, minutes: cursor + unit)
                var busy = 0
                for (seat, list) in reserves where !disabled.contains(seat) {
                    if list.contains(where: { $0.0 < endMs && $0.1 > startMs }) { busy += 1 }
                }
                let paused = pauses.contains { cursor < $0.1 && cursor + unit > $0.0 }
                let usable = max(capacity - disabled.count, 0)
                slots.append(SeatSlot(id: a + b, start: a, end: b,
                                      freeSeats: max(usable - busy, 0), paused: paused))
            }
            cursor += unit
        }
        return SeatPlan(slots: slots, capacity: capacity, startSeatNum: startSeat,
                        reserves: reserves, disabled: disabled)
    }

    // MARK: 预约

    @discardableResult
    func prepare(roomId: String, day: String) async throws -> String {
        _ = try? await post(base + "/data/apps/seatengine/room/info",
                            form: ["id": roomId, "toDay": day, "queryReserve": "true"],
                            referer: selectURL(roomId: roomId, day: day))
        _ = try? await post(base + "/data/apps/seat/captcha/type",
                            form: ["appType": "2", "appId": SeatConfig.seatId],
                            referer: base + "/front/apps/seatengine/select?seatId=" + SeatConfig.seatId)
        _ = try? await post(office + "/data/apps/seat/risk/check/config",
                            form: ["appType": "2", "appId": SeatConfig.seatId],
                            referer: selectURL(roomId: roomId, day: day))
        return try await salt(roomId: roomId, day: day)
    }

    private func salt(roomId: String, day: String, seatNum: String = "") async throws -> String {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        var candidates = [
            base + "/front/apps/seatengine/select?id=" + roomId + "&day=" + day +
                "&backLevel=1&seatId=" + SeatConfig.seatId + "&fidEnc=" + SeatConfig.fidEnc +
                "&wfwEngineEnc=&_t=" + String(stamp),
            base + "/front/apps/seatengine/select?id=" + roomId + "&day=" + day +
                "&backLevel=1&seatId=" + SeatConfig.seatId + "&_t=" + String(stamp)
        ]
        if !seatNum.isEmpty {
            candidates.append(base + "/front/apps/seatengine/select?id=" + roomId + "&day=" + day +
                              "&seatNum=" + seatNum + "&backLevel=1&seatId=" + SeatConfig.seatId +
                              "&_t=" + String(stamp))
        }
        var reason = ""
        for url in candidates {
            guard let html = try? await get(url) else { continue }
            if let value = Self.firstGroup("id=\"submit_enc\"[^>]*value=\"([^\"]*)\"", in: html), !value.isEmpty {
                lastSaltPage = url
                return value
            }
            if reason.isEmpty,
               let message = Self.firstGroup("data-msg=\"([^\"]*)\"", in: html), !message.isEmpty {
                reason = message
            }
        }
        throw XueiError.message(reason.isEmpty ? "选座页打不开（拿不到 submit_enc，多半是登录态失效）" : reason)
    }

    private func selectURL(roomId: String, day: String) -> String {
        base + "/front/apps/seatengine/select?id=" + roomId + "&day=" + day + "&seatId=" + SeatConfig.seatId
    }

    /// 复刻 submitVerify：所有 [k=v] 按 key 排序拼接，盐放最末尾，最后取 md5
    static func sign(salt: String, params: [String: String]) -> String {
        var text = ""
        for (key, value) in params.sorted(by: { $0.key < $1.key }) {
            text += "[" + key + "=" + value + "]"
        }
        text += "[" + salt + "]"
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func submit(roomId: String, day: String, start: String, end: String,
                seatNum: String, salt initialSalt: String?) async throws -> String {
        let referer = lastSaltPage.isEmpty ? selectURL(roomId: roomId, day: day) : lastSaltPage
        var lastMessage = ""
        for attempt in 0..<2 {
            var usable = initialSalt ?? ""
            if attempt == 1 || usable.isEmpty {
                usable = try await salt(roomId: roomId, day: day, seatNum: seatNum)
            }
            var params = [
                "roomId": roomId,
                "day": day,
                "startTime": start,
                "endTime": end,
                "seatNum": seatNum,
                "captcha": "",
                "wyToken": "",
                "wfwEngineEnc": ""
            ]
            params["enc"] = Self.sign(salt: usable, params: params)

            let text = try await post(base + "/data/apps/seatengine/submit", form: params, referer: referer)
            guard let root = json(text) else {
                lastMessage = String(text.prefix(200))
                continue
            }
            let ok = (root["success"] as? Bool) ?? (Self.string(root["success"]) == "true")
            if ok { return "预约成功" }
            lastMessage = Self.string(root["msg"])
            if lastMessage.isEmpty { lastMessage = String(text.prefix(200)) }
            if !lastMessage.contains("303") && !lastMessage.contains("超时") {
                return lastMessage
            }
            if attempt == 1 {
                return "这个时段现在约不了：通常要 22:00 之后才放次日号源"
            }
        }
        return lastMessage.isEmpty ? "预约失败" : lastMessage
    }

    func myReserves() async throws -> [[String: Any]] {
        let url = base + "/data/apps/seatengine/my/reserve?cpage=1&pageSize=20&type=-1&seatId=" +
            SeatConfig.seatId + "&seatIdEnc=&showQrCode=1"
        let text = try await get(url)
        guard let root = json(text), let data = root["data"] as? [String: Any] else { return [] }
        return (data["myReserveList"] as? [[String: Any]]) ?? (data["reserveList"] as? [[String: Any]]) ?? []
    }

    // MARK: HTTP

    private func get(_ url: String, referer: String? = nil) async throws -> String {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(referer ?? base + "/", forHTTPHeaderField: "Referer")
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        return try await send(request)
    }

    private func post(_ url: String, form: [String: String], referer: String) async throws -> String {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue("https://reserve.chaoxing.com", forHTTPHeaderField: "Origin")
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        request.httpBody = Self.formEncoded(form)
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> String {
        do {
            let (data, response) = try await session.data(for: request)
            absorb(response)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw XueiError.message("HTTP " + String(http.statusCode))
            }
            return String(decoding: data, as: UTF8.self)
        } catch let error as XueiError {
            throw error
        } catch {
            throw XueiError.message("网络异常：" + error.localizedDescription)
        }
    }

    // MARK: Cookie

    private var jar: [String: String] {
        UserDefaults.standard.dictionary(forKey: "xuei.cookies") as? [String: String] ?? [:]
    }

    private var cookieHeader: String {
        jar.map { $0.key + "=" + $0.value }.joined(separator: "; ")
    }

    private func absorb(_ response: URLResponse) {
        guard let http = response as? HTTPURLResponse, let url = http.url else { return }
        var jar = self.jar
        let fields = http.allHeaderFields.reduce(into: [String: String]()) { result, pair in
            if let key = pair.key as? String, let value = pair.value as? String {
                result[key] = value
            }
        }
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url) {
            jar[cookie.name] = cookie.value
        }
        UserDefaults.standard.set(jar, forKey: "xuei.cookies")
    }

    // MARK: 小工具

    private func json(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func formEncoded(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let text = fields.map { pair -> String in
            let value = pair.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return pair.key + "=" + value
        }.joined(separator: "&")
        return Data(text.utf8)
    }

    static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    static func int(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) ?? 0 }
        return 0
    }

    static func int64(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let text = value as? String { return Int64(text) }
        return nil
    }

    static func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[valueRange])
    }

    static func weekKey(_ day: String) -> String {
        let keys = ["mon", "tues", "wed", "thur", "fri", "sat", "sun"]
        guard let date = dayDate(day) else { return "mon" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let index = calendar.component(.weekday, from: date) - 2
        return keys[max(0, min(index, 6))]
    }

    static func dayDate(_ day: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return formatter.date(from: day)
    }

    static func minutes(_ text: String) -> Int {
        guard text.count >= 5 else { return 0 }
        let parts = text.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return 0 }
        return hour * 60 + minute
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
    }

    static func msAt(day: String, minutes: Int) -> Int64 {
        guard let date = dayDate(day) else { return Int64(minutes) * 60_000 }
        return Int64(date.timeIntervalSince1970) * 1000 + Int64(minutes) * 60_000
    }

    static func minutesOfDay(epochMs: Int64, day: String) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let stamp = Date(timeIntervalSince1970: Double(epochMs) / 1000)
        guard let target = dayDate(day), calendar.isDate(stamp, inSameDayAs: target) else { return -1 }
        let hour = calendar.component(.hour, from: stamp)
        let minute = calendar.component(.minute, from: stamp)
        return hour * 60 + minute
    }
}
