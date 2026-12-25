import SwiftUI
import Testing

@testable import ReelStudio

@Test func reduceMotionTurnsMotionOff() {
  #expect(Motion.selection(reduced: true) == nil)
  #expect(Motion.selection(reduced: false) != nil)
}
