import Foundation
import Testing

@testable import ReelStudioCore

/// The key says which pages it may use, so nobody has to find a number.
@Suite struct FacebookPageTests {
  private func pages(_ body: String, _ status: Int = 200, seen: @escaping @Sendable (URLRequest) -> Void = { _ in }) async throws -> [FacebookPage] {
    try await FacebookPage.all(for: " key ") { request in
      seen(request)
      return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
  }

  @Test func theKeyNamesItsPages() async throws {
    let found = try await pages(#"{"data": [{"id": "900", "name": "صفحتي"}, {"id": "901", "name": "التانية"}]}"#) { request in
      #expect(request.url?.host() == "graph.facebook.com" && request.value(forHTTPHeaderField: "Authorization") == "Bearer key")
      #expect(request.url?.absoluteString.contains("key") == false, "an address is written in logs")
    }
    #expect(found == [FacebookPage(id: "900", name: "صفحتي"), FacebookPage(id: "901", name: "التانية")])
  }

  @Test func eachRefusalSaysWhy() async throws {
    await #expect(throws: ServiceError.refused("no page")) { try await pages(#"{"data": []}"#) }
    await #expect(throws: ServiceError.refused("expired")) { try await pages(#"{"error": {"code": 190}}"#, 400) }
    await #expect(throws: ServiceError.refused("refused")) { try await pages(#"{"error": {"code": 200}}"#, 403) }
    await #expect(throws: ServiceError.refused("unreachable")) { try await pages("<html>", 502) }
    await #expect(throws: ServiceError.refused("unreachable")) { try await FacebookPage.all(for: "key") { _ in throw URLError(.notConnectedToInternet) } }
  }
}
