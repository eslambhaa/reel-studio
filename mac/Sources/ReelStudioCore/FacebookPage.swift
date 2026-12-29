/// Something to publish on, as Meta lists it. The user knows it by its name: two can look alike by number.
public struct FacebookPage: Decodable, Equatable, Identifiable, Sendable {
  public let id, name: String
}
