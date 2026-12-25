import AppKit
import Foundation
import Testing

@testable import ReelStudio

@Suite struct IconTests {
  let folder = resourcesDirectory.appending(path: "Icons")

  @Test func everyIconHasAFileAndEveryFileAnIcon() throws {
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter {
      $0.hasSuffix(".svg")
    }
    #expect(Set(files) == Set(Icon.allCases.map { "\($0.rawValue).svg" }))
  }

  @Test(arguments: Icon.allCases) func everyIconDrawsSomething(icon: Icon) throws {
    let image = try #require(icon.image(in: folder))
    #expect(image.isTemplate)  // takes the text's colour
    let bitmap = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    image.draw(in: NSRect(x: 0, y: 0, width: 48, height: 48))
    let inked = (0..<48 * 48).filter {
      bitmap.colorAt(x: $0 % 48, y: $0 / 48)!.alphaComponent > 0.5
    }.count
    #expect((50..<48 * 24).contains(inked), "\(inked) pixels")
  }

  @Test func theLicenceIsIncluded() throws {
    let text = try String(contentsOf: folder.appending(path: "LICENSE.txt"), encoding: .utf8)
    #expect(text.contains("MIT License") && text.contains("Hugeicons"))
  }
}
