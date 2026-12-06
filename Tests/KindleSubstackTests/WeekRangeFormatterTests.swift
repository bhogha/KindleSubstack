import Foundation
import XCTest
@testable import KindleSubstackCore

final class WeekRangeFormatterTests: XCTestCase {
    func testSameMonthWeekRangeMatchesExpectedFormat() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dec11 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))!

        let title = WeekRangeFormatter.digestTitle(endingOn: dec11, daysBack: 6, calendar: calendar)
        XCTAssertEqual(title, "Weekly Digest: 5-11 December 2026")
    }

    func testCrossMonthWeekRange() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dec4 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 15))!

        let title = WeekRangeFormatter.digestTitle(endingOn: dec4, daysBack: 6, calendar: calendar)
        XCTAssertEqual(title, "Weekly Digest: 28 November-4 December 2026")
    }
}
