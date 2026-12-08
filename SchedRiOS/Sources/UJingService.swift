import Foundation

// MARK: - 模型

struct UJingStore: Identifiable, Hashable {
    let id: String
    var name: String
    var distance: String
    var info: String
}

struct UJingDeviceTag: Identifiable, Hashable {
    let id: Int
    var name: String
    var total: Int
    var idle: Int
}

struct UJingProgram: Identifiable, Hashable {
    let id: Int
    var name: String
    var minutes: Int
    var price: Int
}

struct UJingRunning {
    var orderId: String
    var status: String
    var remark: String
    var remainMinutes: Int
    var deviceNo: String
    var storeName: String

    var empty: Bool { orderId.isEmpty && status.isEmpty }
}

struct UJingError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - 服务

final class UJingService {
    static let shared = UJingService()

    private let base = "https://phoenix.ujing.online/api/v1/"
    private let version = "2.4.14"
    private let weex = "1.1.68"

    static let subjectId = 38057

    private static let tokenKey = "ujing.token"
    private static let mobileKey = "ujing.mobile"

    static var token: String {
        get { UserDefaults.standard.string(forKey: tokenKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: tokenKey) }
    }

    static var mobile: String {
        get { UserDefaults.standard.string(forKey: mobileKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: mobileKey) }
    }

    static var ready: Bool { !token.isEmpty }

    static func logout() {
        UserDefaults.standard.removeObject(forKey: tokenKey)
    }

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    // MARK: 登录

    func sendCaptcha(mobile: String) async throws {
        let path = "v1/captcha?mobile=" + Self.esc(mobile) + "&type=1" +
            "&sessionId=AFS_SWITCH_OFF&token=AFS_SWITCH_OFF&sig=AFS_SWITCH_OFF"
        let result = try await call("GET", path, app: "ZA")
        guard result.code == 0 else { throw UJingError(message: result.message.isEmpty ? "验证码发送失败" : result.message) }
    }

    /// 返回 token
    func login(mobile: String, captcha: String) async throws -> String {
        let result = try await call("POST", "login", app: "ZA", body: ["mobile": mobile, "captcha": captcha])
        guard result.code == 0, let data = result.object else {
            throw UJingError(message: result.message.isEmpty ? "登录失败" : result.message)
        }
        let token = Self.string(data["token"])
        guard !token.isEmpty else { throw UJingError(message: "登录成功但没拿到 token") }
        UJingService.token = token
        UJingService.mobile = mobile
        return token
    }

    // MARK: 账户

    func balance() async throws -> (recharge: Int, gift: Int, channel: Int) {
        let result = try await call("GET", "bill/user/balance?serviceSubjectId=" + String(UJingService.subjectId), app: "BA")
        guard result.code == 0, let data = result.object else {
            throw UJingError(message: result.message.isEmpty ? "余额查询失败" : result.message)
        }
        return (Self.int(data["rechargeBalance"]), Self.int(data["giftBalance"]), Self.int(data["channelBalance"]))
    }

    // MARK: 门店

    func nearStores(lat: Double, lont: Double, keyword: String = "") async throws -> [UJingStore] {
        var path = "stores/near?lat=" + String(lat) + "&lont=" + String(lont) +
            "&page=1&size=20&scope=2000&mode=BA"
        if !keyword.isEmpty { path += "&keyword=" + Self.esc(keyword) }
        let result = try await call("GET", path, app: "BA")
        guard result.code == 0, let data = result.object,
              let list = data["storeList"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = Self.string(item["id"])
            guard !id.isEmpty else { return nil }
            let distance = Self.string(item["distance"])
            let info = (item["storeInfo"] as? [String])?.joined(separator: " · ") ?? ""
            let subject = Self.string((item["serviceSubject"] as? [String: Any])?["name"])
            return UJingStore(id: id,
                              name: Self.string(item["name"]),
                              distance: distance.isEmpty ? subject : distance,
                              info: info)
        }
    }

    func storeInfo(storeId: String) async throws -> [UJingDeviceTag] {
        let result = try await call("GET", "app/washer/store/info?storeId=" + Self.esc(storeId), app: "BA")
        guard result.code == 0, let data = result.object,
              let tags = data["deviceTags"] as? [[String: Any]] else { return [] }
        return tags.compactMap { item in
            let id = Self.int(item["deviceTypeId"])
            guard id > 0 else { return nil }
            return UJingDeviceTag(id: id,
                                  name: Self.string(item["deviceTypeName"]),
                                  total: Self.int(item["totalNum"]),
                                  idle: Self.int(item["idleNum"]))
        }
    }

