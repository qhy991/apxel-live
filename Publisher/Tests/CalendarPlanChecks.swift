import Foundation

@main struct CalendarPlanChecks {
    static func main() throws {
        let jobs = URL(fileURLWithPath: "build").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: jobs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: jobs) }
        let morning = ISO8601DateFormatter().date(from: "2026-12-26T02:00:00Z")!
        let noon = "2026-12-26 12:00"
        let evening = "2026-12-26 20:00"
        let tomorrow = "2026-12-27 12:00"
        let plan = CalendarPlan(jobs: jobs, account: "test")

        func check(_ actual: String?, _ expected: String?, line: Int = #line) throws {
            guard actual == expected else {
                throw DeskError("line \(line): expected \(expected ?? "none"), got \(actual ?? "none")")
            }
        }
        func refused(line: Int = #line, _ body: () throws -> Void) throws {
            do { try body() } catch is DeskError { return }
            throw DeskError("expected refusal on line \(line)")
        }
        func attempt(_ letter: String, at slot: String?, account: String = "test", mark: Bool = true) throws {
            let digest = String(repeating: letter, count: 64)
            let name = "job." + letter + (mark ? "" : "-copy")
            let folder = jobs.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            var receipt = ["sourceDigest": digest, "account": account, "state": "verified",
                           "time": "2026-12-25T16:01:00Z"]
            receipt["scheduledFor"] = slot
            try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent("receipt.json"))
            if mark { try Data(name.utf8).write(to: jobs.appendingPathComponent(digest + ".submitted")) }
        }

        try check(plan.next(now: morning), noon)
        try check(plan.next(now: morning.addingTimeInterval(1)), evening)
        try check(plan.next(ordinal: 2, now: morning), tomorrow)
        let night = morning.addingTimeInterval(10 * 3600)
        try check(plan.next(ordinal: 13, now: night), "2027-01-02 20:00")
        try check(plan.next(ordinal: 14, now: night), nil)
        try check(plan.next(ordinal: 13, now: night.addingTimeInterval(-1)), nil)
        try refused { try plan.requireAvailable(noon, now: morning.addingTimeInterval(1)) }
        let full = CalendarPlan(jobs: jobs, account: "test", observed: ["2026-12-26": 2])
        try check(full.next(now: morning), tomorrow)
        try refused { try full.requireAvailable(nil, now: morning) }
        let visible = CalendarPlan(jobs: jobs, account: "test",
                                   observed: ["2026-12-26": 1], observedSlots: [evening])
        try check(visible.next(now: morning), noon)
        try check(visible.next(ordinal: 1, now: morning), tomorrow)
        try refused { try visible.requireAvailable(evening, now: morning) }
        try attempt("a", at: noon, account: "another")
        try attempt("b", at: evening, mark: false)
        try check(plan.next(now: morning), noon)
        try plan.requireAvailable(evening, now: morning)
        try attempt("b", at: evening)
        try refused { try plan.requireAvailable(evening, now: morning) }
        try check(visible.next(now: morning), noon)
        try plan.requireAvailable(nil, now: morning)
        try attempt("c", at: nil)
        try refused { try plan.requireAvailable(nil, now: morning) }
        try check(plan.next(now: morning), tomorrow)
        try attempt("d", at: tomorrow)
        try check(plan.next(now: morning), "2026-12-27 20:00")
        let orphan = jobs.appendingPathComponent(String(repeating: "e", count: 64) + ".submitted")
        try Data("job.missing".utf8).write(to: orphan)
        try refused { _ = try plan.next(now: morning) }
        try Data("job.b".utf8).write(to: orphan)
        try refused { try plan.requireAvailable(nil, now: night.addingTimeInterval(86400)) }
        try FileManager.default.removeItem(at: orphan)
        try attempt("f", at: "2026-02-31 12:00")
        try refused { _ = try plan.next(now: morning) }
        print("PASS Shanghai day, lead, horizon, visible slots, receipt ownership, quota recheck and uncertain submissions")
    }
}
