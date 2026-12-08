import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: CourseStore
    @State private var showLogin = false
    @State private var showClearConfirm = false

    var body: some View {
        NavigationView {
            Form {
                semesterSection
                accountSection
                dataSection
                aboutSection
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showLogin) {
                LoginView(onFinished: { showLogin = false }).environmentObject(store)
            }
            .alert("清空本地数据？", isPresented: $showClearConfirm) {
                Button("清空", role: .destructive) { store.clearAll() }
                Button("取消", role: .cancel) { }
            } message: {
                Text("会删除课表和已保存的登录状态，不会影响教务系统里的任何数据。")
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: 学期

    private var semesterSection: some View {
        Section {
            HStack {
                Text("学年")
                Spacer()
                Text(store.semester.displayText).foregroundColor(.secondary)
            }
            DatePicker("开学第一周周一",
                       selection: Binding(
                        get: { store.semester.effectiveStart },
                        set: { store.updateStartDate(WeekCalculator.monday(of: $0)) }
                       ),
                       displayedComponents: .date)
            HStack {
                Text("当前周次")
                Spacer()
                Text("第 \(store.currentWeek) 周").foregroundColor(.secondary)
            }
            if store.semester.startDate != nil {
                Button("恢复按学期估算") { store.updateStartDate(nil) }
                    .font(.footnote)
            }
        } header: {
            Text("学期")
        } footer: {
            Text("周次按「开学第一周周一」推算。每学期开学日期会变，跳学期记得改一下，否则周次会算错。")
        }
    }

    // MARK: 账号

    private var accountSection: some View {
        Section {
            HStack {
                Text("学号")
                Spacer()
                Text(store.account.isEmpty ? "未登录" : store.account).foregroundColor(.secondary)
            }
            HStack {
                Text("教务会话")
                Spacer()
                Text(store.loggedIn ? "已登录" : "未登录")
                    .foregroundColor(store.loggedIn ? .green : .secondary)
            }
            Button {
                showLogin = true
            } label: {
                Text(store.loggedIn ? "重新登录 / 换账号" : "登录教务系统")
            }
        } header: {
            Text("账号")
        } footer: {
            Text("URP 的会话固定约 1 小时过期，心跳不能续期。同步失败时重新登录一次即可。")
        }
    }

    // MARK: 数据

    private var dataSection: some View {
        Section {
            HStack {
                Text("课程条数")
                Spacer()
                Text("\(store.courses.count)").foregroundColor(.secondary)
            }
            HStack {
                Text("最近同步")
                Spacer()
                Text(lastSyncText).foregroundColor(.secondary)
            }
            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                Text("清空本地课表与登录状态")
            }
        } header: {
            Text("本地数据")
        }
    }

    private var lastSyncText: String {
        guard let date = store.lastSyncAt else { return "从未同步" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    // MARK: 关于

    private var aboutSection: some View {
        Section {
            HStack {
                Text("版本")
                Spacer()
                Text("1.0.0 (iOS)").foregroundColor(.secondary)
            }
            HStack {
                Text("数据来源")
                Spacer()
                Text("jwxs.tiangong.edu.cn").foregroundColor(.secondary)
            }
            Link("Android 原项目 SchedR", destination: URL(string: "https://github.com/Alansmaolt/SchedR")!)
        } header: {
            Text("关于")
        } footer: {
            Text("非官方项目，与天津工业大学、超星学习通、U净无隶属关系。仅供个人非商业使用，账号与课表数据只保存在本机。")
        }
    }
}
