@testable import Soma
import SwiftData
import XCTest

final class AgentContextSectionsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 5, day: day, hour: hour, minute: minute))!
    }

    func testFitKeepsNewestWholeRows() {
        let fitted = AgentContextSelection.fit(["aaaa", "bbbb", "cccc"], budget: 10)
        XCTAssertEqual(fitted.kept, ["aaaa", "bbbb"])
        XCTAssertEqual(fitted.omitted, 1)
    }

    func testSimilarTimeWrapsMidnightAndPrefersRecent() {
        let items = [date(1, 23, 30), date(3, 0, 40), date(4, 12), date(2, 1, 20)]
        let picked = AgentContextSelection.similarTime(items, around: date(20, 0, 10), calendar: calendar) { $0 }
        XCTAssertEqual(picked, [date(3, 0, 40), date(2, 1, 20), date(1, 23, 30)])
    }

    func testDeltaResendsOnlyChangedSections() throws {
        let first = [AgentContextSection(name: "A", body: "one"), .init(name: "B", body: "two"), .init(name: "C", body: "three")]
        var known: [String: String] = [:]
        AgentContextSections.absorb(AgentContextSections.render(first), into: &known)
        XCTAssertNil(AgentContextSections.delta(first, known: known))

        let second = [first[0], AgentContextSection(name: "B", body: "changed")]
        let delta = try XCTUnwrap(AgentContextSections.delta(second, known: known))
        XCTAssertEqual(AgentContextSections.parse(delta), [
            .init(name: "A", body: AgentContextSections.reusedBody),
            second[1],
            .init(name: "C", body: AgentContextSections.clearedBody)
        ])
        AgentContextSections.absorb(delta, into: &known)
        XCTAssertNil(AgentContextSections.delta(second, known: known))

        var afterEviction: [String: String] = [:]
        AgentContextSections.absorb(delta, into: &afterEviction)
        let healed = try XCTUnwrap(AgentContextSections.delta(second, known: afterEviction))
        XCTAssertEqual(AgentContextSections.parse(healed)?.first, first[0])
    }

    @MainActor
    func testPackPlacesRecordsByWindowAndExcludesImportedWorkouts() throws {
        let harness = try ToolHarness()
        let context = harness.context
        func meal(_ id: Int64, _ at: Date) {
            let meal = MealEntry(date: at, mealType: .lunch, title: "餐\(id)", calories: 300)
            meal.businessID = id
            context.insert(meal)
        }
        meal(101, date(20, 9))
        meal(102, date(14, 18))
        meal(103, date(10, 12, 30))
        meal(104, date(10, 20))
        let imported = WorkoutEntry(date: date(18, 8), exercise: "导入跑步", externalSource: "health")
        imported.businessID = 201
        context.insert(imported)
        try context.save()

        let pack = AgentContextPackBuilder.build(
            gyms: [], equipment: [], in: context, businessDate: date(20, 0),
            timeZone: calendar.timeZone, referenceTime: date(20, 12)
        )
        func ids(_ name: String) -> [Int] {
            let body = AgentContextSections.parse(pack)?.first { $0.name == name }?.body ?? ""
            return body.matches(of: /record_id: (\d+)/).compactMap { Int($0.1) }
        }
        XCTAssertEqual(ids("当日"), [101])
        XCTAssertEqual(ids("近期饮食"), [102])
        XCTAssertEqual(ids("相近时段饮食"), [103])
        XCTAssertEqual(ids("近期训练"), [])
    }
}
