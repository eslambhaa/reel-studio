import Foundation
import Observation
import ReelStudioCore
import SwiftUI

/// The owner's own page of files. Only on a Mac where its address was set: everyone else sees the app without it.
@MainActor @Observable
final class Site {
  static let addressKey = "site.address"
  private static let shownKey = "site.shown"
  let page: URL
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let secrets: SecretStore
  @ObservationIgnored private let http: HTTP
  @ObservationIgnored private var following: Task<Void, Never>?
  @ObservationIgnored private var newest: (entries: [ReelEntry], now: Date)?

  init?(defaults: UserDefaults = .standard, secrets: SecretStore = SecretStore(), http: @escaping HTTP = Web.httpWithoutRedirects) {
    // The demo has reels of its own, and would take the real files off the page.
    guard ProcessInfo.processInfo.environment["REELSTUDIO_DEMO"] != "1",
      let page = defaults.string(forKey: Self.addressKey).flatMap(ReplyLink.parse)
    else { return nil }
    (self.page, self.defaults, self.secrets, self.http) = (page, defaults, secrets, http)
  }

  /// What a new reel answers with, until something else is chosen.
  var link: String { page.absoluteString }
  var hasKey: Bool { (try? secrets.get(.site)) != nil }

  /// Kept only after the page took it.
  func connect(_ key: String) async throws {
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    try await SiteFiles(page: page, key: key, http: http).check()
    try secrets.set(key, for: .site)
  }

  func disconnect() throws { try secrets.remove(.site) }

  private func files() throws -> SiteFiles {
    guard let key = try secrets.get(.site) else { throw SiteProblem.noKey }
    return SiteFiles(page: page, key: key, http: http)
  }

  /// Off the page until its reel is approved. See `follow`.
  func upload(_ picked: PickedFile, keyword: String) async throws -> URL {
    var file = picked.file
    (file.title, file.keyword) = (String(file.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)), String(keyword.prefix(80)))
    let link = try await files().upload(picked.data, as: file, showsAt: nil)
    shown[file.id] = ""
    return link
  }

  /// When each file that this app put there was last told to show. Files from elsewhere are left alone.
  private var shown: [String: String] {
    get { defaults.dictionary(forKey: Self.shownKey) as? [String: String] ?? [:] }
    set { defaults.set(newValue, forKey: Self.shownKey) }
  }

  /// Each file shows on the page when its reel goes out, also while this Mac is off. What could not be told is told next time.
  func follow(_ entries: [ReelEntry], at now: Date = .now) async {
    newest = (entries, now)
    if following == nil {
      following = Task {
        while let next = newest {
          newest = nil
          await tell(next.entries, at: next.now)
        }
        following = nil
      }
    }
    await following?.value
  }

  /// Before the app closes: what was just approved or taken back. Not for long, the page may not answer.
  func settle() async {
    for _ in 0..<50 where following != nil { try? await Task.sleep(for: .milliseconds(100)) }
  }

  private func tell(_ entries: [ReelEntry], at now: Date) async {
    let reels = Dictionary(grouping: entries) { $0.reel.replyLink.flatMap { SiteFile.id(in: $0, on: page) } ?? "" }
    var changes: [(id: String, date: Date?, wanted: String)] = []
    for (id, told) in shown {
      // Its reel is gone. A file that did not show yet never will, and one that did stays.
      if reels[id] == nil, (try? Date(told, strategy: .iso8601)).map({ $0 <= now }) ?? true { continue }
      let date = SiteFile.showsAt((reels[id] ?? []).flatMap(\.posts))
      let wanted = date.map { $0.formatted(.iso8601) } ?? ""
      if wanted != told { changes.append((id, date, wanted)) }
    }
    // The Keychain is asked once, and only when there is something to tell.
    guard !changes.isEmpty, let files = try? files() else { return }
    for change in changes {
      do throws(SiteProblem) {
        try await files.show(change.id, at: change.date)
        shown[change.id] = change.wanted
      } catch {
        if error == .notThere { shown[change.id] = nil }  // removed on the page itself
        if error == .badKey { return }
      }
    }
  }
}

/// A PDF that was chosen for a reel, and goes up when the reel is saved.
struct PickedFile: Equatable {
  let name: String
  let data: Data
  var file: SiteFile

  init(_ url: URL, title: String) throws(SiteProblem) {
    (name, data, file) = (url.lastPathComponent, try SiteFile.read(url), SiteFile(title: String(title.prefix(200))))
  }

  /// Another PDF in its place keeps what was typed.
  func replaced(by new: PickedFile) -> PickedFile {
    var new = new
    (new.file.title, new.file.section) = (file.title, file.section)
    return new
  }

  var size: String { "\((Double(data.count) / 1_048_576).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en")))) ميجا" }
}

extension ReelDraft {
  var hasKeyword: Bool { !(reel.replyKeyword ?? "").allSatisfy(\.isWhitespace) }

  /// With the page's link already there, no word means every comment, and a word means that word.
  mutating func setKeyword(_ new: String, hasLink: Bool) {
    let had = hasKeyword
    reel.replyKeyword = new.isEmpty ? nil : new
    if had != hasKeyword, reel.answers == (hasKeyword ? .any : .word) { reel.answers = hasKeyword || !hasLink ? .word : .any }
  }
}

extension Binding where Value == ReelDraft {
  /// `site`: only its owner's word chooses what is answered. For everyone else it is only a word.
  @MainActor func keyword(on site: Site?, hasLink: Bool = true) -> Binding<String> {
    guard site != nil else { return self.reel.replyKeyword.orEmpty }
    return Binding<String> { wrappedValue.reel.replyKeyword ?? "" } set: { wrappedValue.setKeyword($0, hasLink: hasLink) }
  }
}

extension SiteProblem {
  var text: String {
    switch self {
    case .notPDF: "الملف ده مش PDF. صدّره PDF وجرّب تاني."
    case .tooLarge: "الملف أكبر من 20 ميجا. صدّره بحجم أصغر وجرّب تاني."
    case .gone: "مش قادرين نقرا الملف ده. اتأكد إنه لسه في مكانه."
    case .noKey: "اربط موقعك من الإعدادات الأول، وبعدها احفظ تاني."
    case .badKey: "موقعك رفض المفتاح. اربطه تاني من الإعدادات."
    case .noAnswer, .notThere: "الملف ما اترفعش، موقعك ما ردّش. اللي كتبته لسه هنا، جرّب تاني."
    }
  }
}
