import Foundation

// MARK: - 课程

struct Course: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var teacher: String
    var place: String
    var campus: String
    var weeksText: String
    var weeks: [Int]
    var weekDay: Int          // 1 = 周一 … 7 = 周日
    var startSection: Int     // 第几节开始
    var endSection: Int       // 第几节结束

    init(id: String = UUID().uuidString,
         name: String,
         teacher: String = "",
         place: String = "",
         campus: String = "",
         weeksText: String = "",
         weeks: [Int] = [],
         weekDay: Int,
         startSection: Int,
         endSection: Int) {
        self.id = id
        self.name = name
        self.teacher = teacher
        self.place = place
        self.campus = campus
        self.weeksText = weeksText
        self.weeks = weeks
        self.weekDay = weekDay
        self.startSection = startSection
        self.endSection = endSection
    }

    var sectionCount: Int { max(1, endSection - startSection + 1) }

    var sectionText: String {
        startSection == endSection ? "第 \(startSection) 节" : "第 \(startSection)-\(endSection) 节"
    }

    var weekDayName: String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let i = min(max(weekDay - 1, 0), 6)
        return names[i]
    }

    /// weeks 为空视为「每周都上」，避免解析异常时整门课被吞掉。
    func active(week: Int) -> Bool {
        weeks.isEmpty || weeks.contains(week)
    }

    func active(on date: Date, semester: Semester, calendar: Calendar = .current) -> Bool {
        let week = WeekCalculator.weekNumber(on: date, startDate: semester.effectiveStart, calendar: calendar)
        return active(week: week)
    }
}

// MARK: - 学期

struct Semester: Codable, Equatable {
    var year: Int
    var term: Int          // 1 = 第一学期，2 = 第二学期
    var startDate: Date?   // 第一周周一 00:00

    static var guess: Semester {
        let calendar = Calendar(identifier: .gregorian)
        let comps = calendar.dateComponents([.year, .month], from: Date())
        let year = comps.year ?? 2026
        let month = comps.month ?? 9
        // 8 月及以后属当年秋季学期，2-7 月属上一学年春季学期，1 月仍是秋季学期
        if month >= 8 {
            return Semester(year: year, term: 1, startDate: nil)
        } else if month == 1 {
            return Semester(year: year - 1, term: 1, startDate: nil)
        } else {
            return Semester(year: year - 1, term: 2, startDate: nil)
        }
    }

    /// 用户没设开学日期时的估算：秋季按 9 月 1 日所在周一，春季按 2 月 17 日所在周一
    var estimatedStart: Date {
        var comps = DateComponents()
        comps.year = term == 1 ? year : year + 1
        comps.month = term == 1 ? 9 : 2
        comps.day = term == 1 ? 1 : 17
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: comps) else { return Date() }
        return WeekCalculator.monday(of: date, calendar: calendar)
    }

    var effectiveStart: Date { startDate ?? estimatedStart }

    var displayText: String {
        let termName = term == 2 ? "第二学期" : "第一学期"
        return "\(year)-\(year + 1) 学年 · \(termName)"
    }
}

// MARK: - 节次时间

struct PeriodTime: Identifiable {
    var id: Int { index }
    let index: Int
    let start: (Int, Int)
    let end: (Int, Int)

    var startText: String { String(format: "%02d:%02d", start.0, start.1) }
    var endText: String { String(format: "%02d:%02d", end.0, end.1) }
}

enum SectionTimes {
    /// 与 Android 端 defaultPeriodTimes() 保持一致
    static let all: [PeriodTime] = [
        PeriodTime(index: 1, start: (8, 0), end: (8, 40)),
        PeriodTime(index: 2, start: (8, 45), end: (9, 25)),
        PeriodTime(index: 3, start: (9, 35), end: (10, 15)),
        PeriodTime(index: 4, start: (10, 25), end: (11, 5)),
        PeriodTime(index: 5, start: (11, 10), end: (11, 50)),
        PeriodTime(index: 6, start: (14, 30), end: (15, 10)),
        PeriodTime(index: 7, start: (15, 15), end: (15, 55)),
        PeriodTime(index: 8, start: (16, 5), end: (16, 45)),
        PeriodTime(index: 9, start: (16, 50), end: (17, 30)),
        PeriodTime(index: 10, start: (19, 30), end: (20, 10))
    ]

    static func period(_ index: Int) -> PeriodTime? {
        all.first { $0.index == index }
    }

    static func startText(_ index: Int) -> String {
        period(index)?.startText ?? ""
    }

    static func endText(_ index: Int) -> String {
        period(index)?.endText ?? ""
    }
}

// MARK: - 周次计算

enum WeekCalculator {
    static func startOfDay(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    /// 取某个日期所在周的周一 00:00
    static func monday(of date: Date, calendar: Calendar = .current) -> Date {
        var cal = calendar
        cal.firstWeekday = 2
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return cal.date(from: comps).map { cal.startOfDay(for: $0) } ?? cal.startOfDay(for: date)
    }

    /// 距离第一周周一多少周，第 1 周返回 1
    static func weekNumber(on date: Date, startDate: Date, calendar: Calendar = .current) -> Int {
        let from = startOfDay(monday(of: startDate, calendar: calendar), calendar: calendar)
        let to = startOfDay(date, calendar: calendar)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        return Int(floor(Double(days) / 7.0)) + 1
    }

    static func currentWeek(startDate: Date?) -> Int {
        guard let start = startDate else { return 1 }
        let week = weekNumber(on: Date(), startDate: start)
        return max(1, week)
    }

    static func date(week: Int, weekDay: Int, startDate: Date, calendar: Calendar = .current) -> Date {
        let monday = startOfDay(monday(of: startDate, calendar: calendar), calendar: calendar)
        let offset = (week - 1) * 7 + max(0, weekDay - 1)
        return calendar.date(byAdding: .day, value: offset, to: monday) ?? monday
    }
}
