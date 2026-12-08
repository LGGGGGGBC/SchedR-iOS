import Foundation
import UIKit
import Vision

// MARK: - 模型

struct RyllParcel: Identifiable, Hashable {
    let id: String
    var station: String
    var address: String
    var pickupCode: String
    var summary: String
    var picked: Bool
}

struct RyllTrack: Identifiable, Hashable {
    var id: String { time + text }
    var time: String
    var name: String
    var text: String
}

struct RyllDetail {
    var statusName: String
    var station: String
    var pickupCode: String
    var tracks: [RyllTrack]
}

// MARK: - 服务（如意邻里 / 圆通妈妈驿站）

final class RyllService {
    static let shared = RyllService()

    private let base = "https://mec.yto.net.cn"
    private let station = "https://yizhan.mamayz.com:49197/opYZAppPackage/"

    private static let tokenKey = "ryll.token"
    private static let mobileKey = "ryll.mobile"
    private static let pinKey = "ryll.pin"

    static var token: String {
        get { UserDefaults.standard.string(forKey: tokenKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: tokenKey) }
    }

    static var mobile: String {
        get { UserDefaults.standard.string(forKey: mobileKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: mobileKey) }
    }

    static var pin: String {
        get { UserDefaults.standard.string(forKey: pinKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: pinKey) }
    }

    static var ready: Bool { !token.isEmpty }

    static func logout() {
        UserDefaults.standard.removeObject(forKey: tokenKey)
    }

    private var pendingRand = ""

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    // MARK: 登录

    /// 返回图形验证码图片（PNG）
    func vcode() async throws -> UIImage {
        let env = try await call("GET", base + "/api/user/vcode")
        var obj = env
        if let data = env["data"] as? [String: Any], !data.isEmpty { obj = data }
        let img = Self.string(obj["base64Img"])
        pendingRand = Self.string(obj["randValue"])
        guard !img.isEmpty, !pendingRand.isEmpty else {
            throw UJingError(message: "图形验证码获取失败")
        }
        guard let imageData = Self.imageData(from: img), let image = UIImage(data: imageData) else {
            throw UJingError(message: "图形验证码解析失败")
        }
        return image
    }

    func sendSms(phone: String, code: String) async throws {
        guard phone.count == 11 else { throw UJingError(message: "手机号得是 11 位") }
        guard !code.isEmpty else { throw UJingError(message: "请输入图形验证码") }
        guard !pendingRand.isEmpty else { throw UJingError(message: "请先获取图形验证码") }
        let path = base + "/api/loginsendsms?randValue=" + Self.esc(pendingRand) +
            "&code=" + Self.esc(code) + "&username=" + Self.esc(phone)
        let env = try await call("POST", path)
        try Self.assertOK(env)
    }

    func login(phone: String, smsCode: String) async throws {
        let path = base + "/api/user/login?username=" + Self.esc(phone) +
            "&flag=2&smsCode=" + Self.esc(smsCode)
        let env = try await call("POST", path)
        var token = ""
        if let data = env["data"] as? [String: Any] { token = Self.string(data["token"]) }
        if token.isEmpty, let data = env["data"] as? String { token = data }
        if token.isEmpty { token = Self.string(env["token"]) }
        guard !token.isEmpty else {
            try Self.assertOK(env)
            throw UJingError(message: "登录成功但没拿到凭证")
        }
        RyllService.token = token
        RyllService.mobile = phone
        pendingRand = ""
        if let pin = try? await fetchPin(), !pin.isEmpty {
            RyllService.pin = pin
        }
    }

