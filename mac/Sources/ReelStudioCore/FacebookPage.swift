import Foundation

/// A page the user's key may publish on.
public struct FacebookPage: Decodable, Equatable, Identifiable, Sendable {
  public let id, name: String

  /// Asked of Meta itself, and nothing is kept. The user knows a page by its name: its number is hard to find, and two
  /// pages can look alike.
  public static func all(for token: String, http: HTTP = Web.http) async throws(ServiceError) -> [FacebookPage] {
    struct Answer: Decodable {
      struct Refusal: Decodable { let code: Int? }
      let data: [FacebookPage]?
      let error: Refusal?
    }
    let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
    var request = URLRequest(url: URL(string: "https://graph.facebook.com/v27.0/me/accounts?fields=id,name&limit=100")!)
    request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    guard let (data, _) = try? await http(request), let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
      throw .refused("unreachable")
    }
    if let error = answer.error { throw .refused(error.code == 190 ? "expired" : "refused") }
    guard let pages = answer.data, !pages.isEmpty else { throw .refused("no page") }
    return pages
  }
}
