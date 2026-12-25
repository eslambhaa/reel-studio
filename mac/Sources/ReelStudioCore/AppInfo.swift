import Foundation

public enum AppInfo {
  public static let name = "Reel Studio"
  public static let bundleID = "com.eslambahaa.reelstudio"

  public static func dataDirectory() throws -> URL {
    try FileManager.default
      .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent(name, isDirectory: true)
  }
}
