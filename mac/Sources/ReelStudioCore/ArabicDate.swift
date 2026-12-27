import Foundation

public enum ArabicDate {
  /// Arabic words with Western digits, as everywhere in the app.
  private static let locale = Locale(identifier: "ar_EG@numbers=latn")

  /// "28 ديسمبر", for a day the service named: those are in UTC.
  public static func short(_ day: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return format("d MMMM", day, calendar)
  }

  /// "31 ديسمبر 2027", for a day in UTC.
  public static func full(_ day: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return format("d MMMM yyyy", day, calendar)
  }

  public static func text(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
    let days =
      calendar.dateComponents(
        [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)
      ).day ?? 0
    let day =
      switch days {
      case 0: "النهارده"
      case 1: "بكرة"
      case -1: "امبارح"
      default: format("EEEE d MMMM", date, calendar)
      }
    return "\(day)، \(format("h:mm a", date, calendar))"
  }

  /// "الجمعة، 25 ديسمبر"
  public static func day(_ date: Date, calendar: Calendar = .current) -> String {
    format("EEEE، d MMMM", date, calendar)
  }

  public static func weekday(_ date: Date, calendar: Calendar = .current) -> String { format("EEEE", date, calendar) }

  /// "ديسمبر 2026"
  static func month(_ date: Date, calendar: Calendar) -> String { format("MMMM yyyy", date, calendar) }

  /// "8 م"
  public static func hour(_ date: Date, calendar: Calendar = .current) -> String { format("h a", date, calendar) }

  private static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = pattern
    return formatter.string(from: date)
  }
}
