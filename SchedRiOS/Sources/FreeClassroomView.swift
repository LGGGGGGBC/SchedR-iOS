import SwiftUI

struct FreeClassroomView: View {
    private static let campuses: [(no: String, name: String)] = [
        ("02", "东区"), ("01", "西区"), ("03", "北区"), ("04", "师范大学校区")
    ]
    private static let days: [(value: Int, label: String)] = [(0, "今天"), (1, "明天"), (2, "后天")]
    private static let groups: [ClosedRange<Int>] = [1...2, 3...4, 5...6, 7...8, 9...10]

    @State private var campusIndex = 0
    @State private var dayplus = 0
    @State private var startGroup = 0
    @State private var endGroup = 0
    @State private var buildings: [FreeBuilding] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var lastKey = ""

    private var range: ClosedRange<Int> {
        endGroup < startGroup ? startGroup...startGroup : startGroup...endGroup
    }

    private var sections: String {
        range.flatMap { Array(Self.groups[$0]) }.map(String.init).joined(separator: ",")
    }

    private var rangeLabel: String {
        let first = Self.groups[range.lowerBound].lowerBound
        let last = Self.groups[range.upperBound].upperBound
        return "\(first)-\(last) 节"
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()
            content
        }
        .navigationTitle("空闲教室")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load(force: true) }
                } label: {
                    if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(isLoading)
            }
        }
        .task { await load(force: false) }
        .onChange(of: campusIndex) { _ in Task { await load(force: true) } }
        .onChange(of: dayplus) { _ in Task { await load(force: true) } }
        .onChange(of: startGroup) { _ in Task { await load(force: false) } }
        .onChange(of: endGroup) { _ in Task { await load(force: false) } }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(Self.campuses.indices, id: \.self) { index in
                    Button(Self.campuses[index].name) { campusIndex = index }
                }
            } label: {
                pill("校区 · " + Self.campuses[campusIndex].name)
            }

            Menu {
                ForEach(Self.days, id: \.value) { item in
                    Button(item.label) { dayplus = item.value }
                }
            } label: {
                pill(Self.days.first { $0.value == dayplus }?.label ?? "今天")
            }

            Menu {
                Section("开始") {
                    ForEach(Self.groups.indices, id: \.self) { index in
                        Button("第 \(Self.groups[index].lowerBound)-\(Self.groups[index].upperBound) 节") {
                            startGroup = index
                            if endGroup < startGroup { endGroup = startGroup }
                        }
                    }
                }
                Section("结束") {
                    ForEach(Self.groups.indices, id: \.self) { index in
                        Button("第 \(Self.groups[index].lowerBound)-\(Self.groups[index].upperBound) 节") {
                            endGroup = index
                            if startGroup > endGroup { startGroup = endGroup }
                        }
                    }
                }
            } label: {
                pill(rangeLabel)
            }
            Spacer()
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.vertical, 10)
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color(.secondarySystemBackground)))
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && buildings.isEmpty {
            VStack {
                ProgressView()
                Text("查询中…").font(.footnote).foregroundColor(.secondary).padding(.top, 6)
                Spacer()
            }
            .padding(.top, 40)
        } else if let errorText, buildings.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                Text(errorText).font(.footnote).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") { Task { await load(force: true) } }
                    .buttonStyle(.bordered)
                Spacer()
            }
            .padding(24)
        } else if buildings.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "door.left.hand.closed").foregroundColor(.secondary)
                Text("这个时间段没有空闲教室").font(.footnote).foregroundColor(.secondary)
                Spacer()
            }
            .padding(.top, 40)
        } else {
            List {
                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.orange)
                    }
                }
                ForEach(buildings) { building in
                    Section {
                        roomGrid(building.rooms)
                    } header: {
                        HStack {
                            Text(building.name.isEmpty ? building.no : building.name)
                            Spacer()
                            Text("\(building.rooms.count) 间")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func roomGrid(_ rooms: [FreeRoom]) -> some View {
        let columns = [GridItem(.adaptive(minimum: 64), spacing: 6)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(rooms) { room in
                VStack(spacing: 1) {
                    Text(room.classroom)
                        .font(.caption.weight(.medium))
                    if !room.seats.isEmpty {
                        Text(room.seats + " 座").font(.system(size: 9)).foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.palette[2].opacity(0.12)))
            }
        }
        .padding(.vertical, 2)
    }

    private func load(force: Bool) async {
        let key = "\(campusIndex)|\(sections)|\(dayplus)"
        if !force && key == lastKey { return }
        lastKey = key
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        let campus = Self.campuses[campusIndex]
        do {
            let result = try await URPService.shared.fetchFreeClassrooms(campusNo: campus.no,
                                                                        campusName: campus.name,
                                                                        sections: sections,
                                                                        dayplus: dayplus,
                                                                        needSwitch: true)
            buildings = result
                .map { building in
                    var copy = building
                    copy.rooms = building.rooms.sorted { lhs, rhs in
                        let l = lhs.classroom, r = rhs.classroom
                        let lPrefix = l.prefix { $0.isLetter }.uppercased()
                        let rPrefix = r.prefix { $0.isLetter }.uppercased()
                        if lPrefix != rPrefix {
                            return lPrefix.isEmpty ? false : (rPrefix.isEmpty ? true : lPrefix < rPrefix)
                        }
                        let lFloor = Int(lhs.floor) ?? 0, rFloor = Int(rhs.floor) ?? 0
                        if lFloor != rFloor { return lFloor < rFloor }
                        return l < r
                    }
                    return copy
                }
                .sorted { $0.name < $1.name }
        } catch let error as URPError {
            if case .sessionInvalid = error {
                errorText = "登录状态已失效，请到「我的」重新登录后再试"
            } else {
                errorText = error.localizedDescription
            }
            buildings = []
        } catch {
            errorText = error.localizedDescription
            buildings = []
        }
    }
}
