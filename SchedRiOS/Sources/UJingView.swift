import Foundation
import SwiftUI
import CoreLocation

// MARK: - 定位

final class UJingLocator: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var coordinate: CLLocationCoordinate2D?
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func start() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        coordinate = locations.last?.coordinate
    }
}

// MARK: - 主界面

struct UJingView: View {
    @StateObject private var locator = UJingLocator()

    @State private var logged = UJingService.ready
    @State private var mobile = UJingService.mobile
    @State private var code = ""
    @State private var cooldown = 0

    @State private var balance: (recharge: Int, gift: Int, channel: Int)?
    @State private var stores: [UJingStore] = []
    @State private var running: UJingRunning?

    @State private var isLoading = false
    @State private var errorText: String?

    private let fallback = CLLocationCoordinate2D(latitude: 39.0669, longitude: 117.1674)

    var body: some View {
        List {
            if !logged {
                loginSection
            } else {
                if let balance {
                    Section {
                        HStack(alignment: .firstTextBaseline) {
                            Text(money(balance.recharge))
                                .font(.system(size: 30, weight: .semibold, design: .rounded))
                            Text("元").font(.caption).foregroundColor(.secondary)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("赠送 " + money(balance.gift)).font(.caption2).foregroundColor(.secondary)
                                Text("渠道 " + money(balance.channel)).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                        Text(UJingService.mobile).font(.caption2).foregroundColor(.secondary)
                    } header: {
                        Text("账户余额")
                    }
                }

                if let running, !running.empty {
                    Section {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(running.storeName.isEmpty ? "洗衣房" : running.storeName)
                                .font(.subheadline.weight(.medium))
                            Text((running.remark.isEmpty ? running.status : running.remark) +
                                 (running.remainMinutes > 0 ? " · 还剩 " + String(running.remainMinutes) + " 分钟" : ""))
                                .font(.caption).foregroundColor(.secondary)
                            if !running.deviceNo.isEmpty {
                                Text("设备 " + running.deviceNo).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                    } header: {
                        Text("进行中")
                    }
                }

                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.orange)
                    }
                }

                Section {
                    if stores.isEmpty && isLoading {
                        HStack { ProgressView(); Text("查找洗衣房…").font(.footnote).foregroundColor(.secondary) }
                    }
                    ForEach(stores) { store in
                        NavigationLink(destination: UJingStoreView(store: store)) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(store.name).font(.subheadline.weight(.medium))
                                    Spacer()
                                    if !store.distance.isEmpty {
                                        Text(store.distance).font(.caption2).foregroundColor(.secondary)
                                    }
                                }
                                if !store.info.isEmpty {
                                    Text(store.info).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                } header: {
                    Text("附近洗衣房")
                } footer: {
                    Text(locator.coordinate == nil
                         ? "没拿到定位，按天工大周边 2 公里搜索。"
                         : "按当前位置 2 公里内搜索，下拉刷新。")
                }

                Section {
                    Button("退出 U净账号", role: .destructive) {
                        UJingService.logout()
                        logged = false
                        stores = []
                        balance = nil
                        running = nil
                    }
                }
            }
        }
        .navigationTitle("U净洗衣")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if logged {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await refresh() }
                    } label: {
                        if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(isLoading)
                }
            }
        }
        .refreshable { await refresh() }
        .task {
            locator.start()
            if logged { await refresh() }
        }
    }

    // MARK: 登录

    private var loginSection: some View {
        Section {
            TextField("手机号", text: $mobile)
                .keyboardType(.numberPad)
                .textContentType(.telephoneNumber)
            HStack {
                TextField("短信验证码", text: $code)
                    .keyboardType(.numberPad)
                Button(cooldown > 0 ? String(cooldown) + "s" : "获取") {
                    Task { await sendCode() }
                }
                .disabled(cooldown > 0 || mobile.count < 11)
            }
            Button("登录") {
                Task { await doLogin() }
            }
            .disabled(code.isEmpty || mobile.count < 11)
        } header: {
            Text("U净登录")
        } footer: {
            Text("U净用手机号 + 短信验证码登录，登录态只存本机。")
        }
    }

    private func sendCode() async {
        errorText = nil
        do {
            try await UJingService.shared.sendCaptcha(mobile: mobile)
            cooldown = 60
            Task {
                while cooldown > 0 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    cooldown -= 1
                }
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func doLogin() async {
        errorText = nil
        do {
            _ = try await UJingService.shared.login(mobile: mobile, captcha: code)
            logged = true
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: 数据

    private func refresh() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do { balance = try await UJingService.shared.balance() } catch { errorText = error.localizedDescription }
        running = try? await UJingService.shared.running()
        await loadStores()
    }

    private func loadStores() async {
        let point = locator.coordinate ?? fallback
        do {
            stores = try await UJingService.shared.nearStores(lat: point.latitude, lont: point.longitude)
            if stores.isEmpty { errorText = "附近没搜到洗衣房，换个位置或稍后刷新" }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func money(_ fen: Int) -> String {
        String(format: "%.2f", Double(fen) / 100)
    }
}

// MARK: - 门店详情

struct UJingStoreView: View {
    let store: UJingStore

    @State private var tags: [UJingDeviceTag] = []
    @State private var tag: UJingDeviceTag?
    @State private var programs: [UJingProgram] = []
    @State private var program: UJingProgram?

    @State private var orderId = ""
    @State private var isLoading = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var message: String?

    var body: some View {
        List {
            Section {
                ForEach(tags) { item in
                    Button {
                        tag = item
                        program = nil
                        programs = []
                        Task { await loadPrograms(item) }
                    } label: {
                        HStack {
                            Text(item.name).font(.subheadline)
                            Spacer()
                            Text(item.idle > 0 ? "空闲 " + String(item.idle) : "全忙")
                                .font(.caption2)
                                .foregroundColor(item.idle > 0 ? Theme.palette[2] : .secondary)
                            Text("/ " + String(item.total)).font(.caption2).foregroundColor(.secondary)
                            if tag?.id == item.id {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.palette[0])
                            }
                        }
                    }
                    .foregroundColor(.primary)
                }
            } header: {
                Text("设备")
            } footer: {
                if tags.isEmpty && isLoading { Text("加载设备…") }
            }

            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundColor(.orange)
                }
            }

            if tag != nil {
                Section {
                    if programs.isEmpty && isLoading {
                        Text("加载套餐…").font(.footnote).foregroundColor(.secondary)
                    }
                    ForEach(programs) { item in
                        Button {
                            program = item
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(.subheadline)
                                    Text(item.minutes > 0 ? String(item.minutes) + " 分钟" : "")
                                        .font(.caption2).foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(item.price > 0
                                     ? String(format: "%.2f", Double(item.price) / 100) + " 元"
                                     : "")
                                    .font(.caption).foregroundColor(.secondary)
                                if program?.id == item.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.palette[0])
                                }
                            }
                        }
                        .foregroundColor(.primary)
                    }
                } header: {
                    Text("套餐")
                }
            }

            if program != nil {
                Section {
                    Button {
                        Task { await place() }
                    } label: {
                        HStack {
                            if busy { ProgressView().padding(.trailing, 6) }
                            Text(busy ? "下单中…" : "下单")
                        }
                    }
                    .disabled(busy)

                    if !orderId.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("已创建订单 " + orderId).font(.caption)
                            Text("机器还不会启动，需要在手机支付宝里完成支付；自签安装的包调不起支付 SDK。")
                                .font(.caption2).foregroundColor(.secondary)
                            Button("取消这笔订单", role: .destructive) {
                                Task { await cancelOrder() }
                            }
                            .font(.caption)
                        }
                    }
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(message.contains("失败") ? .orange : Theme.palette[2])
                    }
                } footer: {
                    Text("下单只是占机，未支付不会启动洗衣机。")
                }
            }
        }
        .navigationTitle(store.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadTags() }
    }

    private func loadTags() async {
        isLoading = true
        defer { isLoading = false }
        tags = (try? await UJingService.shared.storeInfo(storeId: store.id)) ?? []
        if tags.isEmpty { errorText = "这个洗衣房没有可用的设备类型" }
        if let first = tags.first {
            tag = first
            await loadPrograms(first)
        }
    }

    private func loadPrograms(_ item: UJingDeviceTag) async {
        isLoading = true
        defer { isLoading = false }
        do {
            programs = try await UJingService.shared.programs(storeId: store.id, deviceTypeId: item.id)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func place() async {
        guard let tag, let program else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            orderId = try await UJingService.shared.createOrder(storeId: store.id,
                                                              deviceTypeId: tag.id,
                                                              programId: program.id)
            message = "下单成功"
        } catch {
            message = "下单失败：" + error.localizedDescription
        }
    }

    private func cancelOrder() async {
        guard !orderId.isEmpty else { return }
        do {
            try await UJingService.shared.cancel(orderId: orderId)
            message = "已取消"
            orderId = ""
        } catch {
            message = "取消失败：" + error.localizedDescription
        }
    }
}
