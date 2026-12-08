import Foundation
import CommonCrypto

// MARK: - 模型

struct HomeworkItem: Identifiable, Hashable {
    let id: String
    var name: String
    var course: String
    var courseId: String
    var classId: String
    var workId: String
    var encTask: String
    var cpi: String
    var answerId: String
    var statusText: String
    var leftText: String
    var isDone: Bool
    var isClosed: Bool
}

enum XueiError: LocalizedError {
    case message(String)
    case needLogin

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .needLogin: return "学习通登录已失效，请重新登录"
        }
    }
}

// MARK: - 登录加密（AES-128-CBC + PKCS7，固定 key/iv）

enum XueiCrypto {
    private static let key = "u2oh6Vu^HWe4_AES"

    static func encrypt(_ text: String) -> String {
        let keyBytes = Array(key.utf8)
        guard keyBytes.count == 16 else { return "" }
        let input = Data(text.utf8)
        let capacity = input.count + kCCBlockSizeAES128
        var output = Data(count: capacity)
        var moved = 0
        let status = output.withUnsafeMutableBytes { outBuffer -> CCCryptorStatus in
            input.withUnsafeBytes { inBuffer -> CCCryptorStatus in
                CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                        keyBytes, keyBytes.count, keyBytes,
                        inBuffer.baseAddress, input.count,
                        outBuffer.baseAddress, capacity, &moved)
            }
        }
        guard status == kCCSuccess, moved > 0 else { return "" }
        return output.prefix(moved).base64EncodedString()
    }
}

// MARK: - 学习通（超星）

/// 复刻 Android 端 XuexitongApi：passport2 的 fanyalogin 登录 + 作业聚合页。
/// Cookie 自建一份「跨域名共享」的键值表 —— 安卓端的 jar 就是不区分 host 的，
/// 学习通把登录态散落在 passport2 / mooc1-api / mooc1 等多个域名上，逐个域名存会丢。
final class XueiService {
    static let shared = XueiService()

