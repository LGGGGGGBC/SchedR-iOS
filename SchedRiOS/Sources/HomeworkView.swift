import SwiftUI

struct HomeworkView: View {
    @State private var items: [HomeworkItem] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var onlyUndone = true

    @State private var loggedIn = XueiService.shared.loggedIn
    @State private var account = XueiSecretStore.sno
    @State private var password = ""
    @State private var loggingIn = false

    private var visible: [HomeworkItem] {
        onlyUndone ? items.filter { !$0.isDone && !$0.isClosed } : items
    }

    private var pendingCount: Int {
        items.filter { !$0.isDone && !$0.isClosed }.count
    }

    var body: some View {
        List {
            if !loggedIn {
                loginSection
            } else {
                filterSection
                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.orange)
                        Button("重新加载") { Task { await load() } }
                    }
                }
                if visible.isEmpty && errorText == nil && !isLoading {
                    Section {
                        Text(items.isEmpty ? "没有拉到作业" : "这个筛选下没有作业")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                }
                if !visible.isEmpty {
                    Section {
                        ForEach(visible) { item in
                            row(item)
                        }
                    } header: {
                        Text(onlyUndone ? "未交 \(visible.count)" : "全部 \(items.count)")
                    }
                }
                Section {
                    Button("退出学习通账号", role: .destructive) {
                        XueiService.shared.clear()
                        XueiSecretStore.clear()
                        loggedIn = false
                        items = []
                        password = ""
                    }
                }
            }
        }
        .navigationTitle("学习通作业")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if loggedIn {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: {
                        if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(isLoading)
                }
            }
        }
        .refreshable { await load() }
        .task { if loggedIn && items.isEmpty { await load() } }
    }

    private var loginSection: some View {
        Section {
            TextField("学习通账号（手机号）", text: $account)
                .keyboardType(.numberPad)
                .textContentType(.username)
            SecureField("学习通密码", text: $password)
                .textContentType(.password)
            Button {
                Task { await login() }
            } label: {
                HStack {
                    if loggingIn { ProgressView().padding(.trailing, 6) }
                    Text(loggingIn ? "登录中…" : "登录并拉取作业")
                }
            }
            .disabled(loggingIn || account.isEmpty || password.isEmpty)
        } header: {
            Text("登录学习通")
        } footer: {
            Text("和教务系统不是同一套账号。登录态存在本机，超星偶尔会拦请求要求验证，遇到就去官方 App 登录一次再回来。")
        }
    }

    private var filterSection: some View {
        Section {
            Picker("筛选", selection: $onlyUndone) {
                Text("未交 \(pendingCount)").tag(true)
                Text("全部 \(items.count)").tag(false)
            }
            .pickerStyle(.segmented)
        }
    }

    private func row(_ item: HomeworkItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top) {
                Text(item.name).font(.subheadline.weight(.medium))
                Spacer()
                Text(badgeText(item))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(badgeColor(item).opacity(0.15)))
                    .foregroundColor(badgeColor(item))
            }
            if !item.course.isEmpty {
                Text(item.course).font(.caption).foregroundColor(.secondary)
            }
            if !item.leftText.isEmpty {
                Label(item.leftText, systemImage: "clock")
                    .font(.caption2)
                    .foregroundColor(item.isClosed ? .secondary : .orange)
            }
        }
        .padding(.vertical, 3)
    }

    private func badgeText(_ item: HomeworkItem) -> String {
        if item.isDone { return item.statusText.isEmpty ? "已交" : item.statusText }
        if item.isClosed { return "已截止" }
        return item.statusText.isEmpty ? "未交" : item.statusText
    }

    private func badgeColor(_ item: HomeworkItem) -> Color {
        if item.isDone { return Theme.palette[2] }
        if item.isClosed { return .secondary }
        return Theme.palette[1]
    }

    private func login() async {
        loggingIn = true
        errorText = nil
        defer { loggingIn = false }
        do {
            _ = try await XueiService.shared.login(account: account, password: password)
            XueiSecretStore.save(sno: account)
            XueiSecretStore.save(password: password)
            loggedIn = true
            await load()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func load() async {
        guard loggedIn else { return }
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            items = try await XueiService.shared.fetchHomework()
        } catch let error as XueiError {
            if case .needLogin = error {
                errorText = "学习通登录已失效，请退出账号后重新登录"
            } else {
                errorText = error.localizedDescription
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
