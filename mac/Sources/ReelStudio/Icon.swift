import AppKit
import SwiftUI

/// Huge Icons (MIT), one SVG file per case in Resources/Icons. scripts/build-app.sh reads the list below.
enum Icon: String, CaseIterable {
  case add, alert, bell, calendar, check, clock, close, edit, eye, folder
  case help, home, image, info, link, lock, look, next, play, previous, reload, reply, settings, stats, trash, upload
  case cloud, facebook, instagram, tiktok, youtube

  static let directory: URL? = {
    let bundled = Bundle.main.resourceURL?.appending(path: "Icons")
    #if DEBUG
      // `swift run` has no app bundle.
      if let bundled, FileManager.default.fileExists(atPath: bundled.path) { return bundled }
      return URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Resources/Icons")
    #else
      return bundled
    #endif
  }()

  func image(in folder: URL? = Icon.directory) -> NSImage? {
    guard let folder else { return nil }
    let image = NSImage(contentsOf: folder.appending(path: "\(rawValue).svg"))
    image?.isTemplate = true
    return image
  }
}

/// Decoration only: the words beside it, or the button's label, say what it means.
struct IconView: View {
  let icon: Icon
  let size: CGFloat
  @MainActor private static var loaded: [Icon: NSImage] = [:]

  init(_ icon: Icon, size: CGFloat = 24) { (self.icon, self.size) = (icon, size) }

  var body: some View {
    Image(nsImage: image).resizable().frame(width: size, height: size).accessibilityHidden(true)
  }

  private var image: NSImage {
    if let image = Self.loaded[icon] { return image }
    let image = icon.image() ?? NSImage()
    Self.loaded[icon] = image
    return image
  }
}
