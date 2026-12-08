import Foundation
import SwiftUI
import UIKit
import CoreImage

// MARK: - 主界面

struct CainiaoView: View {
    @State private var logged = RyllService.ready
    @State private var phone = RyllService.mobile
    @State private var captcha = ""
    @State private var smsCode = ""
    @State private var smsSent = false
    @State private var vcode: UIImage?

    @State private var parcels: [RyllParcel] = []
    @State private var pin = RyllService.pin
    @State private var showPin = false

    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        List {
            if !logged {
                loginForm
            } else {
                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.orange)
                    }
                }

                Section {
                    if parcels.isEmpty && isLoading {
                        HStack { ProgressView(); Text("拉取包裹…").font(.footnote).foregroundColor(.secondary) }
                    } else if parcels.isEmpty {
                        Text("没有待取包裹").font(.footnote).foregroundColor(.secondary)
                    }
                    ForEach(parcels) { parcel in
                        if parcel.picked {
                            row(parcel)
                        } else {
                            NavigationLink(destination: CainiaoDetailView(parcel: parcel)) {
                                row(parcel)
                            }
                        }
                    }
                } header: {
                    Text("圆通妈妈驿站")
                } footer: {
                    Text("取件码没显示的多是「别人的单」，进详情输入手机后四位就能解出来。")
                }

                Section {
                    Button {
                        showPin = true
                    } label: {
                        HStack {
                            Text("我的身份码").foregroundColor(.primary)
                            Spacer()
                            if pin.isEmpty { Text("去取码").font(.caption).foregroundColor(.secondary) }
                        }
                    }
                } footer: {
                    Text("静态身份码，与账号绑定，驿站扫码用。")
                }

                Section {
                    Button("退出", role: .destructive) {
                        RyllService.logout()
                        logged = false
                        parcels = []
                        pin = ""
                    }
                }
            }
        }
        .navigationTitle("菜鸟驿站")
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
        .task { if logged { await refresh() } }
        .sheet(isPresented: $showPin) {
            PinCodeSheet(pin: $pin)
        }
    }

    private func row(_ parcel: RyllParcel) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(parcel.station.isEmpty ? "驿站待取" : parcel.station)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if parcel.picked {
                    Text("已取").font(.caption2).foregroundColor(.secondary)
                } else if !parcel.pickupCode.isEmpty {
                    Text(parcel.pickupCode).font(.caption.weight(.semibold)).foregroundColor(Theme.palette[2])
                }
            }
            Text(parcel.id).font(.caption2).foregroundColor(.secondary)
            if !parcel.summary.isEmpty {
                Text(parcel.summary).font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
        }
    }

    // MARK: 登录

    private var loginForm: some View {
        Section {
            HStack(spacing: 10) {
                Group {
                    if let vcode {
                        Image(uiImage: vcode).resizable().scaledToFit()
                    } else {
                        Text("点右边取图").font(.caption).foregroundColor(.secondary)
                    }
                }
                .frame(width: 110, height: 40)
                .background(Color(.secondarySystemBackground))
                .onTapGesture { Task { await loadVcode() } }

                Button("换一张") { Task { await loadVcode() } }
                    .font(.caption)
            }
            TextField("图形验证码", text: $captcha)
                .keyboardType(.numberPad)
            TextField("手机号", text: $phone)
                .keyboardType(.numberPad)
            if !smsSent {
                Button("发送短信验证码") { Task { await sendSms() } }
                    .disabled(captcha.isEmpty || phone.count != 11)
            } else {
                TextField("短信验证码", text: $smsCode)
                    .keyboardType(.numberPad)
                Button("登录") { Task { await doLogin() } }
                    .disabled(smsCode.isEmpty)
            }
        } header: {
            Text("如意邻里登录")
        } footer: {
            Text("必须先按图片里的 4 位数字发短信，图形码错会发不出去。")
        }
    }

    private func loadVcode() async {
        errorText = nil
        do { vcode = try await RyllService.shared.vcode() } catch { errorText = error.localizedDescription }
    }

    private func sendSms() async {
        errorText = nil
        do {
            try await RyllService.shared.sendSms(phone: phone, code: captcha)
            smsSent = true
        } catch {
            errorText = error.localizedDescription
            await loadVcode()
        }
    }

    private func doLogin() async {
        errorText = nil
        do {
            try await RyllService.shared.login(phone: phone, smsCode: smsCode)
            logged = true
            pin = RyllService.pin
            smsSent = false
            captcha = ""
            smsCode = ""
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: 数据

    private func refresh() async {
        guard RyllService.ready else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            parcels = try await RyllService.shared.parcels()
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        if pin.isEmpty, let value = try? await RyllService.shared.fetchPin() {
            pin = value
            RyllService.pin = value
        }
    }
}

// MARK: - 详情

struct CainiaoDetailView: View {
    let parcel: RyllParcel

    @State private var detail: RyllDetail?
    @State private var tail = ""
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var hint: String?

    var body: some View {
        List {
            Section {
                if let detail {
                    if !detail.statusName.isEmpty {
                        LabeledContent("状态", value: detail.statusName)
                    }
                    if !detail.station.isEmpty {
                        LabeledContent("驿站", value: detail.station)
                    }
                    if !detail.pickupCode.isEmpty {
                        LabeledContent("取件码", value: detail.pickupCode)
                    }
                } else if isLoading {
                    HStack { ProgressView(); Text("查询中…").font(.footnote).foregroundColor(.secondary) }
                }
                LabeledContent("运单号", value: parcel.id)
            } header: {
                Text("包裹")
            }

            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundColor(.orange)
                }
            }

            if detail == nil || (detail?.pickupCode.isEmpty ?? true) {
                Section {
                    HStack {
                        TextField("手机后四位", text: $tail)
                            .keyboardType(.numberPad)
                        Button("验证取码") { Task { await verify() } }
                            .disabled(tail.count != 4)
                    }
                    if let hint {
                        Text(hint).font(.footnote).foregroundColor(.secondary)
                    }
                } footer: {
                    Text("不是本人号的单，要先过手机尾号验证，服务端才会把取件码带出来。")
                }
            }

            if let detail, !detail.tracks.isEmpty {
                Section {
                    ForEach(detail.tracks) { track in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(track.name).font(.caption.weight(.medium))
                                Spacer()
                                Text(track.time).font(.caption2).foregroundColor(.secondary)
                            }
                            Text(track.text).font(.caption2).foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("轨迹")
                }
            }
        }
        .navigationTitle("包裹详情")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            detail = try await RyllService.shared.detail(waybillNo: parcel.id)
            if detail == nil { errorText = "查不到这个单号" }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func verify() async {
        isLoading = true
        hint = nil
        defer { isLoading = false }
        do {
            let ok = try await RyllService.shared.verifyTail(waybillNo: parcel.id, lastFour: tail)
            if !ok {
                hint = "尾号不对，再核对一下"
                return
            }
            detail = try await RyllService.shared.detail(waybillNo: parcel.id)
            if detail?.pickupCode.isEmpty ?? true {
                hint = "验证过了但服务端没给码，可能是已签收的单"
            }
        } catch {
            hint = error.localizedDescription
        }
    }
}

