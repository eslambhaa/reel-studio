import Foundation
import Testing

@testable import ReelStudioCore

private let keys = YouTubeKeys(clientID: " id ", clientSecret: "secret+x", refreshToken: "refresh/1")
private let session = "https://www.googleapis.com/upload/youtube/v3/videos?upload_id=abc"

private func client(
  _ answer: @escaping @Sendable (FakeHTTP.Call) -> FakeHTTP.Answer
) async throws -> (YouTube, FakeHTTP) {
  let fake = FakeHTTP { call, _ in call.path == "/token" ? .json(#"{"access_token": "ACCESS"}"#) : answer(call) }
  return (try await YouTube(keys, http: fake.http), fake)
}

@Suite struct YouTubeTests {
  @Test func signsInWithoutShowingTheSecretToTheBrowser() async throws {
    let page = YouTube.signInPage(clientID: "id", redirect: "http://127.0.0.1:5000", state: "s", verifier: "v")
    let query = try #require(URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems)
    let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
    // SHA-256 of "v", as base64 without padding.
    #expect(values["code_challenge"] == "TJRIXgwhrmxBzh3-e2v6zupato5AokdvUCCOUm9QYIA")
    #expect(values["code_challenge_method"] == "S256" && values["scope"] == "https://www.googleapis.com/auth/youtube.force-ssl")
    #expect(!values.values.contains("v"))

    let fake = FakeHTTP { call, _ in
      call.path == "/token"
        ? .json(#"{"access_token": "a", "refresh_token": "r", "scope": "https://www.googleapis.com/auth/youtube.force-ssl"}"#) : .json(#"{"items": [{"id": "UC1", "snippet": {"title": "قناتي"}}]}"#)
    }
    let done = try await YouTube.finishSignIn(keys, code: "c+d", redirect: "http://127.0.0.1:5000", verifier: "v", http: fake.http)
    #expect(done.refreshToken == "r" && done.channel == "قناتي" && done.channelID == "UC1" && done.clientID == "id")
    #expect(done.canReply && !YouTubeKeys(clientID: "a", clientSecret: "b", refreshToken: "old").canReply)
    let body = try #require(await fake.calls.first?.body)
    #expect(body.contains("code=c%2Bd") && body.contains("client_secret=secret%2Bx") && body.contains("code_verifier=v"))
  }

  @Test func aScheduledVideoIsPrivateUntilItsTime() async throws {
    let (youtube, fake) = try await client { _ in .answer("", 200, ["Location": session]) }
    let reel = Reel(title: "ريل", videoPath: "v", caption: "كلام")
    let place = try await youtube.start(reel, size: 100, due: Date(timeIntervalSince1970: 1_800_000_000))
    _ = try await youtube.start(reel, size: 100, due: nil)
    #expect(place.absoluteString == session)
    let calls = await fake.calls.dropFirst()
    let bodies = calls.map(\.body)
    #expect(bodies.first?.contains(#""privacyStatus":"private""#) == true && bodies.first?.contains("2027-01-15T08:00:00.000Z") == true)
    #expect(bodies.last?.contains(#""privacyStatus":"public""#) == true && bodies.last?.contains("publishAt") == false)
    #expect(calls.first?.headers["X-Upload-Content-Length"] == "100")
  }

  @Test func aPlaceOutsideGoogleIsNotTaken() async throws {
    let (youtube, _) = try await client { _ in .answer("", 200, ["Location": "https://evil.example.com/x"]) }
    await #expect(throws: YouTubeError.refused("no session")) {
      try await youtube.start(Reel(title: "", videoPath: ""), size: 1, due: nil)
    }
  }

  @Test func saysHowMuchArrivedAndWhenItIsAllThere() async throws {
    let url = URL(string: session)!
    let (youtube, fake) = try await client { call in
      switch call.headers["Content-Range"] {
      case "bytes */30": .answer("", 308, ["Range": "bytes=0-9"])
      case "bytes 10-19/30": .answer("", 308, [:])
      default: .json(#"{"id": "VID"}"#, 201)
      }
    }
    #expect(try await youtube.send(nil, at: 0, of: 30, to: url) == .arrived(10))
    #expect(try await youtube.send(Data(count: 10), at: 10, of: 30, to: url) == .arrived(0))
    #expect(try await youtube.send(Data(count: 10), at: 20, of: 30, to: url) == .complete("VID"))
    #expect(await fake.calls.last?.headers["Content-Range"] == "bytes 20-29/30")
  }

  @Test func readsWhereAVideoIs() async throws {
    for (json, state): (String, YouTube.State) in [
      (#"{"items": [{"status": {"uploadStatus": "processed", "privacyStatus": "public"}}]}"#, .isPublic),
      (#"{"items": [{"status": {"uploadStatus": "uploaded", "privacyStatus": "private"}}]}"#, .isPrivate),
      (#"{"items": [{"status": {"uploadStatus": "rejected", "privacyStatus": "public"}}]}"#, .rejected), (#"{"items": []}"#, .missing),
    ] {
      let (youtube, _) = try await client { _ in .json(json) }
      let read = try await youtube.state(of: "VID")
      #expect(read == state)
    }
  }

  @Test func saysWhatWentWrong() async throws {
    for (answer, error): (FakeHTTP.Answer, YouTubeError) in [
      (.offline, .offline), (.json("", 503), .offline), (.json("", 401), .expired), (.json("", 404), .missing),
      (.json(#"{"error": {"errors": [{"reason": "quotaExceeded"}]}}"#, 403), .usedUp),
      (.json(#"{"error": {"errors": [{"reason": "invalidTitle"}]}}"#, 400), .refused("invalidTitle")),
    ] {
      let (youtube, _) = try await client { _ in answer }
      await #expect(throws: error) { try await youtube.state(of: "x") }
    }
    let ended = FakeHTTP { _, _ in .json(#"{"error": "invalid_grant"}"#, 400) }
    await #expect(throws: YouTubeError.expired) { try await YouTube(keys, http: ended.http) }
    let (gone, _) = try await client { _ in .json("", 404) }
    try await gone.delete("x")  // already what was wanted
  }

  @Test func onlyOurOwnReturnIsTaken() {
    #expect(SignInReturn.read("GET /?state=s&code=abc HTTP/1.1", state: "s") == .code("abc"))
    #expect(SignInReturn.read("GET /?state=s&error=access_denied HTTP/1.1", state: "s") == .refused)
    for line in ["GET /?state=other&code=abc HTTP/1.1", "GET /favicon.ico HTTP/1.1", "POST /?state=s&code=a HTTP/1.1", ""] {
      #expect(SignInReturn.read(line, state: "s") == .notOurs, "\(line)")
    }
  }

  @Test func theBrowserComesBackToThisMac() async throws {
    let back = try SignInReturn()
    let state = back.state
    let answer = await back.code(within: .seconds(10)) { address in
      Task {
        _ = try? await URLSession.shared.data(from: URL(string: "\(address)/favicon.ico")!)
        _ = try? await URLSession.shared.data(from: URL(string: "\(address)/?state=\(state)&code=works")!)
      }
    }
    #expect(answer?.code == "works" && answer?.redirect.hasPrefix("http://127.0.0.1:") == true)
    let nobody = await (try SignInReturn()).code(within: .milliseconds(200)) { _ in }
    #expect(nobody == nil)
  }

  @Test func anUploadSurvivesClosingAndGoesWithItsPost() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let entry = try await store.save(ReelDraft(reel: sampleReel(), platforms: [.youtube], scheduledAt: nil), at: .now)
      var upload = YouTubeUpload(attempt: 5, size: 9, for: keys)
      (upload.session, upload.isLastSent) = (URL(string: session), true)
      try await store.save(upload, of: entry.posts[0].id)
      let read = try await ReelStore(directory: directory).youTubeUpload(of: entry.posts[0].id)
      #expect(read == upload)
      try await store.delete(entry.id)
      let gone = try await store.youTubeUpload(of: entry.posts[0].id)
      #expect(gone == nil)
    }
  }
}
