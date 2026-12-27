import Foundation

@testable import ReelStudioCore

/// A server that answers from a closure and remembers what it was asked.
actor FakeHTTP {
  struct Call: Sendable {
    let method: String
    let path: String
    let host: String
    let headers: [String: String]
    let body: String
    var name: String { "\(method) \(path)" }
  }
  enum Answer: Sendable {
    case json(String, Int = 200)
    case answer(String, Int, [String: String])
    case offline
  }
  private(set) var calls: [Call] = []
  private let answer: @Sendable (Call, Int) -> Answer

  /// The number counts the calls with the same name, from 1.
  init(_ answer: @escaping @Sendable (Call, Int) -> Answer) { self.answer = answer }

  nonisolated var http: HTTP { { try await self.respond($0) } }

  private func respond(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
    let url = request.url!
    let query = url.query().map { "?\($0)" } ?? ""
    let call = Call(
      method: request.httpMethod ?? "GET", path: url.path() + query, host: url.host() ?? "", headers: request.allHTTPHeaderFields ?? [:],
      body: String(decoding: request.httpBody ?? Data(), as: UTF8.self))
    calls.append(call)
    switch answer(call, calls.count { $0.name == call.name }) {
    case .offline: throw URLError(.notConnectedToInternet)
    case .answer(let text, let status, let headers):
      return (Data(text.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!)
    case .json(let text, let status):
      return (Data(text.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
  }
}
