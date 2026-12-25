import Foundation

extension UserDefaults {
  /// removePersistentDomain leaves an empty file in ~/Library/Preferences; this takes it away too.
  static func discard(_ suite: String) {
    UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    CFPreferencesAppSynchronize(suite as CFString)
    try? FileManager.default.removeItem(
      at: .libraryDirectory.appending(path: "Preferences/\(suite).plist"))
  }
}
