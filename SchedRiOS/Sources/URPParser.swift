import Foundation

/// 把 URP 课表接口返回的 JSON 归一化成 App 的 Course。
/// 字段名照抄 Android 端 urp_bridge.py 的解析逻辑（URP 同一字段有多种拼写）。
enum URPParser {

    static func parse(data: Data) throws -> [Course] {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []),
              let root = object as? [String: Any] else {
            throw URPError.server("课表 JSON 解析失败")
        }
        return merge(parseCourses(in: root))
    }

    // MARK: 课程组

    /// xkxx 形如 [ {课程键: 课程dict, ...} ]，也兼容 dateList[0].selectCourseList
    private static func courseGroups(in root: [String: Any]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        if let xkxx = root["xkxx"] as? [[String: Any]] {
            for group in xkxx {
                for value in group.values {
                    if let dict = value as? [String: Any] {
                        result.append(dict)
                    }
                }
            }
        }
        if result.isEmpty, let dateList = root["dateList"] as? [[String: Any]] {
            for day in dateList {
                if let list = day["selectCourseList"] as? [[String: Any]] {
                    result.append(contentsOf: list)
                }
            }
        }
        return result
    }

    private static func parseCourses(in root: [String: Any]) -> [Course] {
        var result: [Course] = []

        for course in courseGroups(in: root) {
            let name = string(course, "courseName", "coureName", "course_name")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { continue }

            let courseTeacher = string(course, "attendClassTeacher", "courseTeacher")
                .replacingOccurrences(of: "*", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let courseWeeksText = string(course, "skzcs")

            guard let slots = course["timeAndPlaceList"] as? [[String: Any]], !slots.isEmpty else {
                // 实习/实验等没有排课信息，课表上无法定位
                continue
            }

            for slot in slots {
                guard let day = integer(slot, "classDay", "weekDay", "dayOfWeek"), (1...7).contains(day) else {
                    continue
                }

                let start = integer(slot, "classSessions", "startUnit", "startSection") ?? 1
                let span = integer(slot, "continuingSession", "continuingSessions", "step") ?? 1
                let end = start + max(span, 1) - 1

                var weekList = URPParser.weeks(fromBitmap: string(slot, "classWeek"))
                var weekText = string(slot, "weekDescription").trimmingCharacters(in: .whitespacesAndNewlines)
                if weekList.isEmpty {
                    weekList = URPParser.weeks(fromText: weekText)
                    if weekList.isEmpty { weekList = URPParser.weeks(fromText: courseWeeksText) }
                }
                if weekList.isEmpty && weekText.isEmpty {
                    weekText = "每周"
                }
                if weekText.isEmpty {
                    weekText = URPParser.weeksText(from: weekList)
                }

                let building = string(slot, "teachingBuildingName").trimmingCharacters(in: .whitespacesAndNewlines)
                let room = string(slot, "classroomName").trimmingCharacters(in: .whitespacesAndNewlines)
                let place = (building.isEmpty || room.isEmpty) ? (room.isEmpty ? building : room) : building + room

                let teacher = string(slot, "courseTeacher").isEmpty
                    ? courseTeacher
                    : string(slot, "courseTeacher").trimmingCharacters(in: .whitespacesAndNewlines)

                result.append(Course(name: name,
                                     teacher: teacher,
                                     place: place,
                                     campus: string(slot, "campusName").trimmingCharacters(in: .whitespacesAndNewlines),
                                     weeksText: weekText,
                                     weeks: weekList,
                                     weekDay: day,
                                     startSection: start,
                                     endSection: end))
            }
        }
        return result
    }

    // MARK: 周次

    /// "0011111111110000" → [3,4,…]（第 1 位对应第 1 周）
    static func weeks(fromBitmap bitmap: String) -> [Int] {
        var result: [Int] = []
        for (index, char) in bitmap.enumerated() where char == "1" {
            result.append(index + 1)
        }
        return result
    }

    /// "1-16周" / "1-16周(单)" / "2-18双周" / "1,3,5-9周"
    static func weeks(fromText text: String) -> [Int] {
        guard !text.isEmpty else { return [] }
        let cleaned = text
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "；", with: ";")
            .replacingOccurrences(of: " ", with: "")
        let oddOnly = cleaned.contains("单")
        let evenOnly = cleaned.contains("双")

        var result = Set<Int>()
        for chunk in cleaned.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let numbers = chunk.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            if numbers.isEmpty { continue }

            let hasRange = chunk.contains("-") || chunk.contains("~") || chunk.contains("至")
            if numbers.count >= 2 && hasRange {
                let low = min(numbers[0], numbers[1])
                let high = max(numbers[0], numbers[1])
                if low <= high {
                    for week in low...high { result.insert(week) }
                }
            } else {
                numbers.forEach { result.insert($0) }
            }
        }

        var filtered = result.sorted()
        if oddOnly { filtered = filtered.filter { $0 % 2 == 1 } }
        if evenOnly { filtered = filtered.filter { $0 % 2 == 0 } }
        return filtered
    }

    /// [1,2,3,5] → "1-3,5周"
    static func weeksText(from weeks: [Int]) -> String {
        guard !weeks.isEmpty else { return "" }
        let sorted = Array(Set(weeks)).sorted()
        var ranges: [(Int, Int)] = []
        var low = sorted[0]
        var high = sorted[0]
        for week in sorted.dropFirst() {
            if week == high + 1 {
                high = week
            } else {
                ranges.append((low, high))
                low = week
                high = week
            }
        }
        ranges.append((low, high))

        let parts = ranges.map { $0.0 == $0.1 ? "\($0.0)" : "\($0.0)-\($0.1)" }
        var text = parts.joined(separator: ",") + "周"
        if sorted.count > 3 && sorted.allSatisfy({ $0 % 2 == 1 }) {
            text += "(单)"
        } else if sorted.count > 3 && sorted.allSatisfy({ $0 % 2 == 0 }) {
            text += "(双)"
        }
        return text
    }

    // MARK: 连堂合并

    /// 教务下发的是单节粒度，1-2 节会拆成两条。按「课名+星期+周次+地点+教师」分组后合并相邻节次。
    static func merge(_ courses: [Course]) -> [Course] {
        var groups: [String: [Course]] = [:]
        for course in courses {
            let key = [course.name, "\(course.weekDay)", course.place, course.teacher,
                       course.weeksText, course.campus].joined(separator: "|")
            groups[key, default: []].append(course)
        }

        var result: [Course] = []
        for (_, group) in groups {
            let sorted = group.sorted { $0.startSection < $1.startSection }
            var queue = sorted
            var merged: [Course] = []
            while !queue.isEmpty {
                var current = queue.removeFirst()
                while let next = queue.first, next.startSection == current.endSection + 1 {
                    current.endSection = next.endSection
                    queue.removeFirst()
                }
                merged.append(current)
            }
            result.append(contentsOf: merged)
        }
        return result.sorted { lhs, rhs in
            if lhs.weekDay != rhs.weekDay { return lhs.weekDay < rhs.weekDay }
            return lhs.startSection < rhs.startSection
        }
    }

    // MARK: 取值

    private static func raw(_ dict: [String: Any], _ keys: [String]) -> Any? {
        for key in keys {
            if let value = dict[key], !(value is NSNull) {
                if let text = value as? String, text.isEmpty { continue }
                return value
            }
        }
        return nil
    }

    static func string(_ dict: [String: Any], _ keys: String...) -> String {
        if let text = raw(dict, keys) as? String { return text }
        if let number = raw(dict, keys) as? NSNumber { return number.stringValue }
        return ""
    }

    static func integer(_ dict: [String: Any], _ keys: String...) -> Int? {
        if let number = raw(dict, keys) as? NSNumber { return number.intValue }
        if let text = raw(dict, keys) as? String { return Int(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}
