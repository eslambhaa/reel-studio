import ReelStudioCore
import SwiftUI

@main
struct ReelStudioApp: App {
  var body: some Scene {
    Window(AppInfo.name, id: "main") {
      Text(AppInfo.name)
        .frame(minWidth: 1000, maxWidth: .infinity, minHeight: 680, maxHeight: .infinity)
        .environment(\.layoutDirection, .rightToLeft)
    }
    .defaultSize(width: 1280, height: 860)
  }
}