// MARK: - 身份码

struct PinCodeSheet: View {
    @Binding var pin: String
    @Environment(\.dismiss) private var dismiss
    @State private var loading = false
    @State private var errorText: String?

    var body: some View {
        NavigationView {
            VStack(spacing: 14) {
                if let image = barcode(pin) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 110)
                } else {
                    Text(loading ? "取码…" : "还没有身份码").foregroundColor(.secondary)
                }
                if !pin.isEmpty {
                    Text(pin).font(.system(.footnote, design: .monospaced))
                }
                if let errorText {
                    Text(errorText).font(.footnote).foregroundColor(.orange)
                }
                Button("刷新身份码") { Task { await load() } }
                    .disabled(loading)
                Spacer()
            }
            .padding(20)
            .navigationTitle("身份码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .task { if pin.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let value = try await RyllService.shared.fetchPin()
            pin = value
            RyllService.pin = value
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func barcode(_ text: String) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter(name: "CICode128BarcodeGenerator")
        filter?.setValue(Data(text.utf8), forKey: "inputMessage")
        filter?.setValue(6, forKey: "inputQuietSpace")
        guard let output = filter?.outputImage?.transformed(by: CGAffineTransform(scaleX: 3, y: 3)) else { return nil }
        let context = CIContext()
        guard let cg = context.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
