import SwiftUI

struct SeatView: View {
    @State private var configured = SeatConfig.ready
    @State private var linkInput = ""

    @State private var dayOffset = 0
    @State private var rooms: [SeatRoomInfo] = []
    @State private var plan: SeatPlan = .empty
    @State private var room: SeatRoomInfo?
    @State private var startSlot: SeatSlot?
    @State private var endSlot: SeatSlot?
    @State private var seatNum: String = ""
    @State private var salt: String = ""

    @State private var isLoading = false
    @State private var errorText: String?
    @State private var message: String?
    @State private var submitting = false

    private var day: String { Self.dayString(dayOffset) }

    private var rangeStart: SeatSlot? { startSlot }

    private var rangeEnd: SeatSlot? {
        guard let startSlot else { return nil }
        guard let endSlot else { return startSlot }
        return endSlot.start < startSlot.start ? startSlot : endSlot
    }

    private var availableSeats: [Int] {
        guard let start = rangeStart, let end = rangeEnd else { return [] }
        let startMs = SeatService.msAt(day: day, minutes: SeatService.minutes(start.start))
        let endMs = SeatService.msAt(day: day, minutes: SeatService.minutes(end.end))
        var out: [Int] = []
        for offset in 0..<plan.capacity {
            let seat = plan.startSeatNum + offset
            if plan.disabled.contains(seat) { continue }
            if plan.isBusy(seat: seat, startMs: startMs, endMs: endMs) { continue }
            out.append(seat)
        }
        return out
    }

