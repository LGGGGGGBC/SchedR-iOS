import Foundation
import UIKit
import WebKit

// MARK: - 模型

struct PddParcel: Identifiable, Hashable {
    let id: String
    var station: String
    var address: String
    var pickupCode: String
    var summary: String
    var status: String
    var time: String

    var waiting: Bool { status == "待取" }
}

// MARK: - 风控串生成（隐藏 WKWebView 跑拼多多自己的 JS 模块）

@MainActor
final class PddAntiContent: NSObject, WKNavigationDelegate {
    static let shared = PddAntiContent()

    private var webView: WKWebView?
    private var waiter: CheckedContinuation<Void, Never>?

    private let shimURL = "https://raw.githubusercontent.com/Alansmaolt/SchedR/main/app/src/main/assets/pdd/module_8oxB.js"
    private let coreURL = "https://raw.githubusercontent.com/Alansmaolt/SchedR/main/app/src/main/assets/pdd/module_fbeZ.js"

    func generate() async throws -> String {
        let serverTime = await Self.serverTime()
        let webView = try await ensure()
        _ = try? await webView.evaluateJavaScript("window.startAnti(\"\(serverTime)\")")
        for _ in 0..<120 {
            let raw = (try? await webView.evaluateJavaScript("window.__ac+'|'+(window.__acErr||'')")) as? String
            if let raw {
                let parts = raw.components(separatedBy: "|")
                let code = parts.first ?? ""
                if code.count > 50 && code != "null" { return code }
                if parts.count > 1, !parts[1].isEmpty, parts[1] != "null" {
                    throw UJingError(message: "风控脚本报错：" + parts[1])
                }
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        throw UJingError(message: "风控串生成超时")
    }

    private func ensure() async throws -> WKWebView {
        if let webView { return webView }
        let shim = try await Self.script(shimURL, name: "module_8oxB.js")
        let core = try await Self.script(coreURL, name: "module_fbeZ.js")
        let html = Self.html(shim: shim, core: core)

        let webView = WKWebView(frame: .zero)
        webView.navigationDelegate = self
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let window = scene.windows.first {
            window.addSubview(webView)
        }
        self.webView = webView

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiter = continuation
            webView.loadHTMLString(html, baseURL: URL(string: "https://mdkd.pinduoduo.com/weixin/package"))
        }
        return webView
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        waiter?.resume()
        waiter = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        waiter?.resume()
        waiter = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        waiter?.resume()
        waiter = nil
    }

    /// 拼多多的风控 JS 放在上游 Android 仓库里，首次用时下载并缓存
    private static func script(_ url: String, name: String) async throws -> String {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pdd", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        if let text = try? String(contentsOf: file, encoding: .utf8), text.count > 100 {
            return text
        }
        guard let target = URL(string: url) else { throw UJingError(message: "风控脚本地址异常") }
        let (data, _) = try await URLSession.shared.data(from: target)
        guard let text = String(data: data, encoding: .utf8), text.count > 100 else {
            throw UJingError(message: "风控脚本下载失败")
        }
        try? text.write(to: file, atomically: true, encoding: .utf8)
        return text
    }

    private static func html(shim: String, core: String) -> String {
        let shimLiteral = quote(shim)
        let coreLiteral = quote(core.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^fbeZ:", with: "", options: .regularExpression))
        return """
        <html><body><script>
        var registry={};
        function req(key){
          if(registry[key]) return registry[key].exports;
          var mod=registry[key]={i:key,l:false,exports:{}};
          if(key==='8oxB'){ new Function('e','t',\(shimLiteral))(mod.exports,mod); }
          else { var make=new Function('return ('+\(coreLiteral)+');'); make()(mod,mod.exports,req); }
          mod.l=true; return mod.exports;
        }
        window.__ac=null; window.__acErr=null;
        window.startAnti = function(serverTime){
          window.__ac=null; window.__acErr=null;
          try{ var C=req('fbeZ');
            new C({serverTime:String(serverTime)}).messagePackSync()
              .then(function(v){window.__ac=String(v)},
                    function(e){window.__acErr=String(e)});
          }catch(e){window.__acErr=String(e)}
        };
        </script></body></html>
        """
    }

    private static func quote(_ text: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [text], options: []),
           let json = String(data: data, encoding: .utf8) {
            return String(json.dropFirst().dropLast())
        }
        return "\"\""
    }

