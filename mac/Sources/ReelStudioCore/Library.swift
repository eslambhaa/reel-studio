import Foundation

/// Everything the app keeps in its folder: the database, and the files beside it.
public struct Library: Sendable {
  public let store: ReelStore
  public let media: MediaStore

  public init(store: ReelStore, media: MediaStore) { (self.store, self.media) = (store, media) }

  public init(directory: URL) throws {
    self.init(store: try ReelStore(directory: directory), media: MediaStore(directory: directory))
    media.clearIncoming()
  }
}
