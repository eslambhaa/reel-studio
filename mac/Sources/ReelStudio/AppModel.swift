import Foundation
import Observation
import ReelStudioCore

enum Screen: CaseIterable {
  case home, analytics, inbox, connections, log

  var isReady: Bool { self == .home }
}

enum AppProblem: Equatable { case damagedData, newerData, cannotOpen }

@MainActor @Observable
final class AppModel {
  var screen = Screen.home
  private(set) var reels: [Reel] = []
  private(set) var posts: [Post] = []
  private(set) var problem: AppProblem?
  private(set) var isLoaded = false
  /// Items the app could not read. They stay in the file.
  private(set) var unreadable = 0
  /// When the lists were read. "Today" and "tomorrow" on screen are counted from here.
  private(set) var now = Date.now
  /// False while loading or when the data cannot be opened: an empty list then means "unknown", not "none".
  var knowsReels: Bool { isLoaded && problem == nil }

  @ObservationIgnored private let open: () throws -> ReelStore
  @ObservationIgnored private var store: ReelStore?

  init(open: @escaping () throws -> ReelStore) { self.open = open }

  func load(at now: Date = .now) async {
    defer { isLoaded = true }
    do {
      let store = try self.store ?? open()
      self.store = store
      _ = try await store.expireLatePosts(at: now)
      (reels, posts, unreadable) = try await store.library()
      self.now = now
      problem = nil
    } catch {
      problem =
        switch error as? DatabaseError {
        case .damaged: .damagedData
        case .newerVersion: .newerData
        default: .cannotOpen
        }
    }
  }

  static func dataDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> URL {
    #if DEBUG
      if environment["REELSTUDIO_DEMO"] == "1" { return Demo.directory }
    #endif
    return try AppInfo.dataDirectory()
  }
}