    private static func serverTime() async -> String {
        if let url = URL(string: "https://api.pinduoduo.com/api/server/_stm"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let value = object["server_time"] as? String, !value.isEmpty {
            return value
        }
        return String(Int(Date().timeIntervalSince1970 * 1000))
    }
}

// MARK: - 服务

final class PddService {
    static let shared = PddService()

    private let proxy = "https://mobile.yangkeduo.com/proxy/api"
    private static let tokenKey = "pdd.token"
    private static let mobileKey = "pdd.mobile"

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
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 35
        return URLSession(configuration: config)
    }()

    // MARK: 登录

    func sendCode(phone: String) async throws {
        _ = try await postLogin("/api/sigerus/mobile/code/request", phone: phone, code: nil)
    }

    func login(phone: String, code: String) async throws {
        let env = try await postLogin("/api/sigerus/login_mobile", phone: phone, code: code)
        let token = Self.string(env["access_token"])
        guard !token.isEmpty else { throw UJingError(message: "登录成功但没拿到 token") }
        PddService.token = token
        PddService.mobile = phone
    }

    // MARK: 包裹

    func parcels() async throws -> [PddParcel] {
        var items: [PddParcel] = []
        var seen = Set<String>()

        for page in 0..<5 {
            let env = try await postApi("/api/express_trackbox/list", body: [
                "offset": page * 20,
                "count": 20,
                "channel": "express",
                "entry_source": "assistant_search",
                "status_type": 0,
                "query_type": 0
            ])
            guard let result = env["result"] as? [String: Any],
                  let list = result["track_info_list"] as? [[String: Any]] else { break }
            for row in list {
                guard let no = Self.optional(row["tracking_number"]), !no.isEmpty else { continue }
                if seen.contains(no) { continue }
                seen.insert(no)
                let statusType = Self.int(row["status_type"])
                var status = "运输中"
                if statusType == 400 { status = "待取" }
                if statusType == 500 { status = "已取" }
                items.append(PddParcel(id: no,
                                       station: Self.stationName(row["track_desc"]) ?? Self.string(row["status_type_desc"]),
                                       address: "",
                                       pickupCode: Self.code(row["pick_code"]),
                                       summary: Self.string(row["goods_name"] ?? row["shipping_name"]),
                                       status: status,
                                       time: ""))
            }
            if list.count < 20 { break }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }

        try? await Task.sleep(nanoseconds: 900_000_000)

        if let env = try? await postApi("/api/express_trackbox/station/package",
                                        body: ["entry_source": "WX"]),
           let result = env["result"] as? [String: Any],
           let stations = result["combine_list"] as? [[String: Any]] {
            for station in stations {
                let name = Self.optional(station["company_name"]) ?? Self.string(station["address"])
                let address = Self.string(station["address"])
                let tracks = (station["combine_track_list"] as? [[String: Any]]) ?? []
                for track in tracks {
                    guard let no = Self.optional(track["tracking_number"]), !no.isEmpty else { continue }
                    let code = Self.code(track["pick_code"])
                    if let index = items.firstIndex(where: { $0.id == no }) {
                        if items[index].pickupCode.isEmpty { items[index].pickupCode = code }
                        if !name.isEmpty { items[index].station = name }
                        if items[index].address.isEmpty { items[index].address = address }
                        if items[index].status != "已取" { items[index].status = "待取" }
                        if items[index].summary.isEmpty { items[index].summary = Self.string(track["shipping_name"]) }
                        if items[index].time.isEmpty { items[index].time = Self.string(track["operation_time"]) }
                    } else {
                        seen.insert(no)
                        items.append(PddParcel(id: no,
                                               station: name.isEmpty ? "多多驿站" : name,
                                               address: address,
                                               pickupCode: code,
                                               summary: Self.string(track["shipping_name"]),
                                               status: "待取",
                                               time: Self.string(track["operation_time"])))
                    }
                }
            }
        }
        if items.isEmpty { throw UJingError(message: "没拉到包裹，登录态可能失效了") }
        return items
    }

