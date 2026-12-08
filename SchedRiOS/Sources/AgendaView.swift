import SwiftUI

struct AgendaView: View {
    @EnvironmentObject private var store: CourseStore
    @State private var isSyncing = false
    @State private var errorText: String?
    @State private var showLogin = false

    private var todayWeekDay: Int {
        let weekday = Calendar.current.component(.weekday, from: Date())
        return ((weekday + 5) % 7) + 1
    }

    private var todayCourses: [Course] {
        store.courses(week: store.currentWeek, weekDay: todayWeekDay)
    }

    private var tomorrowCourses: [Course] {
        let next = (todayWeekDay % 7) + 1
        let nextWeek = next == 1 ? store.currentWeek + 1 : store.currentWeek
        return store.courses(week: nextWeek, weekDay: next)
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    dateHeader
                    if store.courses.isEmpty {
                        emptyPrompt
                    } else {
                        nextCard
                        todayList
                        tomorrowBlock
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarHidden(true)
            .refreshable { await sync() }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showLogin) {
            LoginView(onFinished: { showLogin = false }).environmentObject(store)
        }
        .alert("同步失败", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("知道了", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    // MARK: 头部

    private var dateHeader: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.dayFormatter.string(from: Date()))
                    .font(.system(size: 13)).foregroundColor(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("第 \(store.currentWeek) 周").font(.system(size: 26, weight: .bold))
                    Text(weekDayText(todayWeekDay)).font(.system(size: 15)).foregroundColor(.secondary)
                }
                Text(store.semester.displayText).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Button {
                Task { await sync() }
            } label: {
                Image(systemName: isSyncing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(.secondarySystemBackground)))
            }
            .disabled(isSyncing)
        }
        .padding(.top, 12)
    }

    private func weekDayText(_ day: Int) -> String {
        ["周一", "周二", "周三", "周四", "周五", "周六", "周日"][min(max(day - 1, 0), 6)]
    }

    // MARK: 下一节

    private var currentMinutes: Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    private func minutes(_ text: String) -> Int {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return 0 }
        return parts[0] * 60 + parts[1]
    }

    private var upcoming: Course? {
        todayCourses.first { minutes(SectionTimes.endText($0.endSection)) > currentMinutes }
    }

    private var ongoing: Course? {
        todayCourses.first {
            minutes(SectionTimes.startText($0.startSection)) <= currentMinutes
                && minutes(SectionTimes.endText($0.endSection)) > currentMinutes
        }
    }

    private var nextCard: some View {
        Group {
            if let course = ongoing ?? upcoming {
                let isNow = ongoing != nil
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(isNow ? "正在上课" : "下一节")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                            .foregroundColor(.accentColor)
                        Spacer()
                        Text("\(SectionTimes.startText(course.startSection))-\(SectionTimes.endText(course.endSection))")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    Text(course.name).font(.system(size: 19, weight: .semibold))
                    HStack(spacing: 10) {
                        Label(course.place.isEmpty ? "地点未填" : course.place, systemImage: "mappin.and.ellipse")
                        Label(course.sectionText, systemImage: "clock")
                    }
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.color(for: course.name).opacity(0.35), lineWidth: 1))
            } else {
                Text("今天的课已经全部结束")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground)))
            }
        }
    }

    // MARK: 今日课程

    private var todayList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("今天 · \(todayCourses.count) 节课").font(.system(size: 13, weight: .semibold)).foregroundColor(.secondary)
            if todayCourses.isEmpty {
                Text("今天没课").font(.footnote).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
            } else {
                ForEach(todayCourses) { course in
                    courseRow(course)
                }
            }
        }
    }

    private func courseRow(_ course: Course) -> some View {
        let color = Theme.color(for: course.name)
        let past = minutes(SectionTimes.endText(course.endSection)) <= currentMinutes
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(SectionTimes.startText(course.startSection))
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                Text(SectionTimes.endText(course.endSection))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(.secondary)
            }
            .frame(width: 42, alignment: .leading)

            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(course.name).font(.system(size: 15, weight: .medium))
                Text([course.place, course.teacher].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground)))
        .opacity(past ? 0.55 : 1)
    }

    private var tomorrowBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("明天").font(.system(size: 13, weight: .semibold)).foregroundColor(.secondary)
            if tomorrowCourses.isEmpty {
                Text("明天没课").font(.footnote).foregroundColor(.secondary)
            } else {
                ForEach(tomorrowCourses) { course in
                    HStack(spacing: 10) {
                        Text(SectionTimes.startText(course.startSection))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundColor(.secondary)
                            .frame(width: 40, alignment: .leading)
                        Text(course.name).font(.system(size: 13))
                        Spacer(minLength: 0)
                        Text(course.place).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground)))
    }

    // MARK: 空态与同步

    private var emptyPrompt: some View {
        VStack(spacing: 14) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 40)).foregroundColor(.secondary)
            Text("登录教务后开始使用").font(.headline)
            Text("课表、日程都会自动生成").font(.footnote).foregroundColor(.secondary)
            Button {
                showLogin = true
            } label: {
                Text("登录教务系统")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 22).padding(.vertical, 10)
                    .background(Capsule().fill(Color.accentColor))
                    .foregroundColor(.white)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    @MainActor
    private func sync() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let raw = try await URPService.shared.fetchScheduleRaw()
            let parsed = try URPParser.parse(data: raw)
            guard !parsed.isEmpty else { throw URPError.server("课表为空") }
            var semester = store.semester
            if semester.startDate == nil { semester.startDate = semester.estimatedStart }
            store.apply(courses: parsed, semester: semester, account: store.account)
        } catch {
            errorText = error.localizedDescription
            if let urpError = error as? URPError, case .sessionInvalid = urpError {
                store.markLoggedIn(false)
                showLogin = true
            }
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()
}
