import Foundation

// MARK: - 模型

struct PowerNode: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var value: String
}

struct PowerMeter: Hashable {
    var battery: String
    var deviceName: String
    var deviceCode: String
    var roomId: String
}

enum PowerError: LocalizedError {
    case auth(String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case .auth(let text): return text.isEmpty ? "登录已失效，请重新登录电费账号" : text
        case .message(let text): return text
        }
    }
}

// MARK: - 慧新E校缴费平台

/// 复刻 Android 端 PowerApi.kt：
/// 密码要先用键盘映射表替换数字再拼 `$1$uuid`；业务接口鉴权头是 `synjones-auth`。
final class PowerService {
    static let shared = PowerService()

    private let base = URL(string: "http://wxykt.tiangong.edu.cn")!
    private let client = "Basic bW9iaWxlX3NlcnZpY2VfcGxhdGZvcm06bW9iaWxlX3NlcnZpY2VfcGxhdGZvcm1fc2VjcmV0"
    private let feeItem = "468"

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 28
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: config)
    }()

    // MARK: 登录

    func login(sno: String, password: String) async throws -> String {
        let (keys, uuid) = try await keyboard()
        var mapped = ""
        for char in password {
            if let digit = char.wholeNumberValue, (0...9).contains(digit), digit < keys.count {
                mapped.append(keys[digit])
            } else {
                mapped.append(char)
            }
        }

        var request = URLRequest(url: base.appendingPathComponent("berserker-auth/oauth/token"))
        request.httpMethod = "POST"
        request.setValue(client, forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncoded([
            ("username", sno),
            ("password", mapped + "$1$" + uuid),
            ("grant_type", "password"),
            ("scope", "all"),
            ("loginFrom", "h5"),
            ("logintype", "snoNew"),
            ("device_token", "h5"),
            ("synAccessSource", "h5")
        ])

        let data = try await send(request)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PowerError.message("登录返回异常：" + Self.peek(data))
        }
        let token = (root["access_token"] as? String) ?? ""
        if token.isEmpty {
            let msg = (root["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (root["msg"] as? String)
                ?? "登录失败：" + Self.peek(data)
            throw PowerError.message(msg)
        }
        return token
    }

    /// 键位映射表（numberKeyboard）与会话 uuid
    private func keyboard() async throws -> ([Character], String) {
        var components = URLComponents(url: base.appendingPathComponent("berserker-secure/keyboard"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "type", value: "Standard"),
            URLQueryItem(name: "order", value: "0"),
            URLQueryItem(name: "synAccessSource", value: "h5")
        ]
        guard let url = components?.url else { throw PowerError.message("键盘接口地址异常") }
        let data = try await send(URLRequest(url: url), acceptJSON: true)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = root["data"] as? [String: Any] else {
            throw PowerError.message("键盘接口没有 data：" + Self.peek(data))
        }
        let keys = (info["numberKeyboard"] as? String) ?? ""
        let uuid = (info["uuid"] as? String) ?? ""
        guard keys.count >= 10, !uuid.isEmpty else {
            throw PowerError.message("键盘数据不完整（keys=\(keys.count)）")
        }
        return (Array(keys), uuid)
    }

    // MARK: 四层节点

    func campuses(token: String) async throws -> [PowerNode] {
        try await nodes(token: token, params: [("type", "select"), ("level", "0")])
    }

    func buildings(token: String, campus: String) async throws -> [PowerNode] {
        try await nodes(token: token, params: [("type", "select"), ("level", "1"), ("campus", campus)])
    }

    func floors(token: String, campus: String, building: String) async throws -> [PowerNode] {
        try await nodes(token: token, params: [
            ("type", "select"), ("level", "2"),
            ("campus", campus), ("building", building)
        ])
    }

    func rooms(token: String, campus: String, building: String, floor: String) async throws -> [PowerNode] {
        try await nodes(token: token, params: [
            ("type", "select"), ("level", "3"),
            ("campus", campus), ("building", building), ("floor", floor)
        ])
    }

    /// 读表：room 必须传列表里的 value（如 7772），不是房间号文本
    func meter(token: String, campus: String, building: String,
               floor: String, room: String) async throws -> PowerMeter {
        let json = try await third(token: token, params: [
            ("type", "IEC"), ("level", "4"),
            ("campus", campus), ("building", building),
            ("floor", floor), ("room", room)
        ])
        let code = (json["code"] as? Int) ?? Int((json["code"] as? String) ?? "0") ?? 0
        guard code == 200 else {
            let msg = (json["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (json["msg"] as? String)
                ?? "查询失败（\(code)）"
            if code == 401 { throw PowerError.auth(msg) }
            throw PowerError.message(msg)
        }
        let map = json["map"] as? [String: Any] ?? [:]
        let show = map["showData"] as? [String: Any] ?? [:]
        let data = map["data"] as? [String: Any] ?? [:]
        return PowerMeter(battery: (show["剩余电量"] as? String) ?? "—",
                          deviceName: (show["设备名称"] as? String) ?? "",
                          deviceCode: (show["设备编号"] as? String) ?? ((data["deviceCode"] as? String) ?? ""),
                          roomId: (data["roomId"] as? String) ?? room)
    }

    // MARK: 底层

    private func third(token: String, params: [(String, String)]) async throws -> [String: Any] {
        var request = URLRequest(url: base.appendingPathComponent("charge/feeitem/getThirdData"))
        request.httpMethod = "POST"
        request.setValue("bearer " + token, forHTTPHeaderField: "synjones-auth")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncoded([("feeitemid", feeItem)] + params)

        let data = try await send(request)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PowerError.message("接口返回异常：" + Self.peek(data))
        }
        return root
    }

    private func nodes(token: String, params: [(String, String)]) async throws -> [PowerNode] {
        let json = try await third(token: token, params: params)
        guard let map = json["map"] as? [String: Any],
              let list = map["data"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let name = (item["name"] as? String) ?? ""
            let value = (item["value"] as? String) ?? ""
            guard !name.isEmpty || !value.isEmpty else { return nil }
            return PowerNode(name: name, value: value)
        }
    }

    private func send(_ request: URLRequest, acceptJSON: Bool = true) async throws -> Data {
        var mutable = request
        mutable.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        if acceptJSON { mutable.setValue("application/json", forHTTPHeaderField: "Accept") }
        do {
            let (data, response) = try await session.data(for: mutable)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let text = String(decoding: data, as: UTF8.self)
                let msg = Self.message(from: data) ?? "HTTP \(http.statusCode)"
                if http.statusCode == 401 { throw PowerError.auth(msg) }
                throw PowerError.message(msg + (text.isEmpty ? "" : "：" + String(text.prefix(80))))
            }
            return data
        } catch let error as PowerError {
            throw error
        } catch {
            throw PowerError.message("网络异常：\(error.localizedDescription)")
        }
    }

    private static func message(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let text = root["message"] as? String, !text.isEmpty { return text }
        if let text = root["msg"] as? String, !text.isEmpty { return text }
        return nil
    }

    private static func peek(_ data: Data) -> String {
        String(String(decoding: data, as: UTF8.self).prefix(120))
    }

    private static func formEncoded(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let text = fields.map { pair -> String in
            let value = pair.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return pair.0 + "=" + value
        }.joined(separator: "&")
        return Data(text.utf8)
    }
}

// MARK: - 电费账号记忆

enum PowerSecretStore {
    private static let tokenKey = "com.lggggggbc.schedr.power.token"
    private static let accountKey = "com.lggggggbc.schedr.power.sno"
    private static let passwordKey = "com.lggggggbc.schedr.power.password"

    static func save(token: String) { save(token, key: tokenKey) }
    static var token: String { read(key: tokenKey) }
    static func clearToken() { save("", key: tokenKey) }

    static func save(sno: String) { save(sno, key: accountKey) }
    static var sno: String { read(key: accountKey) }

    static func save(password: String) { save(password, key: passwordKey) }
    static var password: String { read(key: passwordKey) }

    static func clearAll() {
        save("", key: tokenKey)
        save("", key: accountKey)
        save("", key: passwordKey)
    }

    private static func save(_ value: String, key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: key
        ]
        SecItemDelete(query as CFDictionary)
        guard let data = value.data(using: .utf8) else { return }
        var attributes = query
        attributes[kSecValueData as String] = data
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func read(key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