    /// 静态身份码（Code128 图 → Vision 解码）
    func fetchPin() async throws -> String {
        let env = try await call("GET", base + "/api/user/getPinCode", token: RyllService.token)
        let url = Self.string(env["data"])
        guard url.hasPrefix("data:image"), let data = Self.imageData(from: url),
              let image = UIImage(data: data), let cg = image.cgImage else {
            throw UJingError(message: "身份码获取失败")
        }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.code128]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([request])
        if let payload = request.results?.compactMap({ $0.payloadStringValue }).first, !payload.isEmpty {
            return payload
        }
        throw UJingError(message: "身份码图片没解出来")
    }

    // MARK: 包裹

    func parcels() async throws -> [RyllParcel] {
        var items: [String: RyllParcel] = [:]
        if let env = try? await call("POST", station + "rypackage/waitAllOrderList",
                                    body: ["flag": 1], token: RyllService.token) {
            absorb(env["data"] as? [String: Any], key: "waitTakeOrderResponseList", picked: false, into: &items)
        }
        if let env = try? await call("POST", station + "rypackage/queryCabinetByPhone",
                                    body: [:], token: RyllService.token) {
            let data = env["data"] as? [String: Any]
            absorb(data, key: "waitTakeOrderResponseList", picked: false, into: &items)
            absorb(data, key: "takeOrderResponseList", picked: true, into: &items)
        }
        let list = items.values.sorted { !$0.picked && $1.picked }
        if list.isEmpty { throw UJingError(message: "没拉到包裹，登录态可能失效了") }
        return list
    }

    private func absorb(_ data: [String: Any]?, key: String, picked: Bool, into items: inout [String: RyllParcel]) {
        guard let list = data?[key] as? [[String: Any]] else { return }
        for node in list {
            let packages = (node["orderList"] as? [[String: Any]]) ?? [node]
            for pkg in packages {
                var no = ""
                for field in ["waybillNo", "mailNo", "wayBillCode", "expressNo", "orderNo"] {
                    no = Self.string(pkg[field])
                    if !no.isEmpty { break }
                }
                guard !no.isEmpty else { continue }
                var stationName = ""
                for field in ["stationName", "stationTitle", "station"] {
                    stationName = Self.string(pkg[field])
                    if !stationName.isEmpty { break }
                }
                if stationName.isEmpty { stationName = Self.string(node["stationName"]) }
                var code = ""
                for field in ["pickupCode", "takeCode", "pickCode"] {
                    code = Self.string(pkg[field])
                    if !code.isEmpty { break }
                }
                var summary = ""
                for field in ["productName", "goodsName", "remark"] {
                    summary = Self.string(pkg[field])
                    if !summary.isEmpty { break }
                }
                items[no] = RyllParcel(id: no,
                                       station: stationName,
                                       address: Self.string(pkg["stationAddress"] ?? pkg["address"]),
                                       pickupCode: code,
                                       summary: summary,
                                       picked: picked)
            }
        }
    }

    func detail(waybillNo: String) async throws -> RyllDetail? {
        let env = try await call("GET", base + "/api/order/orderDetailByWayBillNo?wayBillNo=" +
                                 Self.esc(waybillNo.uppercased()), token: RyllService.token)
        guard let info = env["baseOrderInfo"] as? [String: Any] else { return nil }
        var tracks: [RyllTrack] = []
        if let responses = env["waybillInfoResultResponses"] as? [[String: Any]],
           let first = responses.first {
            var process: [[String: Any]] = []
            if let array = first["waybillProcessInfo"] as? [[String: Any]] {
                process = array
            } else if let inner = first["waybillProcessInfo"] as? [String: Any],
                      let array = inner["waybillProcessInfo"] as? [[String: Any]] {
                process = array
            }
            tracks = process.map { item in
                var text = Self.string(item["description"])
                if text.isEmpty { text = Self.string(item["orderInfo"]) }
                let org = Self.string(item["opOrgName"])
                return RyllTrack(time: Self.string(item["opTime"]),
                                 name: Self.string(item["opName"]),
                                 text: org.isEmpty ? text : text + " · " + org)
            }
        }
        let recieve = (env["recieveOrderDetailResponse"] as? [String: Any])?["value"] as? [String: Any]
        let oc = env["ocOrderDetailResponse"] as? [String: Any]
        var code = Self.string(info["pickCode"])
        if code.isEmpty { code = Self.string(info["pickupCode"]) }
        if code.isEmpty { code = Self.string(recieve?["stationCode"]) }
        if code.isEmpty { code = Self.string(oc?["stationCode"]) }

        var stationName = ""
        for src in [recieve, oc, info] {
            guard let src else { continue }
            for field in ["stationName", "siteName", "pointName", "networkName", "stationTitle"] {
                stationName = Self.string(src[field])
                if !stationName.isEmpty { break }
            }
            if !stationName.isEmpty { break }
        }
        return RyllDetail(statusName: Self.string(info["statusName"]),
                          station: stationName,
                          pickupCode: code,
                          tracks: tracks)
    }

    /// 手机后四位验证 → 验证态绑在会话上，随后详情才出取件码
    func verifyTail(waybillNo: String, lastFour: String) async throws -> Bool {
        var env = try await call("POST", base + "/api/order/mobileCheck",
                                 body: ["lastFourMobile": lastFour, "waybillNo": waybillNo.uppercased()],
                                 token: RyllService.token, rawBool: true)
        if let value = env["data"] as? Bool { return value }
        let text = Self.string(env["data"]).lowercased()
        env.removeAll()
        return text == "true"
    }

    // MARK: 底层

    private func call(_ method: String, _ url: String, body: [String: Any]? = nil,
                      token: String? = nil, rawBool: Bool = false) async throws -> [String: Any] {
        guard let target = URL(string: url) else { throw UJingError(message: "请求地址异常") }
        var request = URLRequest(url: target)
        request.httpMethod = method
        request.setValue("TB_WX_APPLET", forHTTPHeaderField: "source")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        let jwt = token ?? RyllService.token
        if !jwt.isEmpty { request.setValue(jwt, forHTTPHeaderField: "jwt-token") }
        if method == "POST" {
            if let body {
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            } else {
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                request.httpBody = Data()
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
        if status == 401 { throw UJingError(message: "登录态失效，重新登录一下") }
        let text = String(decoding: data, as: UTF8.self)
        if rawBool {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "true" || trimmed == "false" {
                return ["data": trimmed == "true"]
            }
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UJingError(message: "服务返回异常（HTTP " + String(status) + "）")
        }
        return object
    }

    /// 业务失败判定：有 data 算成功；否则看 status/code/msg
    static func assertOK(_ env: [String: Any]) throws {
        if let data = env["data"], !(data is NSNull) { return }
        if let status = env["status"] as? NSNumber, status.intValue != 0 {
            throw UJingError(message: "业务失败 " + status.stringValue + " " + string(env["msg"] ?? env["message"]))
        }
        let code = string(env["code"])
        if !code.isEmpty && code != "0" && code != "200" {
            throw UJingError(message: "业务失败 " + code + " " + string(env["msg"] ?? env["message"]))
        }
        let msg = string(env["msg"]) + string(env["message"])
        if !msg.isEmpty { throw UJingError(message: msg) }
    }

    static func imageData(from text: String) -> Data? {
        let content = text.contains(",")
            ? (text.split(separator: ",", maxSplits: 1).last.map(String.init) ?? "")
            : text
        return Data(base64Encoded: content.replacingOccurrences(of: "\\n", with: ""))
    }

    static func esc(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
    }

    static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }
}
