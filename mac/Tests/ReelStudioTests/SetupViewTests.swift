import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

@MainActor @Suite struct SetupViewTests {
  @Test func theCloudflareLinkAsksForTheThreePermissions() throws {
    let parts = try #require(URLComponents(url: SetupLinks.cloudflareKey, resolvingAgainstBaseURL: false))
    let value = try #require(parts.queryItems?.first { $0.name == "permissionGroupKeys" }?.value)
    let keys = try JSONDecoder().decode([[String: String]].self, from: Data(value.utf8))
    #expect(keys.map { $0["key"] } == ["workers_scripts", "workers_kv_storage", "d1"])
    #expect(keys.allSatisfy { $0["type"] == "edit" })
    #expect(SetupLinks.cloudflareKey.absoluteString.contains("%5B%7B%22key%22"))
  }

  @Test func theSetupIsRememberedAndSeesWhatWorks() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    let library = try Library(directory: directory)
    let model = AppModel(replies: Replies(secrets: secrets)) { library }
    await model.load()
    await model.replies.refresh(in: library.store)
    await model.noteSetup()
    #expect(model.setup.current == .account && model.hasReadSetup)
    await model.confirmAccount()
    try await library.store.add([
      ReplyLogEntry(id: 1, ruleID: UUID(), username: "f", comment: "", result: .fileSent, at: .now)
    ])
    let again = AppModel(replies: Replies(secrets: secrets)) { library }
    await again.load()
    await again.noteSetup()
    #expect(again.setup.current == .service)
    await again.replies.refresh(in: library.store)
    await again.noteSetup()
    #expect(again.setup.current == nil, "a file that arrived proves all of it")
    #expect(!again.report().contains("example"))
  }

  @Test func everyStepAndWaitHasWords() {
    #expect(Set(SetupStep.allCases.map(\.title)).count == 4 && Set(SetupStep.allCases.map(\.why)).count == 4)
    let results: [ReplyResult?] = [nil, .sent, .askedToFollow, .failed, .fileSent]
    #expect(Set(results.map(SetupView.waiting)).count == 5)
    #expect(Screen.setup.title != Screen.home.title && Screen.setup.tab == .home)
  }
}
