import SwiftUI

struct ScheduleView: View {
    @EnvironmentObject private var store: CourseStore
    @State private var week: Int = 1
    @State private var didInit = false
    @State private var selected: Course?
    @State private var showLogin = false

    private let timeColumnWidth: CGFloat = 40
    private let rowHeight: CGFloat = 56
    private let weekdayNames = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        VStack(spacing: 0) {
            weekBar
            weekdayHeader
            if store.courses.isEmpty {
                emptyState
            } else {
                grid
            }
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            guard !didInit else { return }
            didInit = true
            week = store.currentWeek
        }
        .sheet(item: $selected) { course in
            CourseDetailView(course: course, week: week)
        }
        .sheet(isPresented: $showLogin) {
            LoginView(onFinished: { showLogin = false }).environmentObject(store)
        }
    }

    // MARK: 顶部

    private var weekBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("第 \(week) 周").font(.headline)
                Text(store.semester.displayText).font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            HStack(spacing: 4) {
                stepButton(system: "chevron.left") { week = max(1, week - 1) }
                Text("\(week)/\(store.maxWeek)")
                    .font(.footnote.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(minWidth: 44)
                stepButton(system: "chevron.right") { week = min(store.maxWeek, week + 1) }
            }
            Button("本周") {
                week = store.currentWeek
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color(.secondarySystemBackground)))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.systemBackground))
    }

    private func stepButton(system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.footnote.weight(.semibold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            Text("节").font(.caption2).foregroundColor(.secondary).frame(width: timeColumnWidth)
            ForEach(0..<7, id: \.self) { index in
                Text(weekdayNames[index])
                    .font(.caption.weight(isToday(weekDay: index + 1) ? .bold : .regular))
                    .foregroundColor(isToday(weekDay: index + 1) ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
        .background(Color(.systemBackground))
    }

    private func isToday(weekDay: Int) -> Bool {
        week == store.currentWeek && todayWeekDay() == weekDay
    }

    private func todayWeekDay() -> Int {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: Date()) // 1 = 周日
        return ((weekday + 5) % 7) + 1
    }

    // MARK: 课表网格

    private var grid: some View {
        GeometryReader { geo in
            let columnWidth = (geo.size.width - timeColumnWidth) / 7
            ScrollView(.vertical, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    gridBackground(columnWidth: columnWidth)
                    sectionLabels
                    ForEach(coursesInWeek) { course in
                        courseBlock(course)
                            .frame(width: max(columnWidth - 6, 30),
                                   height: rowHeight * CGFloat(course.sectionCount) - 6,
                                   alignment: .topLeading)
                            .offset(x: timeColumnWidth + CGFloat(course.weekDay - 1) * columnWidth + 3,
                                    y: CGFloat(course.startSection - 1) * rowHeight + 3)
                            .onTapGesture { selected = course }
                    }
                }
                .frame(height: rowHeight * CGFloat(SectionTimes.all.count), alignment: .topLeading)
            }
        }
    }

    private var coursesInWeek: [Course] {
        store.courses(week: week)
    }

    private func gridBackground(columnWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<SectionTimes.all.count, id: \.self) { _ in
                HStack(spacing: 0) {
                    Color.clear.frame(width: timeColumnWidth)
                    ForEach(0..<7, id: \.self) { _ in
                        Rectangle()
                            .fill(Color(.systemBackground))
                            .frame(width: columnWidth)
                            .overlay(
                                Rectangle().stroke(Color(.separator).opacity(0.35), lineWidth: 0.5)
                            )
                    }
                }
                .frame(height: rowHeight)
            }
        }
    }

    private var sectionLabels: some View {
        VStack(spacing: 0) {
            ForEach(SectionTimes.all) { period in
                VStack(spacing: 1) {
                    Text("\(period.index)")
                        .font(.system(size: 11, weight: .semibold))
                    Text(period.startText)
                        .font(.system(size: 8))
                        .foregroundColor(.secondary)
                }
                .frame(width: timeColumnWidth, height: rowHeight)
            }
        }
    }

    private func courseBlock(_ course: Course) -> some View {
        let color = Theme.color(for: course.name)
        return VStack(alignment: .leading, spacing: 2) {
            Text(course.name)
                .font(.system(size: 9.5, weight: .semibold))
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if !course.place.isEmpty {
                Text(course.place)
                    .font(.system(size: 8))
                    .lineLimit(2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(color.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(color.opacity(0.55), lineWidth: 0.7)
        )
    }

    // MARK: 空态

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "calendar")
                .font(.system(size: 44))
                .foregroundColor(.secondary)
            Text("还没有课表").font(.headline)
            Text("登录教务系统后自动同步本学期课表").font(.footnote).foregroundColor(.secondary)
            Button {
                showLogin = true
            } label: {
                Text("去登录")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Color.accentColor))
                    .foregroundColor(.white)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }
}

// MARK: - 课程详情

struct CourseDetailView: View {
    let course: Course
    let week: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Theme.color(for: course.name))
                            .frame(width: 6, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(course.name).font(.title3.bold())
                            Text(course.teacher.isEmpty ? "教师未填" : course.teacher)
                                .font(.footnote).foregroundColor(.secondary)
                        }
                    }

                    VStack(spacing: 0) {
                        infoRow("时间", "\(course.weekDayName) \(course.sectionText) · \(SectionTimes.startText(course.startSection))-\(SectionTimes.endText(course.endSection))")
                        Divider()
                        infoRow("地点", course.place.isEmpty ? "未填" : course.place)
                        Divider()
                        infoRow("周次", course.weeksText.isEmpty ? "每周" : course.weeksText)
                        if !course.campus.isEmpty {
                            Divider()
                            infoRow("校区", course.campus)
                        }
                        Divider()
                        infoRow("本周", course.active(week: week) ? "第 \(week) 周上课" : "第 \(week) 周不上课")
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground)))

                    Spacer(minLength: 0)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("课程详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).font(.footnote).foregroundColor(.secondary).frame(width: 48, alignment: .leading)
            Text(value).font(.footnote)
            Spacer(minLength: 0)
        }
        .padding(12)
    }
}
