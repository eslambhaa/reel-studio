import Foundation

/// Whether a comment has the word, as the service sees it (`matches` and `resembles` in worker.js), so that the app can show
/// it before anybody writes. `shared/cases/words.json` holds both to the same answers.
public enum WordMatch {
  public static func answers(_ answers: ReplyRule.Answers, keyword: String, text: String) -> Bool {
    switch answers {
    case .any: true
    case .word: has(keyword, in: text)
    case .similar: resembles(keyword, text)
    }
  }

  private static func plain(_ text: String) -> String {
    var text = text.precomposedStringWithCompatibilityMapping.replacing(/[\u{64B}-\u{65F}\u{670}\u{640}]/.matchingSemantics(.unicodeScalar), with: "")
    for (from, to) in [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ٱ", "ا"), ("ة", "ه"), ("ى", "ي")] { text = text.replacingOccurrences(of: from, with: to, options: .literal) }
    return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(with: Locale(identifier: "ar"))
  }

  static func has(_ keyword: String, in text: String) -> Bool {
    let word = plain(keyword)
    guard !word.isEmpty else { return false }
    let pattern = "(?<![\\p{L}\\p{N}_])(?:ال)?\(NSRegularExpression.escapedPattern(for: word))(?![\\p{L}\\p{N}_])"
    return plain(text).range(of: pattern, options: .regularExpression) != nil
  }

  /// What people write anyway, one letter away from the words reels ask for. As `once` leaves them.
  private static let everyday: Set = ["خلاص", "خاص", "خاصه", "كويس", "بديل", "ليك", "موقف", "متوقع", "توقع", "وقع", "hot", "most", "stuck", "sen", "sent", "end", "clause"]

  static func resembles(_ keyword: String, _ text: String) -> Bool {
    let text = String(text.prefix(500))
    if has(keyword, in: text) { return true }
    guard plain(keyword).range(of: "[^\\p{L}\\p{N}_\\s]", options: .regularExpression) == nil else { return false }  // c++ is not c
    let (wanted, found) = (parts(keyword), parts(text))
    let word = Array(once(wanted.joined()).unicodeScalars)
    guard let first = word.first else { return false }
    let hasNumber = String(String.UnicodeScalarView(word)).range(of: "\\p{N}", options: .regularExpression) != nil
    let room = hasNumber || word.count < 4 ? 0 : word.count < 8 ? 1 : 2
    for n in max(1, wanted.count - 1)...(wanted.count + 1) where n <= found.count {
      for start in 0...(found.count - n) {
        let whole = once(found[start..<(start + n)].joined())
        // One letter stuck to the front, and a mistake too, is another word: «بديل» is not «دليل».
        let forms = [("^$", room), ("^(?:[وفبلك]?ال|لل)", room), ("^[وفبلك]", 0)].map { (whole.replacingOccurrences(of: $0.0, with: "", options: .regularExpression), $0.1) }
        if forms.contains(where: { $0.0.unicodeScalars.first == first && !everyday.contains($0.0) && isNear(word, Array($0.0.unicodeScalars), $0.1) }) { return true }
      }
    }
    return false
  }

  private static func parts(_ text: String) -> [String] {
    let text = plain(text)
    var (parts, rest) = ([String](), text.startIndex..<text.endIndex)
    while let part = text.range(of: "[\\p{L}\\p{N}_]+", options: .regularExpression, range: rest) {
      parts.append(String(text[part]))
      rest = part.upperBound..<text.endIndex
    }
    return parts
  }

  private static func once(_ text: String) -> String {
    text.replacingOccurrences(of: "(\\p{L})\\1+", with: "$1", options: .regularExpression)
  }

  private static func isNear(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], _ room: Int) -> Bool {
    guard abs(a.count - b.count) <= room else { return false }
    guard !a.isEmpty, !b.isEmpty else { return a.isEmpty && b.isEmpty }
    var (before, last) = ([Int](), Array(0...b.count))
    for i in 1...a.count {
      var row = [i]
      for j in 1...b.count {
        var least = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
        if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { least = min(least, before[j - 2] + 1) }
        row.append(least)
      }
      (before, last) = (last, row)
    }
    return last[b.count] <= room
  }
}
