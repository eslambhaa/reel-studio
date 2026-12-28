import ReelStudioCore
import SwiftUI
import UserNotifications

/// Only the user can share a reel as a story that opens it: Instagram does not let an app do it.
struct StoryRows: View {
  let model: AppModel

  var body: some View {
    ForEach(model.storiesToShare) { entry in
      HStack(spacing: 12) {
        CoverTile(picture: model.library?.media.picture(of: entry.reel)).frame(width: 34, height: 46)
        VStack(alignment: .leading, spacing: 0) {
          Text("شارك «\(entry.reel.title)» في الاستوري").font(.plex(15)).lineLimit(1)
          Text("من موبايلك: افتح الريل، دوس مشاركة، وبعدها «إضافة إلى القصة».").font(.plex(13)).foregroundStyle(.token(.muted))
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        Button("شاركته") { Task { await model.finishStory(entry.id) } }.buttonStyle(QuietButton()).accessibilityLabel("شاركت \(entry.reel.title)")
      }
      .padding(.vertical, 10)
    }
  }
}

/// The Mac's own notices. Only the real app has them: anything else that runs this code, like the tests, would crash.
@MainActor enum Notice {
  private static var center: UNUserNotificationCenter? { Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil }

  static func ask() {
    guard let center else { return }
    Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
  }

  /// `id`: the same one takes the place of an older one.
  static func tell(_ id: String, _ title: String, _ text: String) {
    guard let center else { return }
    let content = UNMutableNotificationContent()
    (content.title, content.body, content.sound) = (title, text, .default)
    center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
  }
}
