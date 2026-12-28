import Foundation
import ReelStudioCore

/// Answers under YouTube comments with the reel's file. From this Mac, while the app is open: the service does not have the
/// channel's key.
@MainActor @Observable
final class YouTubeReplies {
  enum State: Equatable {
    case off
    /// Connected before the app asked to answer comments, or not at all.
    case needsSignIn
    case on(answered: Int)
    case resting, offline, refused
  }
  private(set) var state = State.off
  /// Everything before this was seen and dealt with.
  @ObservationIgnored private var seen: Date?
  @ObservationIgnored private var restsUntil = Date.distantPast
  /// Comments from before it was turned on are left alone.
  private static let since = "\(Extra.youTube.key).since"

  func step(_ keys: YouTubeKeys?, in store: ReelStore, http: @escaping HTTP, defaults: UserDefaults = .standard, now: Date = .now) async {
    guard Extra.youTube.isOn(defaults) else {
      defaults.removeObject(forKey: Self.since)
      (state, seen) = (.off, nil)
      return
    }
    let since = defaults.object(forKey: Self.since) as? Date ?? now
    defaults.set(since, forKey: Self.since)
    guard let keys, keys.canReply else { return state = .needsSignIn }
    guard now >= restsUntil else { return }
    do {
      var answered = try await store.youTubeReplies(since: now.addingTimeInterval(-86400))
      state = .on(answered: answered)
      let rules = try await store.youTubeRules(for: keys.channelID)
      guard !rules.isEmpty, answered < ReplyRule.mostYouTubeReplies else { return }
      let texts = try await store.setting(.replyTexts, as: ReplyTexts.self) ?? ReplyTexts()
      let youTube = try await YouTube(keys, http: http)
      // A little further back: a comment can show up late.
      let from = max(since, (seen ?? since).addingTimeInterval(-600))
      for comment in try await youTube.comments(since: from).sorted(by: { $0.at < $1.at }) where comment.canAnswer {
        guard let rule = rules.first(where: { $0.mediaIDs.contains(comment.video) }), rule.answers(comment.text) else { continue }
        guard answered < ReplyRule.mostYouTubeReplies else { return }  // and `seen` stays, for tomorrow
        guard Extra.youTube.isOn(defaults), try await store.claimYouTubeReply(to: comment, at: now) else { continue }
        do {
          try await youTube.answer(comment.id, with: "\(texts.final)\n\(rule.link.absoluteString)")
          answered += 1
          state = .on(answered: answered)
        } catch {
          switch error {
          case .offline, .usedUp, .expired, .refused("insufficientPermissions"):
            try await store.releaseYouTubeReply(to: comment)
            throw error
          default: break  // this one comment cannot be answered, and asking again changes nothing
          }
        }
      }
      seen = now
    } catch {
      switch error {
      case YouTubeError.expired, YouTubeError.refused("insufficientPermissions"): state = .needsSignIn
      case YouTubeError.usedUp: (state, restsUntil) = (.resting, now.addingTimeInterval(3600))
      case YouTubeError.offline: state = .offline
      default: state = .refused
      }
    }
  }
}
