import SwiftUI
import UIKit

struct LoginView: View {
    @EnvironmentObject private var store: CourseStore

    @State private var account: String = ""
    @State private var password: String = ""
    @State private var captcha: String = ""
    @State private var captchaImage: UIImage?
    @State private var year: Int = Semester.guess.year
    @State private var term: Int = Semester.guess.term
    @State private var isLoadingCaptcha = false
    @State private var isSubmitting = false
    @State private var errorText: String?

    var onFinished: (() -> Void)? = nil

    private let years: [Int] = Array(2019...2030)

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                formCard
                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundColor(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                submitButton
                Text("账号密码只保存在本机，登录后直接跟教务系统通信，不经过任何中转服务器。")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .task { await loadCaptcha() }
        .onAppear {
            if account.isEmpty && !store.account.isEmpty { account = store.account }
            if password.isEmpty { password = store.recalledPassword() }
        }
    }

    // MARK: 组件

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 76, height: 76)
                .background(
                    LinearGradient(colors: [Color(red: 0.30, green: 0.51, blue: 0.92),
                                            Color(red: 0.42, green: 0.38, blue: 0.86)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            Text("SchedR").font(.title.bold())
            Text("天津工业大学 · 教务同步").font(.subheadline).foregroundColor(.secondary)
        }
        .padding(.top, 8)
    }

    private var formCard: some View {
        VStack(spacing: 14) {
            labeledField("学号 / 手机号") {
                TextField("输入学号", text: $account)
                    .textContentType(.username)
                    .keyboardType(.asciiCapable)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }

            labeledField("密码") {
                SecureField("教务系统密码", text: $password)
                    .textContentType(.password)
            }

            labeledField("验证码") {
                HStack(spacing: 12) {
                    TextField("四位验证码", text: $captcha)
                        .keyboardType(.asciiCapable)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        Task { await loadCaptcha() }
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(.secondarySystemBackground))
                                .frame(width: 112, height: 40)
                            if let captchaImage {
                                Image(uiImage: captchaImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 108, height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            } else if isLoadingCaptcha {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Text("点击加载").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack(spacing: 12) {
                Text("学期").font(.subheadline).foregroundColor(.secondary)
                Picker("学年", selection: $year) {
                    ForEach(years, id: \.self) { y in
                        Text("\(y)-\(y + 1)").tag(y)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Picker("学期", selection: $term) {
                    Text("第一学期").tag(1)
                    Text("第二学期").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 200)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func labeledField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            content()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.tertiarySystemFill)))
        }
    }

    private var submitButton: some View {
        Button {
            Task { await submit() }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.30, green: 0.51, blue: 0.92),
                                                  Color(red: 0.42, green: 0.38, blue: 0.86)],
                                         startPoint: .leading, endPoint: .trailing))
                if isSubmitting {
                    ProgressView().tint(.white)
                } else {
                    Text("登录并同步课表").font(.headline).foregroundColor(.white)
                }
            }
            .frame(height: 52)
        }
        .disabled(isSubmitting || account.isEmpty || password.isEmpty || captcha.isEmpty)
        .opacity((account.isEmpty || password.isEmpty || captcha.isEmpty) ? 0.5 : 1)
    }

    // MARK: 动作

    @MainActor
    private func loadCaptcha() async {
        isLoadingCaptcha = true
        captcha = ""
        defer { isLoadingCaptcha = false }
        do {
            let data = try await URPService.shared.fetchCaptchaImage()
            captchaImage = UIImage(data: data)
            errorText = nil
        } catch {
            captchaImage = nil
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func submit() async {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorText = nil
        defer { isSubmitting = false }

        do {
            try await URPService.shared.login(account: account, password: password, captcha: captcha)
            let raw = try await URPService.shared.fetchScheduleRaw()
            let parsed = try URPParser.parse(data: raw)
            guard !parsed.isEmpty else {
                throw URPError.server("登录成功，但本学期课表没有解析到课程")
            }
            var semester = Semester(year: year, term: term, startDate: nil)
            semester.startDate = semester.estimatedStart
            store.apply(courses: parsed, semester: semester, account: account)
            store.rememberPassword(password)
            onFinished?()
        } catch {
            errorText = error.localizedDescription
            // 验证码提交一次就作废，失败后必须换一张
            await loadCaptcha()
        }
    }
}
