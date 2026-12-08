import Foundation
import SwiftUI
import UIKit
import CoreImage

struct PddView: View {
    @State private var logged = PddService.ready
    @State private var phone = PddService.mobile
    @State private var smsCode = ""
    @State private var smsSent = false
    @State private var cooldown = 0

    @State private var parcels: [PddParcel] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var hint: String?
    @State private var code: String = ""
    @State private var showCode = false

    var body: some View {
        List {
            if !logged {
                Section {
                    TextField("手机号", text: $phone)
                        .keyboardType(.numberPad)
                    if !smsSent {
                        Button(cooldown > 0 ? String(cooldown) + "s 后重发" : "发送短信验证码") {
                            Task { await sendCode() }
                        }
                        .disabled(cooldown > 0 || phone.count != 11)
                    } else {
                        TextField("短信验证码", text: $smsCode)
                            .keyboardType(.numberPad)
                        Button("登录") { Task { await doLogin() } }
                            .disabled(smsCode.isEmpty)
                    }
                    if let errorText {
                        Text(errorText).font(.footnote).foregroundColor(.orange)
                    }
                } header: {
                    Text("拼多多登录")
                } footer: {
                    Text("与 App 同一条短信登录通道，登录后才能查到快递助手里的包裹。")
                }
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
                        Text("没有包裹").font(.footnote).foregroundColor(.secondary)
                    }
                    ForEach(parcels) { parcel in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(parcel.station).font(.subheadline.weight(.medium))
                                Spacer()
                                if !parcel.pickupCode.isEmpty {
                                    Text(parcel.pickupCode)
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(Theme.palette[2])
                                } else {
                                    Text(parcel.status).font(.caption2).foregroundColor(.secondary)
                                }
                            }
                            Text(parcel.id).font(.caption2).foregroundColor(.secondary)
                            if !parcel.summary.isEmpty {
                                Text(parcel.summary).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                            }
                            if !parcel.time.isEmpty {
                                Text(parcel.time).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("拼多多快递")
                } footer: {
                    Text("数据来自快递助手和多多驿站两个源合并，取件码以驿站那侧为准。")
                }

                Section {
                    Button {
                        Task { await loadCode() }
                    } label: {
                        HStack {
                            Text("我的身份码").foregroundColor(.primary)
                            Spacer()
                            if code.isEmpty { Text("生成").font(.caption).foregroundColor(.secondary) }
                        }
                    }
                    if let hint {
                        Text(hint).font(.footnote).foregroundColor(.secondary)
                    }
                } footer: {
                    Text("身份码几分钟有效，驿站扫码用，过期点一次刷新。")
                }

                Section {
                    Button("退出", role: .destructive) {
                        PddService.logout()
                        logged = false
                        parcels = []
                        code = ""
                    }
                }
            }
        }
        .navigationTitle("拼多多快递")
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
        .sheet(isPresented: $showCode) {
            PddCodeSheet(code: $code)
        }
    }

    private func sendCode() async {
        errorText = nil
        isLoading = true
        defer { isLoading = false }
        do {
            try await PddService.shared.sendCode(phone: phone)
            smsSent = true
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
        isLoading = true
        defer { isLoading = false }
        do {
            try await PddService.shared.login(phone: phone, code: smsCode)
            logged = true
            smsSent = false
            smsCode = ""
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func refresh() async {
        guard PddService.ready else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            parcels = try await PddService.shared.parcels()
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func loadCode() async {
        hint = nil
        do {
            code = try await PddService.shared.identityCode()
            showCode = true
        } catch {
            hint = error.localizedDescription
        }
    }
}

struct PddCodeSheet: View {
    @Binding var code: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            VStack(spacing: 14) {
                if let image = barcode(code) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 110)
                }
                Text(code).font(.system(.footnote, design: .monospaced))
                Spacer()
            }
            .padding(20)
            .navigationTitle("拼多多身份码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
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
