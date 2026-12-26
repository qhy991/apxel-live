import Foundation

struct CalendarPlan {
    private static let hours = [12, 20]
    private static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }()
    private static let minute: DateFormatter = {
        let value = DateFormatter()
        value.locale = Locale(identifier: "en_US_POSIX")
        value.calendar = calendar
        value.timeZone = calendar.timeZone
        value.dateFormat = "yyyy-MM-dd HH:mm"
        return value
    }()

    private let jobs: URL
    private let account: String
    private let observed: [String: Int]
    private let observedSlots: Set<String>

    init(jobs: URL, account: String, observed: [String: Int] = [:], observedSlots: Set<String> = []) {
        self.jobs = jobs.resolvingSymlinksInPath()
        self.account = account
        self.observed = observed
        self.observedSlots = observedSlots
    }

    func next(ordinal: Int = 0, now: Date = Date()) throws -> String? {
        guard ordinal >= 0 else { throw DeskError("排期序号无效。") }
        return try availability(now).slots.dropFirst(ordinal).first
    }

    func requireAvailable(_ slot: String?, now: Date = Date()) throws {
        let available = try availability(now)
        if let slot {
            guard available.slots.contains(slot) else { throw DeskError("定时发布时段已失效或已被占用。") }
        } else if available.todayFull {
            throw DeskError("今日发布已达上限。")
        }
    }

    private func availability(_ now: Date) throws -> (todayFull: Bool, slots: [String]) {
        let used = try attempts()
        let calendar = Self.calendar
        let today = calendar.startOfDay(for: now)
        func remaining(_ date: Date) -> Int {
            let day = String(Self.minute.string(from: date).prefix(10))
            return Self.hours.count - max(used[day]?.count ?? 0, observed[day] ?? 0)
        }
        let earliest = now.addingTimeInterval(2 * 3600)
        let latest = calendar.date(byAdding: .day, value: 7, to: now)!
        var slots = [String]()
        for offset in 0...7 {
            let date = calendar.date(byAdding: .day, value: offset, to: today)!
            var free = remaining(date)
            for hour in Self.hours where free > 0 {
                let candidate = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date)!
                guard candidate >= earliest, candidate <= latest else { continue }
                let text = Self.minute.string(from: candidate)
                guard used[String(text.prefix(10))]?.contains(text) != true else { continue }
                slots.append(text)
                free -= 1
            }
        }
        return (remaining(today) <= 0, slots)
    }

    private struct Receipt: Decodable {
        let account, sourceDigest, time: String
        let scheduledFor: String?
    }

    private func attempts() throws -> [String: [String]] {
        let invalid = DeskError("无法核实历史发布次数，请检查提交标记和回执。")
        func day(_ text: String) throws -> String {
            guard let date = Self.minute.date(from: text), Self.minute.string(from: date) == text else { throw invalid }
            return String(text.prefix(10))
        }
        guard !account.isEmpty else { throw invalid }
        for (date, count) in observed {
            guard count >= 0, try day(date + " 00:00") == date else { throw invalid }
        }
        let iso = ISO8601DateFormatter()
        var used = [String: [String]]()
        // A marker precedes the click. An interrupted attempt still consumes its slot.
        for name in try FileManager.default.contentsOfDirectory(atPath: jobs.path) where name.hasSuffix(".submitted") {
            let marker = jobs.appendingPathComponent(name)
            guard name.wholeMatch(of: #/[a-f0-9]{64}\.submitted/#) != nil,
                  marker.resolvingSymlinksInPath().path == marker.path,
                  let folder = try? String(contentsOf: marker, encoding: .utf8),
                  folder.wholeMatch(of: #/job\.[A-Za-z0-9_-]+/#) != nil else { throw invalid }
            let url = jobs.appendingPathComponent(folder).appendingPathComponent("receipt.json")
            guard url.resolvingSymlinksInPath().path == url.path,
                  let data = try? Data(contentsOf: url),
                  let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
                  receipt.sourceDigest + ".submitted" == name, !receipt.account.isEmpty,
                  let time = iso.date(from: receipt.time), iso.string(from: time) == receipt.time else { throw invalid }
            guard receipt.account == account else { continue }
            let text = receipt.scheduledFor ?? Self.minute.string(from: time)
            used[try day(text), default: []].append(text)
        }
        for text in observedSlots {
            let key = try day(text)
            if used[key]?.contains(text) != true { used[key, default: []].append(text) }
        }
        return used
    }
}
