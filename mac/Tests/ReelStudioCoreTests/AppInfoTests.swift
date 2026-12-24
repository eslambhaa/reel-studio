import Testing

@testable import ReelStudioCore

@Test func identity() throws {
  #expect(AppInfo.name == "Reel Studio")
  #expect(AppInfo.bundleID == "com.eslambahaa.reelstudio")
  #expect(try AppInfo.dataDirectory().path.hasSuffix("/Application Support/Reel Studio"))
}