    func programs(storeId: String, deviceTypeId: Int) async throws -> [UJingProgram] {
        let result = try await call("GET", "app/washer/devices/program/info?storeId=" + Self.esc(storeId) +
                                    "&deviceTypeId=" + String(deviceTypeId), app: "BA")
        guard result.code == 0, let data = result.object,
              let list = data["deviceWashModel"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let id = Self.int(item["workModelId"])
            guard id > 0 else { return nil }
            return UJingProgram(id: id,
                                name: Self.string(item["workModelName"]),
                                minutes: Self.int(item["time"]),
                                price: Self.int(item["basePrice"]))
        }
    }

    // MARK: 订单

    func createOrder(storeId: String, deviceTypeId: Int, programId: Int) async throws -> String {
        var body: [String: Any] = [
            "type": 1,
            "deviceTypeId": deviceTypeId,
            "deviceId": "",
            "deviceWashModelId": programId,
            "storeId": storeId
        ]
        body["selfCleanId"] = 0
        let result = try await call("POST", "orders/create", app: "BA", body: body)
        guard result.code == 0, let data = result.object else {
            throw UJingError(message: result.message.isEmpty ? "下单失败" : result.message)
        }
        var orderId = Self.string(data["orderId"])
        if orderId.isEmpty { orderId = Self.string(data["id"]) }
        guard !orderId.isEmpty else { throw UJingError(message: "下单成功但没返回订单号") }
        return orderId
    }

    func running() async throws -> UJingRunning {
        let result = try await call("GET", "home/order/lastRunning", app: "BA")
        guard result.code == 0, let data = result.object else {
            return UJingRunning(orderId: "", status: "", remark: "", remainMinutes: 0, deviceNo: "", storeName: "")
        }
        return UJingRunning(orderId: Self.string(data["orderId"]),
                            status: Self.string(data["status"]),
                            remark: Self.string(data["statusRemark"]),
                            remainMinutes: Self.int(data["remainTime"]),
                            deviceNo: Self.string(data["deviceNo"]),
                            storeName: Self.string(data["storeName"]))
    }

    func cancel(orderId: String) async throws {
        let result = try await call("POST", "orders/" + Self.esc(orderId) + "/cancel", app: "BA",
                                    body: ["orderId": orderId])
        guard result.code == 0 else {
            throw UJingError(message: result.message.isEmpty ? "取消失败" : result.message)
        }
    }

    // MARK: 底层

    private func call(_ method: String, _ path: String, app: String,
                      h5: Bool = false, body: [String: Any]? = nil) async throws -> UJingResult {
        let full = base + (h5 ? "CA/" : "") + path
        guard let url = URL(string: full) else { throw UJingError(message: "请求地址异常") }
        var request = URLRequest(url: url)
        request.httpMethod = method

        request.setValue(app, forHTTPHeaderField: "x-app-code")
        request.setValue(version, forHTTPHeaderField: "x-app-version")
        if h5 {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        } else {
            request.setValue("HUAWEI", forHTTPHeaderField: "x-mobile-brand")
            request.setValue("HBN-AL00", forHTTPHeaderField: "x-mobile-model")
            request.setValue("", forHTTPHeaderField: "x-mobile-id")
            request.setValue(weex, forHTTPHeaderField: "weex-version")
            request.setValue("identity", forHTTPHeaderField: "accept-encoding")
            request.setValue("okhttp/4.3.1", forHTTPHeaderField: "User-Agent")
        }
        let token = UJingService.token
        if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }

        if method == "POST" {
            let payload = body ?? [:]
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            }
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UJingError(message: "网络异常：" + error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if data.isEmpty {
            if (200...299).contains(status) { return UJingResult(code: 0, message: "", data: nil) }
            throw UJingError(message: "服务返回为空（HTTP " + String(status) + "）")
        }
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return UJingResult(code: Self.int(object["code"]),
                               message: Self.string(object["message"]),
                               data: object["data"])
        }
        if (200...299).contains(status) {
            let text = String(decoding: data, as: UTF8.self)
            return UJingResult(code: 0, message: String(text.prefix(120)), data: nil)
        }
        throw UJingError(message: "服务返回格式异常（HTTP " + String(status) + "）")
    }

    // MARK: 小工具

    static func esc(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
    }

    static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    static func int(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) ?? Int(Double(text) ?? 0) }
        return 0
    }
}

struct UJingResult {
    let code: Int
    let message: String
    let data: Any?

    var ok: Bool { code == 0 }

    var object: [String: Any]? { data as? [String: Any] }
}