    var body: some View {
        List {
            if !configured {
                configSection
            } else {
                daySection
                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.orange)
                    }
                }
                roomsSection
                if room != nil {
                    slotsSection
                    seatSection
                    submitSection
                }
                Section {
                    Button("重新配置预约入口", role: .destructive) {
                        SeatConfig.clear()
                        configured = false
                        rooms = []
                        room = nil
                        plan = .empty
                    }
                }
            }
        }
        .navigationTitle("座位预约")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if configured {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadRooms() }
                    } label: {
                        if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(isLoading)
                }
            }
        }
        .task { if configured && rooms.isEmpty { await loadRooms() } }
        .onChange(of: dayOffset) { _ in
            room = nil
            plan = .empty
            Task { await loadRooms() }
        }
    }

    // MARK: 配置

    private var configSection: some View {
        Section {
            TextField("粘贴座位预约页面链接", text: $linkInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("保存") {
                if SeatConfig.parse(linkInput) {
                    configured = true
                    errorText = nil
                    Task { await loadRooms() }
                } else {
                    errorText = "链接里没找到 seatId，请在「学习通 → 图书馆 → 座位预约」里打开一次，把地址复制过来"
                }
            }
        } header: {
            Text("预约点配置")
        } footer: {
            Text("超星座位预约是按学校/馆区分配编号的，不同学校 seatId 不同。把学习通里那座图书馆的预约链接粘进来一次就够，之后会记住。需要先在上一个页面登录学习通账号。")
        }
    }

    private var daySection: some View {
        Section {
            Picker("日期", selection: $dayOffset) {
                Text("今天").tag(0)
                Text("明天").tag(1)
                Text("后天").tag(2)
            }
            .pickerStyle(.segmented)
        }
    }

    private var roomsSection: some View {
        Section {
            if rooms.isEmpty && isLoading {
                HStack { ProgressView(); Text("加载房间…").font(.footnote).foregroundColor(.secondary) }
            }
            ForEach(rooms) { item in
                Button {
                    selectRoom(item)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.subheadline.weight(room?.id == item.id ? .semibold : .regular))
                            if !item.openText.isEmpty {
                                Text(item.openText).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        if item.capacity > 0 {
                            Text("\(item.capacity) 座").font(.caption2).foregroundColor(.secondary)
                        }
                        if room?.id == item.id {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.palette[0])
                        }
                    }
                }
                .foregroundColor(.primary)
            }
        } header: {
            Text("房间")
        }
    }

    private var slotsSection: some View {
        Section {
            if plan.slots.isEmpty && isLoading {
                Text("加载时段…").font(.footnote).foregroundColor(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 6)], spacing: 6) {
                ForEach(plan.slots) { slot in
                    slotChip(slot)
                }
            }
            .padding(.vertical, 2)
            if let start = rangeStart, let end = rangeEnd {
                Text("已选 \(start.start)-\(end.end)").font(.caption).foregroundColor(.secondary)
            }
        } header: {
            Text("时段（点两格选区间）")
        }
    }

    private func slotChip(_ slot: SeatSlot) -> some View {
        let selected = isSelected(slot)
        return Button {
            pick(slot)
        } label: {
            VStack(spacing: 1) {
                Text("\(slot.start)-\(slot.end)").font(.caption2.weight(.medium))
                Text(slot.paused ? "暂停" : (slot.freeSeats > 0 ? "空 \(slot.freeSeats)" : "满"))
                    .font(.system(size: 9))
                    .foregroundColor(selected ? .white.opacity(0.85) : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Theme.palette[0] : Color(.secondarySystemBackground)))
            .foregroundColor(selected ? .white : .primary)
            .opacity(slot.unavailable && !selected ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(slot.unavailable && !selected)
    }

    private var seatSection: some View {
        Section {
            if availableSeats.isEmpty {
                Text(rangeStart == nil ? "先选时段" : "这个时段没空座了")
                    .font(.footnote).foregroundColor(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 5)], spacing: 5) {
                    ForEach(availableSeats, id: \.self) { seat in
                        Button {
                            seatNum = String(seat)
                        } label: {
                            Text(String(seat))
                                .font(.caption2)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(seatNum == String(seat) ? Theme.palette[1] : Color(.tertiarySystemFill)))
                                .foregroundColor(seatNum == String(seat) ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text(seatNum.isEmpty ? "选座" : "选座（已选 \(seatNum) 号）")
        }
    }

    private var submitSection: some View {
        Section {
            Button {
                Task { await submit() }
            } label: {
                HStack {
                    if submitting { ProgressView().padding(.trailing, 6) }
                    Text(submitting ? "提交中…" : "提交预约")
                }
            }
            .disabled(submitting || seatNum.isEmpty || rangeStart == nil)
            if let message {
                Text(message).font(.footnote).foregroundColor(message.contains("成功") ? Theme.palette[2] : .orange)
            }
        } footer: {
            Text("服务端会校验页面会话与风控时间窗，失败时通常提示「页面停留过久」；次日号源一般在 22:00 之后放。")
        }
    }

    // MARK: 交互

    private func selectRoom(_ item: SeatRoomInfo) {
        room = item
        startSlot = nil
        endSlot = nil
        seatNum = ""
        message = nil
        Task { await openRoom(item) }
    }

    private func isSelected(_ slot: SeatSlot) -> Bool {
        guard let start = rangeStart, let end = rangeEnd else { return false }
        return slot.start >= start.start && slot.start <= end.start
    }

    private func pick(_ slot: SeatSlot) {
        if startSlot == nil || (startSlot != nil && endSlot != nil) {
            startSlot = slot
            endSlot = nil
        } else if let start = startSlot {
            if slot.start < start.start {
                startSlot = slot
                endSlot = nil
            } else {
                endSlot = slot
            }
        }
        seatNum = ""
    }

    private func loadRooms() async {
        guard SeatConfig.ready else { return }
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            rooms = try await SeatService.shared.rooms(day: day)
            if rooms.isEmpty { errorText = "这个日期没有可预约房间（可能未开放或需要换日期）" }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func openRoom(_ item: SeatRoomInfo) async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            plan = try await SeatService.shared.plan(roomId: item.id, day: day)
            if plan.slots.isEmpty {
                errorText = "这个房间当天没有可预约时段"
            }
            salt = (try? await SeatService.shared.prepare(roomId: item.id, day: day)) ?? ""
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func submit() async {
        guard let room, let start = rangeStart, let end = rangeEnd else { return }
        submitting = true
        message = nil
        defer { submitting = false }
        do {
            let result = try await SeatService.shared.submit(roomId: room.id, day: day,
                                                             start: start.start, end: end.end,
                                                             seatNum: seatNum, salt: salt)
            message = result
            if result.contains("成功") {
                salt = ""
                plan = try await SeatService.shared.plan(roomId: room.id, day: day)
            }
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: 日期

    static func dayString(_ offset: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        return formatter.string(from: date)
    }
}
