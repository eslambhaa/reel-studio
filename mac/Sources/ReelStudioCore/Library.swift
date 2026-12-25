import Foundation

/// Everything the app keeps in its folder: the database, and the files beside it.
public struct Library: Sendable {
  public let store: ReelStore
  public let media: MediaStore
  /// Held as long as the library is.
  private let lock: FolderLock?

  public init(store: ReelStore, media: MediaStore) { (self.store, self.media, lock) = (store, media, nil) }

  /// `exclusive`: fails while another copy of the app has the folder open.
  public init(directory: URL, exclusive: Bool = false) throws {
    try self.init(directory: directory, exclusive: exclusive, discard: MediaStore.toTrash)
  }

  init(directory: URL, exclusive: Bool = false, discard: @escaping @Sendable (URL) throws -> Void) throws {
    lock = exclusive ? try FolderLock(directory: directory) : nil
    store = try ReelStore(directory: directory)
    media = MediaStore(directory: directory, discard: discard)
    media.clearLeftovers()
    // Only when no other copy of the app can be adding a video right now.
    if exclusive { media.discardUnknown(keeping: store.idsAtOpen) }
  }
}

/// The system lets go of it when the app ends, even after a crash.
private final class FolderLock: Sendable {
  private let descriptor: Int32

  init(directory: URL) throws {
    try? FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    descriptor = open(directory.appending(path: ".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw DatabaseError.failed("Cannot lock the folder") }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      close(descriptor)
      throw DatabaseError.failed("Another copy of the app is open")
    }
  }

  deinit { close(descriptor) }
}
