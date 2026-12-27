import Foundation
import Testing

@testable import ReelStudioCore

private let token = "cf-secret-token"
private let keys = ServiceKeys(sync: "sync-secret", token: "token-secret", verify: "verify-secret")
private let accounts = #"{"result": [{"id": "acc", "name": "x"}]}"#
private let status = #"{"ok": true, "version": 1, "connected": false, "reels": 0}"#

/// An empty account, unless `change` answers first.
private func account(
  _ change: @escaping @Sendable (FakeHTTP.Call, Int) -> FakeHTTP.Answer? = { _, _ in nil }
) -> FakeHTTP {
  FakeHTTP { call, count in
    if let answer = change(call, count) { return answer }
    let path = call.path.replacingOccurrences(of: "/client/v4", with: "")
    switch "\(call.method) \(path)" {
    case "GET /accounts?per_page=5": return .json(accounts)
    case "GET /accounts/acc/d1/database?name=reel-studio": return .json(#"{"result": []}"#)
    case "POST /accounts/acc/d1/database": return .json(#"{"result": {"uuid": "db-1"}}"#)
    case "GET /accounts/acc/storage/kv/namespaces?per_page=100": return .json(#"{"result": []}"#)
    case "POST /accounts/acc/storage/kv/namespaces": return .json(#"{"result": {"id": "kv-1"}}"#)
    case "GET /accounts/acc/workers/subdomain":
      return .json(#"{"result": null, "errors": [{"code": 10007}]}"#, 404)
    case "GET /status": return .json(status)
    default: return .json(#"{"result": {}}"#)
    }
  }
}

private func install(_ fake: FakeHTTP) async throws -> URL {
  try await Cloudflare(token: token, http: fake.http, pause: {}).install(script: Data("the script".utf8), keys: keys)
}

@Suite struct CloudflareTests {
  @Test func installsFromNothingInOrder() async throws {
    let fake = account()
    let url = try await install(fake)
    let calls = await fake.calls
    #expect(
      calls.map { $0.name.replacingOccurrences(of: "/client/v4/accounts", with: "") } == [
        "GET ?per_page=5", "GET /acc/d1/database?name=reel-studio", "POST /acc/d1/database",
        "GET /acc/storage/kv/namespaces?per_page=100", "POST /acc/storage/kv/namespaces",
        "GET /acc/workers/subdomain", "PUT /acc/workers/subdomain", "PUT /acc/workers/scripts/reel-studio",
        "PUT /acc/workers/scripts/reel-studio/schedules", "POST /acc/workers/scripts/reel-studio/subdomain",
        "GET /status",
      ])
    let host = try #require(url.host())
    #expect(host.hasPrefix("reel-studio.reels-") && host.hasSuffix(".workers.dev"))
    #expect(calls[6].body.contains(host.split(separator: ".")[1]))
    let script = calls[7].body
    for part in [
      "the script", #""id":"db-1""#, #""namespace_id":"kv-1""#, "\"ADDRESS\"", "sync-secret", "token-secret", "verify-secret", #""main_module":"worker.js""#,
      "application/javascript+module",
    ] { #expect(script.contains(part), "\(part)") }
    #expect(calls[8].body.contains("* * * * *"))
    #expect(calls.dropLast().allSatisfy { $0.headers["Authorization"] == "Bearer \(token)" })
    // The service gets its own key, never Cloudflare's.
    #expect(calls.last?.headers["Authorization"] == nil && calls.last?.headers["x-sync-key"] == "sync-secret")
  }

  /// Again, or after stopping halfway: what is there is used, never doubled.
  @Test func anotherInstallKeepsTheDatabaseAndTheAddress() async throws {
    let fake = account { call, _ in
      if call.path.hasSuffix("d1/database?name=reel-studio") {
        return .json(#"{"result": [{"uuid": "other", "name": "reel-studio-2"}, {"uuid": "db-0", "name": "reel-studio"}]}"#)
      }
      if call.path.contains("kv/namespaces") { return .json(#"{"result": [{"id": "kv-0", "title": "reel-studio"}]}"#) }
      return call.name.hasSuffix("GET /client/v4/accounts/acc/workers/subdomain")
        ? .json(#"{"result": {"subdomain": "mine"}}"#) : nil
    }
    #expect(try await install(fake).absoluteString == "https://reel-studio.mine.workers.dev")
    let calls = await fake.calls
    #expect(!calls.contains { $0.name.hasPrefix("POST") && $0.path.hasSuffix("d1/database") })
    #expect(!calls.contains { $0.name.hasPrefix("PUT") && $0.path.hasSuffix("workers/subdomain") })
    #expect(!calls.contains { $0.name.hasPrefix("POST") && $0.path.hasSuffix("kv/namespaces") })
    #expect(calls.first { $0.path.hasSuffix("scripts/reel-studio") }?.body.contains("db-0") == true)
  }

  @Test func waitsForANewAddressToAnswer() async throws {
    let fake = account { call, count in
      call.path == "/status" && count < 4 ? (count == 1 ? .offline : .json("", 404)) : nil
    }
    _ = try await install(fake)
    #expect(await fake.calls.count { $0.path == "/status" } == 4)
  }

  static let failures: [(String, FakeHTTP.Answer, InstallError)] = [
    ("/accounts?per_page=5", .json(#"{"errors": [{"code": 6003}]}"#, 400), .badKey),
    ("/accounts?per_page=5", .json("{}", 403), .badKey),
    ("/accounts?per_page=5", .json(#"{"result": []}"#), .noAccount),
    ("/accounts?per_page=5", .json(#"{"result": [{"id": "a"}, {"id": "b"}]}"#), .severalAccounts),
    ("/accounts?per_page=5", .offline, .offline),
    ("/d1/database?name=reel-studio", .json("{}", 403), .missingPermission),
    ("/scripts/reel-studio", .json(#"{"errors": [{"code": 10000}]}"#, 403), .missingPermission),
    ("/scripts/reel-studio", .json("not json", 502), .refused("workers/scripts/reel-studio 502")),
    // The step, the status and Cloudflare's own number: enough to know what to fix, with nothing private in it.
    ("POST /client/v4/accounts/acc/d1/database", .json(#"{"errors": [{"code": 7406, "message": "acc is full"}]}"#, 400), .refused("d1/database 400 7406")),
    ("/d1/database?name=reel-studio", .json(#"{"errors": [{"code": 7500}]}"#, 500), .refused("d1/database 500 7500")),
    ("/status", .json("", 404), .notReady),
  ]

  @Test(arguments: failures)
  func saysWhyItStopped(end: String, answer: FakeHTTP.Answer, error: InstallError) async throws {
    let fake = account { call, _ in call.name.hasSuffix(end) ? answer : nil }
    await #expect(throws: error) { try await install(fake) }
  }

  @Test func keysAreLongAndDifferent() {
    let (a, b) = (ServiceKeys(), ServiceKeys())
    let all = [a.sync, a.token, a.verify, b.sync, b.token, b.verify]
    #expect(Set(all).count == 6)
    #expect(all.allSatisfy { $0.count == 64 && $0.allSatisfy(\.isHexDigit) })
  }
}

@Suite struct ReplyServiceTests {
  private func service(_ answer: @escaping @Sendable (FakeHTTP.Call, Int) -> FakeHTTP.Answer) -> (ReplyService, FakeHTTP) {
    let fake = FakeHTTP(answer)
    return (ReplyService(url: URL(string: "https://s.example.dev")!, syncKey: "k", http: fake.http), fake)
  }

  @Test func readsTheStatus() async throws {
    let (service, fake) = service { _, _ in
      .json(
        #"{"ok": true, "version": 1, "connected": true, "username": "creator", "lastCheck": "2026-12-27T12:00:00.000Z", "lastReply": null, "problem": "expired", "reels": 2}"#
      )
    }
    let status = try await service.status()
    #expect(status.isConnected && status.username == "creator" && status.problem == .expired && status.reels == 2)
    #expect(status.lastCheck == Date(timeIntervalSince1970: 1_798_372_800) && status.lastReply == nil)
    #expect(await fake.calls.first?.headers["x-sync-key"] == "k")
  }

  @Test func sendsTheRulesAndNamesTheRefusedOne() async throws {
    let id = UUID()
    let (service, fake) = service { _, count in
      count == 1 ? .json(#"{"ok": true, "reels": 0, "bad": ["\#(id)", ""]}"#) : .json(#"{"ok": false, "error": "texts"}"#, 400)
    }
    let rules = RulesPayload(texts: ReplyTexts(), rules: [])
    #expect(try await service.push(rules) == [id])
    let sent = try #require(await fake.calls.first)
    #expect(sent.name == "PUT /rules")
    #expect(try JSONDecoder().decode(RulesPayload.self, from: Data(sent.body.utf8)) == rules)
    await #expect(throws: ServiceError.refused("texts")) { try await service.push(rules) }
  }

  @Test func readsTheLogAndSkipsWhatItDoesNotKnow() async throws {
    let id = UUID()
    let (service, fake) = service { _, _ in
      .json(
        #"""
        {"ok": true, "rows": [
          {"id": 8, "reel": "\#(id)", "username": "fan", "text": "إضاءة", "result": "asked_to_follow", "at": "2026-12-27T12:00:00.000Z"},
          {"id": 9, "reel": "\#(id)", "username": "fan", "text": "", "result": "from the future", "at": "2026-12-27T12:00:00.000Z"}]}
        """#)
    }
    let page = try await service.log(after: 7)
    #expect(page.entries.map(\.id) == [8] && page.entries.first?.result == .askedToFollow)
    #expect(await fake.calls.map(\.path) == ["/log?after=7"])
  }

  @Test func connectsWithTheRightAddressForTheKey() async throws {
    let (service, fake) = service { _, _ in .json(#"{"ok": true, "username": "creator", "live": false}"#) }
    #expect(try await service.connect(InstagramKeys(token: " IGabc ", appSecret: "s", appID: "", userID: "")) == "creator")
    _ = try await service.connect(InstagramKeys(token: "EAAabc", appSecret: "s", appID: "5", userID: "100"))
    let bodies = await fake.calls.map(\.body)
    #expect(bodies[0].contains("graph.instagram.com") && bodies[0].contains(#""IGabc""#))
    #expect(bodies[1].contains("graph.facebook.com") && bodies[1].contains(#""100""#))
  }

  @Test func saysWhatWentWrongWithoutTheKeys() async throws {
    for (answer, error): (FakeHTTP.Answer, ServiceError) in [
      (.offline, .offline), (.json("", 403), .wrongKey), (.json("<html>", 502), .broken),
      (.json(#"{"ok": false, "error": "expired"}"#, 400), .refused("expired")), (.json("[]"), .notOurs),
    ] {
      let (service, _) = service { _, _ in answer }
      let keys = InstagramKeys(token: "IGsecret", appSecret: "hidden", appID: "", userID: "")
      await #expect(throws: error) { try await service.connect(keys) }
    }
  }
}
