// Draws the app icon: swiftc -parse-as-library -target arm64-apple-macos15.0 -o /tmp/icon mac/scripts/icon.swift && /tmp/icon icon.png
// Then scripts/icon.sh makes mac/AppIcon.icns from it. Only run again when the logo changes.
import AppKit
import SwiftUI

func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255) }

struct IconArt: View {
  let tile = RoundedRectangle(cornerRadius: 186, style: .continuous)
  var body: some View {
    ZStack {
      tile
        .fill(MeshGradient(width: 3, height: 3,
          points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.52, 0.48], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
          colors: [rgb(122, 152, 238), rgb(204, 212, 247), rgb(241, 190, 166), rgb(204, 220, 250), rgb(250, 249, 252), rgb(245, 208, 190), rgb(234, 241, 250), rgb(146, 210, 194), rgb(214, 228, 226)]))
        .overlay { tile.strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.25), .white.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 7) }
        .frame(width: 824, height: 824)
        .shadow(color: .black.opacity(0.28), radius: 18, y: 14)
      glass(x: 352, w: 300, h: 372, r: 72, opacity: 0.55)
      glass(x: 446, w: 340, h: 470, r: 84, opacity: 0.94)
      front
    }
    .frame(width: 1024, height: 1024)
  }

  func glass(x: CGFloat, w: CGFloat, h: CGFloat, r: CGFloat, opacity: Double) -> some View {
    let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
    return shape
      .fill(LinearGradient(colors: [.white.opacity(opacity), .white.opacity(opacity * 0.82)], startPoint: .top, endPoint: .bottom))
      .overlay { shape.strokeBorder(LinearGradient(colors: [.white, .white.opacity(0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 5) }
      .frame(width: w, height: h)
      .shadow(color: rgb(40, 50, 90).opacity(0.22), radius: 22, x: 4, y: 14)
      .position(x: x, y: 512)
  }

  var front: some View {
    let shape = RoundedRectangle(cornerRadius: 96, style: .continuous)
    return shape
      .fill(LinearGradient(colors: [rgb(46, 47, 58), rgb(17, 17, 23)], startPoint: .top, endPoint: .bottom))
      .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.06), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: 5) }
      .overlay {
        ZStack {
          Play()
          Play().stroke(style: StrokeStyle(lineWidth: 46, lineJoin: .round))
        }
        .foregroundStyle(LinearGradient(colors: [.white, rgb(226, 230, 244)], startPoint: .top, endPoint: .bottom))
        .compositingGroup()
          .frame(width: 122, height: 146).offset(x: 8)
          .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
      }
      .frame(width: 396, height: 572)
      .shadow(color: rgb(20, 24, 60).opacity(0.38), radius: 30, x: 0, y: 20)
      .position(x: 610, y: 512)
  }
}

struct Play: Shape {
  func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.minY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)); $0.addLine(to: CGPoint(x: r.minX, y: r.maxY)); $0.closeSubpath() } }
}

@main struct Main {
  @MainActor static func main() throws {
    let renderer = ImageRenderer(content: IconArt())
    renderer.colorMode = .nonLinear
    let image = renderer.cgImage!
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
  }
}
