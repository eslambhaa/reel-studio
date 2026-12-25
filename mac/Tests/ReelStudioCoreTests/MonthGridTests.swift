import Foundation
import Testing

@testable import ReelStudioCore

@Suite struct MonthGridTests {
  let calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Africa/Cairo")!
    c.firstWeekday = 7  // Saturday
    return c
  }()
  func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
  }

  @Test func startsOnTheRightWeekday() {
    let grid = MonthGrid(containing: date(2026, 12, 25), calendar: calendar)
    #expect(grid.title == "ديسمبر 2026")
    #expect(grid.weekdays == ["السبت", "الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة"])
    // 1 December 2026 is a Tuesday: three empty places before it.
    #expect(grid.days.prefix(4).map { $0.map { calendar.component(.day, from: $0) } } == [nil, nil, nil, 1])
    #expect(grid.days.compactMap(\.self).count == 31)
  }

  /// Cairo's clocks skip midnight on 30 April 2027.
  @Test func everyDayIsThereWhenTheClocksChange() {
    let days = MonthGrid(containing: date(2027, 4, 2), calendar: calendar).days.compactMap(\.self)
    #expect(days.map { calendar.component(.day, from: $0) } == Array(1...30))
  }

  @Test func movesBetweenMonthsAndYears() {
    let december = MonthGrid(containing: date(2026, 12, 31), calendar: calendar)
    #expect(december.moved(by: 1).title == "يناير 2027")
    #expect(december.moved(by: -1).title == "نوفمبر 2026")
  }

  @Test func aNewDayKeepsTheTimeAndANewTimeKeepsTheDay() {
    let chosen = date(2026, 12, 25, 20, 30)
    #expect(MonthGrid.setting(day: date(2027, 1, 2), of: chosen, calendar: calendar) == date(2027, 1, 2, 20, 30))
    #expect(MonthGrid.setting(hour: 9, minute: 5, of: chosen, calendar: calendar) == date(2026, 12, 25, 9, 5))
  }
}
