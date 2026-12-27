import Foundation
import Testing

@testable import ReelStudioCore

@Suite struct CaptionWriterTests {
  private func writer(_ answer: FakeHTTP.Answer) -> (CaptionWriter, FakeHTTP) {
    let fake = FakeHTTP { _, _ in answer }
    return (CaptionWriter(key: " secret-key ", http: fake.http), fake)
  }

  @Test func asksWithWhatTheUserWroteAndReturnsOnlyTheCaption() async throws {
    let (writer, fake) = writer(
      .json(#"{"candidates": [{"content": {"parts": [{"text": "  فيديوهاتك "}, {"text": "غامقة؟\n"}]}}]}"#))
    let text = try await writer.suggest(title: "3 أخطاء", draft: "كلام", keyword: "إضاءة")
    #expect(text == "فيديوهاتك غامقة؟")
    let call = try #require(await fake.calls.first)
    #expect(call.headers["x-goog-api-key"] == "secret-key" && !call.path.contains("secret-key"))
    #expect(call.body.contains("3 أخطاء") && call.body.contains("إضاءة") && call.body.contains("كلام"))
  }

  @Test func neverLongerThanInstagramTakes() async throws {
    let long = String(repeating: "س", count: 3000)
    let (writer, _) = writer(.json(#"{"candidates": [{"content": {"parts": [{"text": "\#(long)"}]}}]}"#))
    #expect(try await writer.suggest(title: "", draft: "", keyword: nil).utf16.count == ReelDraft.captionLimit)
  }

  @Test func saysWhatWentWrong() async throws {
    for (answer, error): (FakeHTTP.Answer, CaptionError) in [
      (.json(#"{"error": {"details": [{"reason": "API_KEY_INVALID"}]}}"#, 400), .badKey), (.json("{}", 403), .badKey),
      (.json("{}", 429), .usedUp), (.offline, .offline), (.json("", 503), .offline), (.json("{}", 400), .refused),
      (.json(#"{"candidates": [{"finishReason": "SAFETY"}]}"#), .refused),
    ] {
      let (writer, _) = writer(answer)
      await #expect(throws: error) { try await writer.suggest(title: "", draft: "", keyword: nil) }
    }
  }
}