    /// 身份码（每次生成新码，几分钟后过期）
    func identityCode() async throws -> String {
        let env = try await postApi("/api/express_trackbox/generate_identification_code",
                                    body: ["entry_source": "WX"])
        guard let result = env["result"] as? [String: Any],
              let code = Self.optional(result["identification_code"]), !code.isEmpty else {
            throw UJingError(message: "身份码获取失败")
        }
        return code
    }

    // MARK: 底层

    private func postLogin(_ api: String, phone: String, code: String?) async throws -> [String: Any] {
        let anti = try await PddAntiContent.shared.generate()
        var body: [String: Any] = [
            "mobile": phone,
            "anti_content": anti,
            "add_cookie": true,
            "support_enhance_type": 6,
            "login_app_id": 155,
            "country_id": 1,
            "tel_code": 86
        ]
        if let code { body["code"] = code }
        guard let url = URL(string: proxy + api + "?pdduid=0") else {
            throw UJingError(message: "请求地址异常")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(anti, forHTTPHeaderField: "anti-content")
        request.setValue("https://mobile.yangkeduo.com/login.html", forHTTPHeaderField: "Referer")
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let (data, _) = try await session.data(for: request)
        guard let env = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UJingError(message: "登录服务返回异常")
        }
        let errCode = Self.string(env["error_code"])
        if !errCode.isEmpty && errCode != "0" {
            throw UJingError(message: Self.string(env["error_msg"]) + " (" + errCode + ")")
        }
        return env
    }

    private func postApi(_ api: String, body: [String: Any]) async throws -> [String: Any] {
        let anti = try await PddAntiContent.shared.generate()
        guard let url = URL(string: proxy + api) else {
            throw UJingError(message: "请求地址异常")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(anti, forHTTPHeaderField: "anti-content")
        request.setValue(PddService.token, forHTTPHeaderField: "accesstoken")
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let (data, _) = try await session.data(for: request)
        guard let env = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UJingError(message: "服务返回异常")
        }
        let errCode = Self.string(env["error_code"])
        if errCode == "40001" { throw UJingError(message: "登录态失效，重新登录一下") }
        if !errCode.isEmpty && errCode != "0" {
            throw UJingError(message: Self.string(env["error_msg"]) + " (" + errCode + ")")
        }
        return env
    }

    // MARK: 小工具

    private static func stationName(_ desc: Any?) -> String? {
        guard let text = optional(desc) else { return nil }
        if let range = text.range(of: "【(.+?)】", options: .regularExpression) {
            return String(text[range])
                .replacingOccurrences(of: "【", with: "")
                .replacingOccurrences(of: "】", with: "")
        }
        for keyword in ["驿站", "代收点", "快递超市", "菜鸟"] {
            if let range = text.range(of: keyword) {
                let prefix = text[text.startIndex..<range.lowerBound]
                if prefix.count >= 2 {
                    return String(prefix).trimmingCharacters(in: .whitespaces) + keyword
                }
            }
        }
        return nil
    }

    private static func code(_ value: Any?) -> String {
        let text = string(value)
        return text.replacingOccurrences(of: "取件码", with: "").trimmingCharacters(in: .whitespaces)
    }

    private static func optional(_ value: Any?) -> String? {
        let text = string(value)
        return text.isEmpty ? nil : text
    }

    private static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    private static func int(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) ?? 0 }
        return 0
    }
}
