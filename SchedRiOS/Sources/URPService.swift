import Foundation
import CryptoKit

// MARK: - 错误

enum URPError: LocalizedError {
    case captchaWrong
    case badCredentials
    case sessionInvalid
    case captchaUnavailable(String)
    case server(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .captchaWrong: return "验证码错误，请重新输入"
        case .badCredentials: return "学号或密码错误"
        case .sessionInvalid: return "登录状态已失效，请重新登录"
        case .captchaUnavailable(let msg): return msg
        case .server(let msg): return msg
        case .network(let msg): return "网络异常：\(msg)"
        }
    }
}

// MARK: - 禁止自动跟随跳转（登录结果靠 302 的 Location 判断）

final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// MARK: - URP 客户端

final class URPService {
    static let shared = URPService()

    let baseURL = URL(string: "https://jwxs.tiangong.edu.cn")!
    private let salt = "{Urp602019}"
    private let schedulePath = "/student/courseSelect/thisSemesterCurriculum/ajaxStudentSchedule/callback"

    private var token = ""

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 40
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)
    }()

    private init() {
        restoreCookies()
    }

    // MARK: 验证码

    /// 先取图（建立 JSESSIONID 并把验证码绑到该会话），再取登录页拿 tokenValue。
    /// 顺序反了会被服务端判成 badCaptcha，Android 端踩过这个坑，这里照原样实现。
    func fetchCaptchaImage() async throws -> Data {
        var imageRequest = URLRequest(url: url("/img/captcha.jpg"))
        imageRequest.setValue(loginPageURL.absoluteString, forHTTPHeaderField: "Referer")
        imageRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let (imageData, imageResponse) = try await perform(imageRequest)
        guard let http = imageResponse as? HTTPURLResponse, http.statusCode == 200, !imageData.isEmpty else {
            throw URPError.captchaUnavailable("验证码获取失败，请检查网络")
        }

        var pageRequest = URLRequest(url: loginPageURL)
        pageRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (pageData, _) = try await perform(pageRequest)
        token = Self.extractToken(from: pageData)
        saveCookies()

        return imageData
    }

    // MARK: 登录

    func login(account: String, password: String, captcha: String) async throws {
        if token.isEmpty {
            _ = try await fetchCaptchaImage()
        }

        var request = URLRequest(url: url("/j_spring_security_check"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue(loginPageURL.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")

        let fields: [(String, String)] = [
            ("j_username", account.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("j_password", encodedPassword(password)),
            ("j_captcha", captcha.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("lang", "zh"),
            ("tokenValue", token)
        ]
        request.httpBody = Self.formEncoded(fields)

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw URPError.server("登录返回异常")
        }
        let location = http.value(forHTTPHeaderField: "Location") ?? ""
        let body = String(data: data, encoding: .utf8) ?? ""

        if location.contains("badCaptcha") || body.contains("badCaptcha") {
            throw URPError.captchaWrong
        }
        if location.contains("badCredentials") || body.contains("badCredentials") {
            throw URPError.badCredentials
        }
        if location.contains("gotoLogin") {
            throw URPError.sessionInvalid
        }
        if (300...399).contains(http.statusCode) && !location.isEmpty {
            saveCookies()
            return
        }
        if http.statusCode == 200 && !body.contains("j_spring_security_check") {
            saveCookies()
            return
        }
        throw URPError.server("登录失败（HTTP \(http.statusCode)）")
    }

    // MARK: 课表

    func fetchScheduleRaw() async throws -> Data {
        var request = URLRequest(url: url(schedulePath))
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(baseURL.absoluteString + "/student/courseSelect/thisSemesterCurriculum/index",
                         forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw URPError.server("课表接口返回异常")
        }
        if (301...303).contains(http.statusCode) {
            throw URPError.sessionInvalid
        }
        guard http.statusCode == 200 else {
            throw URPError.server("课表接口返回 HTTP \(http.statusCode)")
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            throw URPError.server("课表接口返回空内容")
        }
        if !text.hasPrefix("{") && !text.hasPrefix("[") {
            throw URPError.sessionInvalid
        }
        return data
    }

    func sessionAlive() async -> Bool {
        var request = URLRequest(url: url(schedulePath))
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(baseURL.absoluteString + "/student/courseSelect/thisSemesterCurriculum/index",
                         forHTTPHeaderField: "Referer")
        do {
            let (data, response) = try await perform(request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.hasPrefix("{")
        } catch {
            return false
        }
    }

    // MARK: 工具

    private var loginPageURL: URL { url("/login") }
    private var userAgent: String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }

    private func url(_ path: String) -> URL {
        URL(string: baseURL.absoluteString + path) ?? baseURL
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw URPError.network(error.localizedDescription)
        }
    }

    private static func extractToken(from data: Data) -> String {
        let html = String(data: data, encoding: .utf8) ?? ""
        let pattern = "id=\"tokenValue\"[^>]*value=\"([^\"]*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return "" }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, options: [], range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: html) else { return "" }
        return String(html[valueRange])
    }

    // MARK: 密码（复刻页面 md5.min.js）

    static func md5Hex(_ text: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// j_password = md5(md5(pw + SALT)) + "*" + md5(md5(pw))
    func encodedPassword(_ raw: String) -> String {
        let innerSalted = Self.md5Hex(raw + salt)
        let front = Self.md5Hex(innerSalted)
        let innerPlain = Self.md5Hex(raw)
        let back = Self.md5Hex(innerPlain)
        return front + "*" + back
    }

    static func formEncoded(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let text = fields.map { pair -> String in
            let encoded = pair.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(pair.0)=\(encoded)"
        }.joined(separator: "&")
        return Data(text.utf8)
    }

    // MARK: Cookie 持久化

    private struct CookieRecord: Codable {
        var name: String
        var value: String
        var domain: String
        var path: String
        var expires: Double?
    }

    private static let cookieKey = "schedr.cookies.urp"

    func saveCookies() {
        guard let cookies = HTTPCookieStorage.shared.cookies(for: baseURL) else { return }
        let records = cookies.map {
            CookieRecord(name: $0.name, value: $0.value, domain: $0.domain, path: $0.path,
                         expires: $0.expiresDate?.timeIntervalSince1970)
        }
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: Self.cookieKey)
    }

    private func restoreCookies() {
        guard let data = UserDefaults.standard.data(forKey: Self.cookieKey),
              let records = try? JSONDecoder().decode([CookieRecord].self, from: data) else { return }
        for record in records {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: record.name,
                .value: record.value,
                .domain: record.domain,
                .path: record.path
            ]
            if let expires = record.expires {
                properties[.expires] = Date(timeIntervalSince1970: expires)
            }
            if let cookie = HTTPCookie(properties: properties) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }

    func clearCookies() {
        if let cookies = HTTPCookieStorage.shared.cookies(for: baseURL) {
            cookies.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        }
        UserDefaults.standard.removeObject(forKey: Self.cookieKey)
        token = ""
    }
}
