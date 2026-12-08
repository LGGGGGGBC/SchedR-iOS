import SwiftUI

struct PowerView: View {
    @State private var sno = PowerSecretStore.sno
    @State private var password = ""
    @State private var token = PowerSecretStore.token

    @State private var isLoading = false
    @State private var errorText: String?
    @State private var loggingIn = false

    @State private var campuses: [PowerNode] = []
    @State private var buildings: [PowerNode] = []
    @State private var floors: [PowerNode] = []
    @State private var rooms: [PowerNode] = []

    @State private var campus: PowerNode?
    @State private var building: PowerNode?
    @State private var floor: PowerNode?
    @State private var room: PowerNode?

    @State private var meter: PowerMeter?
    @State private var meterError: String?

    private var service: PowerService { .shared }

    var body: some View {
        List {
            if token.isEmpty {
                loginSection
            } else {
                campusSection
                buildingSection
                floorSection
                roomSection
                meterSection
                accountSection
            }
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundColor(.orange)
                }
            }
        }
        .navigationTitle("宿舍电费")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if token.isEmpty {
                password = PowerSecretStore.password
            } else {
                await loadCampuses()
            }
        }
    }

    // MARK: 登录

    private var loginSection: some View {
        Section {
            TextField("学号", text: $sno)
                .keyboardType(.numberPad)
                .textContentType(.username)
            SecureField("密码（慧新E校缴费平台）", text: $password)
                .textContentType(.password)
            Button {
                Task { await login() }
            } label: {
                HStack {
                    if loggingIn { ProgressView().padding(.trailing, 6) }
                    Text(loggingIn ? "登录中…" : "登录并查询")
                }
            }
            .disabled(loggingIn || sno.isEmpty || password.isEmpty)
        } header: {
            Text("登录慧新E校")
        } footer: {
            Text("和教务系统不是同一套账号。密码只在本机钥匙串里保存，登录后 token 约 70 天有效。")
        }
    }

    // MARK: 四层选择

    private var campusSection: some View {
        Section {
            nodePicker(title: "校区", nodes: campuses, selection: $campus) { node in
                campus = node
                building = nil; floor = nil; room = nil
                buildings = []; floors = []; rooms = []; meter = nil
                Task { await loadBuildings(node) }
            }
        } header: {
            Text("照明电费")
        }
    }

    private var buildingSection: some View {
        Section {
            nodePicker(title: "楼栋", nodes: buildings, selection: $building) { node in
                building = node
                floor = nil; room = nil
                floors = []; rooms = []; meter = nil
                Task { await loadFloors(node) }
            }
        }
    }

    private var floorSection: some View {
        Section {
            nodePicker(title: "楼层", nodes: floors, selection: $floor) { node in
                floor = node
                room = nil; rooms = []; meter = nil
                Task { await loadRooms(node) }
            }
        }
    }

    private var roomSection: some View {
        Section {
            nodePicker(title: "房间", nodes: rooms, selection: $room) { node in
                room = node
                Task { await readMeter(node) }
            }
        }
    }

    private func nodePicker(title: String, nodes: [PowerNode],
                            selection: Binding<PowerNode?>,
                            onPick: @escaping (PowerNode) -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            if isLoading && nodes.isEmpty {
                ProgressView()
            } else {
                Menu {
                    ForEach(nodes) { node in
                        Button(node.name.isEmpty ? node.value : node.name) { onPick(node) }
                    }
                } label: {
                    Text(selection.wrappedValue.map { $0.name.isEmpty ? $0.value : $0.name } ?? "选择")
                        .foregroundColor(selection.wrappedValue == nil ? .secondary : .primary)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundColor(.secondary)
                }
                .disabled(nodes.isEmpty)
            }
        }
    }

    // MARK: 读数

    @ViewBuilder
    private var meterSection: some View {
        if let meter {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(meter.battery)
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .foregroundColor(Theme.palette[4])
                        Text("度").font(.subheadline).foregroundColor(.secondary)
                        Spacer()
                        Button {
                            if let room { Task { await readMeter(room) } }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    if !meter.deviceName.isEmpty {
                        Text(meter.deviceName).font(.caption).foregroundColor(.secondary)
                    }
                    if !meter.deviceCode.isEmpty {
                        Text("设备编号 " + meter.deviceCode).font(.caption2).foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("剩余电量")
            } footer: {
                Text("充值请到「慧新E校」缴费页面选电费项目办理，App 只负责查余额。")
            }
        } else if let meterError {
            Section {
                Label(meterError, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundColor(.orange)
            }
        }
    }

    private var accountSection: some View {
        Section {
            Button("退出电费账号", role: .destructive) {
                PowerSecretStore.clearAll()
                token = ""
                sno = ""
                password = ""
                campuses = []; buildings = []; floors = []; rooms = []
                campus = nil; building = nil; floor = nil; room = nil
                meter = nil
                errorText = nil
            }
        }
    }

    // MARK: 动作

    private func login() async {
        loggingIn = true
        errorText = nil
        defer { loggingIn = false }
        do {
            let newToken = try await service.login(sno: sno, password: password)
            PowerSecretStore.save(token: newToken)
            PowerSecretStore.save(sno: sno)
            PowerSecretStore.save(password: password)
            token = newToken
            await loadCampuses()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func loadCampuses() async {
        guard !token.isEmpty else { return }
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            campuses = try await service.campuses(token: token)
            if let first = campuses.first {
                campus = first
                await loadBuildings(first)
            }
        } catch {
            handle(error)
        }
    }

    private func loadBuildings(_ campus: PowerNode) async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            buildings = try await service.buildings(token: token, campus: campus.value)
            if buildings.isEmpty { errorText = "这个校区没有查到楼栋数据" }
        } catch { handle(error) }
    }

    private func loadFloors(_ building: PowerNode) async {
        guard let campus else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            floors = try await service.floors(token: token, campus: campus.value, building: building.value)
        } catch { handle(error) }
    }

    private func loadRooms(_ floor: PowerNode) async {
        guard let campus, let building else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            rooms = try await service.rooms(token: token, campus: campus.value,
                                            building: building.value, floor: floor.value)
        } catch { handle(error) }
    }

    private func readMeter(_ room: PowerNode) async {
        guard let campus, let building, let floor else { return }
        isLoading = true
        meterError = nil
        defer { isLoading = false }
        do {
            meter = try await service.meter(token: token, campus: campus.value,
                                            building: building.value,
                                            floor: floor.value, room: room.value)
        } catch {
            meter = nil
            if let powerError = error as? PowerError, case .auth = powerError {
                // token 被顶掉：用记住的密码重登一次再读
                let saved = password.isEmpty ? PowerSecretStore.password : password
                if !saved.isEmpty,
                   let newToken = try? await service.login(sno: sno, password: saved) {
                    PowerSecretStore.save(token: newToken)
                    token = newToken
                    if let value = try? await service.meter(token: newToken, campus: campus.value,
                                                           building: building.value,
                                                           floor: floor.value, room: room.value) {
                        meter = value
                        return
                    }
                }
                PowerSecretStore.clearToken()
                token = ""
                meterError = "登录已失效，请重新登录电费账号"
            } else {
                meterError = error.localizedDescription
            }
        }
    }

    private func handle(_ error: Error) {
        if let powerError = error as? PowerError, case .auth = powerError {
            PowerSecretStore.clearToken()
            token = ""
            errorText = "登录已失效，请重新登录电费账号"
        } else {
            errorText = error.localizedDescription
        }
    }
}
