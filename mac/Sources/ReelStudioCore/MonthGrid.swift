import Foundation

/// One month as rows of seven days, for picking a day.
public struct MonthGrid: Equatable, Sendable {
  private let start: Date
  private let calendar: Calendar

  public init(containing date: Date, calendar: Calendar = .current) {
    self.calendar = calendar
    start = calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
  }

  public var title: String { ArabicDate.month(start, calendar: calendar) }

  /// From the first day of the user's week.
  public var weekdays: [String] {
    let week = calendar.dateInterval(of: .weekOfYear, for: start)?.start ?? start
    return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week) }.map {
      ArabicDate.weekday($0, calendar: calendar)
    }
  }

  /// nil: an empty place before the first day.
  public var days: [Date?] {
    let empty = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
    let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
    return Array(repeating: nil, count: empty)
      + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: start) }
  }

  public func moved(by months: Int) -> MonthGrid {
    MonthGrid(containing: calendar.date(byAdding: .month, value: months, to: start) ?? start, calendar: calendar)
  }

  /// Where an arrow key goes. Never before today, which cannot be chosen. When another month is on screen it starts
  /// there, not back at the chosen day.
  public func day(from date: Date, moving days: Int, notBefore today: Date) -> Date {
    let there =
      calendar.isDate(date, equalTo: start, toGranularity: .month)
      ? calendar.date(byAdding: .day, value: days, to: date) ?? date
      : Self.setting(day: start, of: date, calendar: calendar)
    return there < calendar.startOfDay(for: today) ? Self.setting(day: today, of: date, calendar: calendar) : there
  }

  public static func setting(day: Date, of date: Date, calendar: Calendar = .current) -> Date {
    let time = calendar.dateComponents([.hour, .minute], from: date)
    return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day) ?? date
  }

  public static func setting(hour: Int, minute: Int, of date: Date, calendar: Calendar = .current) -> Date {
    calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
  }
}