    private let passage = "https://passport2.chaoxing.com/fanyalogin"
    private let workList = "https://mooc1-api.chaoxing.com/mooc-ans/work/stu-work"
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private var jar: [String: String]
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 28
        return URLSession(configuration: config)
    }()

    private init() {
        jar = UserDefaults.standard.dictionary(forKey: "xuei.cookies") as? [String: String] ?? [:]
    }

    var loggedIn: Bool {
        !jar.isEmpty && (jar["_uid"] != nil || jar["UID"] != nil || jar["uf"] != nil)
    }

    func clear() {
        jar = [:]
        UserDefaults.standard.removeObject(forKey: "xuei.cookies")
    }

    // MARK: 登录

    @discardableResult
    func login(account: String, password: String) async throws -> String {
        var request = URLRequest(url: URL(string: passage)!)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("https://i.chaoxing.com", forHTTPHeaderField: "Referer")
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        request.httpBody = Self.formEncoded([
            ("fid", "-1"),
            ("uname", XueiCrypto.encrypt(account)),
            ("password", XueiCrypto.encrypt(password)),
            ("refer", "https%3A%2F%2Fi.chaoxing.com"),
            ("t", "true"),
            ("forbidotherlogin", "0"),
            ("validate", ""),
            ("doubleFactorLogin", "0"),
            ("independentId", "0")
        ])

        let (data, response) = try await session.data(for: request)
        absorb(response)
        let text = String(decoding: data, as: UTF8.self)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw XueiError.message(text.hasPrefix("<")
                ? "学习通触发了安全验证，稍后重试，或先在官方 App 登录一次"
                : "登录响应异常，请检查网络")
        }
        let ok = (root["status"] as? Bool) ?? false
        var message = (root["msg2"] as? String) ?? ""
        if message.isEmpty { message = ok ? "登录成功" : "账号或密码错误" }
        guard ok else { throw XueiError.message(message) }
        return message
    }

    // MARK: 作业列表

    func fetchHomework() async throws -> [HomeworkItem] {
        var request = URLRequest(url: URL(string: workList)!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://mobilelearn.chaoxing.com/", forHTTPHeaderField: "Referer")
        request.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")

        let (data, response) = try await session.data(for: request)
        absorb(response)
        let html = String(decoding: data, as: UTF8.self)

        let looksLikeList = html.contains("goTask") || html.contains("enc_task")
        if !looksLikeList && html.range(of: "passport\\d*\\.chaoxing\\.com|请先登录|请重新登录",
                                        options: .regularExpression) != nil {
            throw XueiError.needLogin
        }
        let items = Self.parseList(html)
        if items.isEmpty && !looksLikeList {
            throw XueiError.message("拿到的不是作业页（可能页面改版或被拦截）")
        }
        return items
    }

    // MARK: 解析

    static func parseList(_ html: String) -> [HomeworkItem] {
        guard !html.isEmpty else { return [] }
        var matches: [(String, String)] = []
        let patterns = [
            "<li\\b([^>]*\\bgoTask\\b[^>]*)>(.*?)</li>",
            "<li\\b([^>]*)>(.*?goTask.*?)</li>"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern,
                                                       options: [.caseInsensitive, .dotMatchesLineSeparators]) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            matches = regex.matches(in: html, options: [], range: range).compactMap { match in
                guard match.numberOfRanges > 2,
                      let attrRange = Range(match.range(at: 1), in: html),
                      let bodyRange = Range(match.range(at: 2), in: html) else { return nil }
                return (String(html[attrRange]), String(html[bodyRange]))
            }
            if !matches.isEmpty { break }
        }

        var ordered: [HomeworkItem] = []
        var index: [String: Int] = [:]

        for (attrs, inner) in matches {
            let dataUrl = firstGroup("\\bdata=\"([^\"]+)\"", in: attrs) ?? ""
            let hrefUrl = firstGroup("href=\"([^\"]+)\"", in: inner) ?? ""
            let plain = plainText(inner)

            let status = findStatus(plain)
            let left = findLeft(plain)
            let course = firstGroup("《([^》]*)》", in: plain) ?? ""
            let name = findName(inner: inner, plain: plain)

            func pick(_ names: String...) -> String {
                for name in names {
                    if let value = param(dataUrl, name), !value.isEmpty { return value }
                }
                for name in names {
                    if let value = param(hrefUrl, name), !value.isEmpty { return value }
                }
                return ""
            }

            let workId = pick("taskrefId", "workId", "workRelationId")
            let encTask = pick("enc_task", "enc")
            let cpi = pick("cpi")
            let answerId = pick("answerId", "workAnswerId")
            let courseId = param(dataUrl, "courseId") ?? ""
            let classId = (param(dataUrl, "clazzId") ?? param(dataUrl, "classId")) ?? ""

            let done = status.range(of: "已完成|已提交|已批阅|已批复|已通过|已评分|已打分|已交|待批阅|待评分",
                                    options: .regularExpression) != nil
            let grayIcon = inner.range(of: "<img[^>]*\\bsrc=[\"']?[^\"'\\s>]*-gray\\.[a-z]+",
                                       options: [.regularExpression, .caseInsensitive]) != nil
            let closed = status.contains("已过期") || status.contains("已结束") || status.contains("逾期")
                || (!done && left == "已截止")
                || (!done && left.isEmpty && grayIcon)

            let key = workId.isEmpty ? ("act_" + (param(dataUrl, "activeId") ?? "")) : workId
            if key.isEmpty { continue }

            let item = HomeworkItem(id: key,
                                    name: name.isEmpty ? "作业" : name,
                                    course: course,
                                    courseId: courseId,
                                    classId: classId,
                                    workId: workId,
                                    encTask: encTask,
                                    cpi: cpi,
                                    answerId: answerId,
                                    statusText: status,
                                    leftText: left,
                                    isDone: done,
                                    isClosed: closed)

            if let previous = index[key] {
                // 同一条作业常出现两次，后一条才带签名
                if ordered[previous].encTask.isEmpty && !encTask.isEmpty {
                    ordered[previous] = item
                }
            } else {
                index[key] = ordered.count
                ordered.append(item)
            }
        }
        return ordered
    }

    private static func findStatus(_ plain: String) -> String {
        if let value = firstGroup("(未提交|未交|待提交|未完成|未开始|已完成|已提交|已批阅|已批复|已通过|已评分|已打分|已交|待批阅|待评分)",
                                  in: plain) {
            return value
        }
        return firstGroup("作业状态[：:]\\s*([^\\s，,。]{1,8})", in: plain) ?? ""
    }

    private static func findLeft(_ plain: String) -> String {
        if let value = firstGroup("(剩余[^\\n]{0,16}|已过期|已结束|逾期)", in: plain) { return value.trimmed }
        if let value = firstGroup("(\\d{1,3}\\s*(?:天|小时|分钟|日))", in: plain) { return value.trimmed }
        return ""
    }

    private static func findName(inner: String, plain: String) -> String {
        if let body = firstGroup("(?is)<p[^>]*>(.*?)</p>", in: inner) {
            let text = plainText(body)
            if !text.isEmpty && text.count < 120 && !text.hasPrefix("《") { return text }
        }
        if let body = firstGroup("《([^》]*)》", in: plain) { return body.trimmed }
        return String(plain.prefix(40)).trimmed
    }

    static func plainText(_ html: String) -> String {
        var text = html
        for pattern in ["(?is)<script[^>]*>.*?</script>", "(?is)<style[^>]*>.*?</style>"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</p>|<p>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">",
                        "&quot;": "\"", "&#39;": "'", "&ldquo;": "“", "&rdquo;": "”"]
        for (key, value) in entities {
            text = text.replacingOccurrences(of: key, with: value, options: .caseInsensitive)
        }
        return text.replacingOccurrences(of: "[ \\t\\u{00A0}]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmed
    }

    private static func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[valueRange])
    }

    static func param(_ url: String, _ name: String) -> String? {
        guard let mark = url.firstIndex(of: "?") else { return nil }
        let query = url[url.index(after: mark)...]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == Substring(name) else { continue }
            return String(parts[1]).removingPercentEncoding ?? String(parts[1])
        }
        return nil
    }

    // MARK: Cookie

    private var cookieHeader: String {
        jar.map { $0.key + "=" + $0.value }.joined(separator: "; ")
    }

    private func absorb(_ response: URLResponse) {
        guard let http = response as? HTTPURLResponse,
              let url = http.url else { return }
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

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - 学习通账号

enum XueiSecretStore {
    private static let accountKey = "com.lggggggbc.schedr.xuei.sno"
    private static let passwordKey = "com.lggggggbc.schedr.xuei.password"

    static func save(sno: String) { save(sno, key: accountKey) }
    static var sno: String { read(key: accountKey) }

    static func save(password: String) { save(password, key: passwordKey) }
    static var password: String { read(key: passwordKey) }

    static func clear() {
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
