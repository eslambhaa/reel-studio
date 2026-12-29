import Foundation
import Testing

@testable import ReelStudioCore

@Suite struct MetaLoginTests {
  @Test func bothNumbersAreInTheLoginLink() {
    let app = MetaApp(loginLink: " https://www.facebook.com/dialog/oauth?client_id=11&config_id=22&redirect_uri=https%3A%2F%2Fs%2Fconnected&response_type=code ")
    #expect(app == MetaApp(appId: "11", configId: "22"))
    for bad in [
      "", "11", "https://www.facebook.com/dialog/oauth?client_id=11", "https://www.facebook.com/dialog/oauth?client_id=a&config_id=22",
      "https://facebook.com.example.com/dialog/oauth?client_id=11&config_id=22", "http://www.facebook.com/dialog/oauth?client_id=11&config_id=22",
    ] { #expect(MetaApp(loginLink: bad) == nil, "\(bad)") }
    #expect(MetaApp.isNumber(" 123 ") && !MetaApp.isNumber("١٢٣") && !MetaApp.isNumber("") && !MetaApp.isNumber("12a"))
  }

  @Test func theAppIsKnownFromItsAddress() {
    for good in ["https://developers.facebook.com/apps/1895/dashboard/?business_id=7", " https://developers.facebook.com/apps/1895 "] { #expect(MetaApp.number(inAddress: good) == "1895") }
    for bad in ["", "1895", "https://developers.facebook.com/apps/", "https://developers.facebook.com/apps/creation/", "https://developers.facebook.com.example.com/apps/1895/", "http://developers.facebook.com/apps/1895/"] {
      #expect(MetaApp.number(inAddress: bad) == nil, "\(bad)")
    }
  }

  private func service(_ answer: String, _ seen: @escaping @Sendable (URLRequest) -> Void = { _ in }) -> ReplyService {
    ReplyService(url: URL(string: "https://s")!, syncKey: "k") { request in
      seen(request)
      return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
  }

  @Test func onlyMetasOwnPageIsOpened() async throws {
    let good = service(#"{"ok": true, "url": "https://www.facebook.com/dialog/oauth?state=x"}"#) { request in
      let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
      #expect(body == ["place": "facebook", "appId": "11"], "what the service knows is not said")
    }
    #expect(try await good.beginLogin(.facebook, app: MetaApp(appId: " 11 ")).host() == "www.facebook.com")
    for url in ["https://example.com/x", "http://www.facebook.com/x", "file:///etc/passwd"] {
      await #expect(throws: ServiceError.notOurs) { try await service("{\"ok\": true, \"url\": \"\(url)\"}").beginLogin(.instagram) }
    }
  }

  @Test func theVisitSaysWhereItIs() async throws {
    let choosing = try await service(#"{"ok": true, "place": "facebook", "state": "choose", "name": null, "error": null, "choices": [{"id": "900", "name": "صفحتي"}]}"#).login()
    #expect(choosing.state == .choose && choosing.choices == [FacebookPage(id: "900", name: "صفحتي")])
  }

  @Test func theStatusKnowsTheApps() throws {
    func status(_ more: String) throws -> ReplyStatus { try JSONDecoder().decode(ReplyStatus.self, from: Data(#"{"version": 15, "connected": true, "reels": 0\#(more)}"#.utf8)) }
    let new = try status(#", "logins": {"instagram": null, "facebook": "12"}, "app": "11""#)
    #expect(new.apps == [.facebook: "12"] && new.instagramApp == "11")
    #expect(try status("").apps.isEmpty, "a service from before")
  }
}
