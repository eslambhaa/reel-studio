import ReelStudioCore
import SwiftUI

/// What the service sends, in the order it happens.
enum ReplyStep: String, CaseIterable {
  case word, comment, opening, gate, file
  var isMessage: Bool { self != .word && self != .comment }
}

/// One bubble of the private messages. `isTheirs`: the follower pressed the button before it.
struct ReplyLine: Identifiable, Equatable {
  let step: ReplyStep
  let text: String
  var buttons: [String] = []
  var isTheirs = false
  var id: String { "\(step.rawValue)\(isTheirs)" }

  static func conversation(_ texts: ReplyTexts, asksToFollow: Bool) -> [ReplyLine] {
    var lines = [
      ReplyLine(step: .opening, text: texts.opening, buttons: [texts.openingButton]),
      ReplyLine(step: .opening, text: texts.openingButton, isTheirs: true),
    ]
    if asksToFollow {
      lines += [ReplyLine(step: .gate, text: texts.gate, buttons: [texts.gateButton]), ReplyLine(step: .gate, text: texts.gateButton, isTheirs: true)]
    }
    return lines + [ReplyLine(step: .file, text: texts.final, buttons: [texts.finalButton] + texts.extraButtons.map(\.title))]
  }
}

/// How far the played conversation got. None is playing: everything is there.
struct ReplyProgress: Equatable {
  var isInMessages = false
  var comments = 0
  var lines = 0
  var isTyping = false
  var isPressing = false
}

/// A follower's phone, with what they get from these texts. It looks like the platforms' own apps on purpose, so its
/// letters, colours and icons are the system's and not ours.
struct ReplyPhone: View {
  let texts: ReplyTexts
  let asksToFollow: Bool
  let keyword: String
  let platform: Platform
  let account: String
  let picture: CGImage?
  let selected: ReplyStep
  let progress: ReplyProgress?
  let select: (ReplyStep) -> Void

  @Environment(\.accessibilityReduceMotion) private var isStill

  private var isInMessages: Bool { progress?.isInMessages ?? selected.isMessage }
  private var isFacebook: Bool { platform == .facebook }
  private var answer: String? { texts.publicReplies.first { !$0.allSatisfy(\.isWhitespace) } }

  var body: some View {
    VStack(spacing: 0) {
      statusBar
      if isInMessages { messages } else { comments }
    }
    .padding(.bottom, 20)
    .frame(width: 288, height: 610, alignment: .top)
    .background(alignment: .bottom) { if !isInMessages { Ink.sheet.frame(height: 60) } }
    .background(isInMessages ? Ink.page : .black)
    .overlay(alignment: .bottom) { Capsule().fill(Ink.text).frame(width: 104, height: 4).padding(.bottom, 7) }
    .clipShape(.rect(cornerRadius: 44, style: .continuous))
    .modifier(PhoneBody())
    .environment(\.layoutDirection, .rightToLeft)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("معاينة الرد على \(platform.title)")
  }

  private var statusBar: some View {
    HStack {
      Text(verbatim: "9:41").font(.system(size: 13, weight: .semibold))
      Spacer()
      HStack(spacing: 4) { Image(systemName: "cellularbars"); Image(systemName: "wifi"); Image(systemName: "battery.100") }.font(.system(size: 11))
    }
    .frame(height: 26)
    // Over the row and not in it: the clock and the battery are not equally wide.
    .overlay {
      Capsule().fill(.black).frame(width: 86, height: 25)
        .overlay(alignment: .trailing) { Circle().fill(Color(white: 0.13)).frame(width: 9, height: 9).padding(.trailing, 9) }
    }
    .environment(\.layoutDirection, .leftToRight)
    .foregroundStyle(isInMessages ? Ink.text : .white)
    .padding(.horizontal, 22).padding(.top, 11).padding(.bottom, 6)
    .accessibilityHidden(true)
  }

  // MARK: Comments

  private var comments: some View {
    VStack(spacing: 10) {
      Color(white: 0.16)
        .overlay {
          if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill() } else { Image(systemName: "play.fill").foregroundStyle(.white.opacity(0.6)) }
        }
        .frame(width: 112, height: 180).clipShape(.rect(cornerRadius: 9)).accessibilityHidden(true)
      VStack(spacing: 0) {
        Capsule().fill(Ink.quiet.opacity(0.45)).frame(width: 36, height: 4).padding(.top, 8)
        Text(isFacebook ? "أهم التعليقات" : "التعليقات").font(.system(size: 14, weight: .bold)).padding(.vertical, 9)
        Ink.line.frame(height: 0.5)
        VStack(alignment: .leading, spacing: isFacebook ? 10 : 15) {
          if progress.map({ $0.comments > 0 }) ?? true {
            Button { select(.word) } label: { comment("سارة", .pink, keyword, "2 د") }
              .buttonStyle(.bare(14)).modifier(Chosen(isOn: progress == nil && selected == .word, radius: 14)).transition(Self.arrival)
          }
          if let answer, progress.map({ $0.comments > 1 }) ?? true {
            Button { select(.comment) } label: { comment(account, nil, answer, "الآن · الناشر") }
              .buttonStyle(.bare(14))
              .modifier(Chosen(isOn: progress == nil && selected == .comment, radius: 14)).padding(.leading, 36).transition(Self.arrival)
          }
          comment("أحمد", .indigo, "شرح ممتاز، تسلم إيدك", "5 د")
        }
        .padding(13)
        Spacer(minLength: 0)
        HStack {
          Text(isFacebook ? "اكتب تعليقًا…" : "إضافة تعليق…").font(.system(size: 13))
          Spacer()
          Image(systemName: "face.smiling")
        }
        .foregroundStyle(Ink.quiet).padding(.horizontal, 13).frame(height: 38)
        .background(isFacebook ? Ink.bubble : .clear, in: .capsule)
        .overlay { if !isFacebook { Capsule().strokeBorder(Ink.line) } }
        .padding(.horizontal, 12).accessibilityHidden(true)
      }
      .foregroundStyle(Ink.text)
      .frame(maxWidth: .infinity).background(Ink.sheet).clipShape(.rect(topLeadingRadius: 15, topTrailingRadius: 15))
    }
  }

  /// `tint`: none is the account's own.
  private func comment(_ name: String, _ tint: Color?, _ text: String, _ time: String) -> some View {
    HStack(alignment: .top, spacing: 9) {
      Face(name: name, tint: tint, size: tint == nil ? 24 : 30)
      VStack(alignment: .leading, spacing: 2) {
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 5) {
            Text(name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            if !isFacebook { Text(time).font(.system(size: 11)).foregroundStyle(Ink.quiet) }
          }
          Text(text).font(.system(size: 13)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(isFacebook ? EdgeInsets(top: 7, leading: 11, bottom: 7, trailing: 11) : EdgeInsets())
        .background(isFacebook ? Ink.bubble : .clear, in: .rect(cornerRadius: 16))
        HStack(spacing: 12) {
          if isFacebook { Text(time); Text("أعجبني").fontWeight(.semibold) }
          Text("رد").fontWeight(.semibold)
        }
        .font(.system(size: 11)).foregroundStyle(Ink.quiet).padding(.horizontal, isFacebook ? 11 : 0)
      }
      Spacer(minLength: 0)
      if !isFacebook { Image(systemName: "heart").font(.system(size: 12)).foregroundStyle(Ink.quiet).padding(.top, 6).accessibilityHidden(true) }
    }
    .foregroundStyle(Ink.text).contentShape(.rect).accessibilityElement(children: .combine)
  }

  // MARK: Messages

  private var messages: some View {
    let all = ReplyLine.conversation(texts, asksToFollow: asksToFollow)
    let lines = progress.map { Array(all.prefix($0.lines)) } ?? all
    return VStack(spacing: 0) {
      HStack(spacing: 9) {
        Image(systemName: "chevron.backward").font(.system(size: 16, weight: .medium))
        Face(name: account, tint: nil, size: 30).modifier(StoryRing(isOn: !isFacebook))
        VStack(alignment: .leading, spacing: 0) {
          Text(account).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
          Text(isFacebook ? "صفحة" : "إنستجرام").font(.system(size: 11)).foregroundStyle(Ink.quiet)
        }
        Spacer(minLength: 0)
        Image(systemName: isFacebook ? "phone.fill" : "phone")
        Image(systemName: isFacebook ? "video.fill" : "video")
      }
      .font(.system(size: 15)).foregroundStyle(isFacebook ? Ink.blue : Ink.text)
      .padding(.horizontal, 14).padding(.vertical, 8).accessibilityHidden(true)
      Ink.line.frame(height: 0.5)
      ScrollViewReader { chat in
        ScrollView {
          VStack(alignment: .leading, spacing: 7) {
            Text("اليوم 9:41 ص").font(.system(size: 11)).foregroundStyle(Ink.quiet).frame(maxWidth: .infinity).padding(.bottom, 2)
            ForEach(lines) { line in
              bubble(line, isPressed: progress?.isPressing == true && line == lines.last).id(line.id).transition(Self.arrival)
            }
            if progress?.isTyping == true { TypingDots(name: account).id("typing").transition(Self.arrival) }
            Color.clear.frame(height: 4).id("end")
          }
          .padding(.horizontal, 11).padding(.top, 10)
        }
        .scrollIndicators(.never).defaultScrollAnchor(.bottom)
        .onChange(of: progress) { chat.scrollTo("end", anchor: .bottom) }
        .onChange(of: selected) {
          guard progress == nil, let line = lines.first(where: { $0.step == selected }) else { return }
          withAnimation(isStill ? nil : .smooth(duration: 0.35)) { chat.scrollTo(line.id) }
        }
      }
      HStack(spacing: 10) {
        Circle().fill(mine).frame(width: 29, height: 29).overlay { Image(systemName: "camera.fill").font(.system(size: 12)).foregroundStyle(.white) }
        Text(isFacebook ? "Aa" : "مراسلة…").font(.system(size: 13)).foregroundStyle(Ink.quiet)
        Spacer()
        Image(systemName: "mic")
        Image(systemName: "photo")
      }
      .font(.system(size: 15)).foregroundStyle(Ink.text)
      .padding(5).padding(.trailing, 8).background(Ink.bubble, in: .capsule).padding(.horizontal, 11).padding(.top, 6)
      .accessibilityHidden(true)
    }
  }

  @ViewBuilder private func bubble(_ line: ReplyLine, isPressed: Bool) -> some View {
    if line.isTheirs {
      Text(line.text).font(.system(size: 13)).foregroundStyle(.white).lineLimit(1)
        .padding(.horizontal, 13).padding(.vertical, 8).background(mine, in: .rect(cornerRadius: 18))
        .frame(maxWidth: .infinity, alignment: .trailing)
    } else {
      HStack(alignment: .bottom, spacing: 7) {
        Face(name: account, tint: nil, size: 24)
        Button { select(line.step) } label: {
          VStack(alignment: .leading, spacing: 8) {
            Text(line.text).font(.system(size: 13)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            VStack(spacing: 5) {
              ForEach(Array(line.buttons.enumerated()), id: \.offset) { _, title in
                Text(title.isEmpty ? " " : title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                  .frame(maxWidth: .infinity).padding(.vertical, 8).background(Ink.button, in: .rect(cornerRadius: 10))
              }
              .scaleEffect(isPressed ? 0.95 : 1).opacity(isPressed ? 0.55 : 1)
            }
          }
          .padding(9).frame(width: 196, alignment: .leading).background(Ink.bubble, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.bare(18))
        .modifier(Chosen(isOn: progress == nil && selected == line.step, radius: 18))
        .accessibilityHint("يفتح نصها للتعديل")
      }
    }
  }

  private var mine: AnyShapeStyle {
    isFacebook ? AnyShapeStyle(Ink.blue) : AnyShapeStyle(LinearGradient(colors: [Color(red: 0.55, green: 0.24, blue: 0.98), Color(red: 0.29, green: 0.36, blue: 0.98)], startPoint: .top, endPoint: .bottom))
  }

  private static let arrival = AnyTransition.asymmetric(insertion: .opacity.combined(with: .offset(y: 14)).combined(with: .scale(scale: 0.96)), removal: .identity)
}

/// Colours of the platforms' apps, light and dark.
private enum Ink {
  static let page = pair(0xFFFFFF, 0x000000), sheet = pair(0xFFFFFF, 0x262626), text = pair(0x000000, 0xF5F5F5), quiet = pair(0x6B6B6B, 0xA8A8A8)
  static let bubble = pair(0xEFEFEF, 0x2B2B2B), button = pair(0xFFFFFF, 0x3F3F3F), line = pair(0xDBDBDB, 0x3A3A3A)
  static let blue = Color(red: 0, green: 0.45, blue: 0.95)

  private static func pair(_ light: Int, _ dark: Int) -> Color {
    Color(
      nsColor: NSColor(name: nil) { look in
        let hex = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(srgbRed: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1)
      })
  }
}

/// A letter in place of a picture.
private struct Face: View {
  let name: String
  let tint: Color?
  let size: CGFloat

  var body: some View {
    Circle().fill((tint ?? Color(red: 0.36, green: 0.27, blue: 0.2)).gradient).frame(width: size, height: size)
      .overlay { Text(name.prefix(1).uppercased()).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white) }
      .accessibilityHidden(true)
  }
}

private struct StoryRing: ViewModifier {
  let isOn: Bool
  func body(content: Content) -> some View {
    content.padding(isOn ? 2 : 0).overlay {
      if isOn {
        Circle().strokeBorder(
          LinearGradient(colors: [.yellow, .pink, .purple], startPoint: .bottomLeading, endPoint: .topTrailing), lineWidth: 2
        ).padding(-2)
      }
    }
  }
}

/// The message whose words are open beside the phone.
private struct Chosen: ViewModifier {
  let isOn: Bool
  let radius: CGFloat
  func body(content: Content) -> some View {
    content.overlay { if isOn { RoundedRectangle(cornerRadius: radius + 3).strokeBorder(.token(.infoInk), lineWidth: 2).padding(-4).transition(.opacity) } }
      .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}

private struct TypingDots: View {
  let name: String
  @State private var isUp = false
  var body: some View {
    HStack(alignment: .bottom, spacing: 7) {
      Face(name: name, tint: nil, size: 24)
      HStack(spacing: 4) {
        ForEach(0..<3, id: \.self) { n in
          Circle().fill(Ink.quiet).frame(width: 7, height: 7).offset(y: isUp ? -3 : 1).opacity(isUp ? 1 : 0.4)
            .animation(.easeInOut(duration: 0.35).repeatForever().delay(Double(n) * 0.13), value: isUp)
        }
      }
      .padding(13).background(Ink.bubble, in: .rect(cornerRadius: 18))
    }
    .onAppear { isUp = true }.accessibilityHidden(true)
  }
}

/// The metal, the black edge and the side buttons.
private struct PhoneBody: ViewModifier {
  func body(content: Content) -> some View {
    content
      .padding(8).background(.black, in: .rect(cornerRadius: 52, style: .continuous))
      .padding(3.5)
      .background {
        ZStack {
          HStack {
            VStack(spacing: 12) { key(24); key(44); key(44) }.offset(x: -2, y: -118)
            Spacer()
            key(72).offset(x: 2, y: -94)
          }
          .environment(\.layoutDirection, .leftToRight)
          RoundedRectangle(cornerRadius: 55.5, style: .continuous).fill(
            LinearGradient(colors: [.init(white: 0.8), .init(white: 0.5), .init(white: 0.7), .init(white: 0.42), .init(white: 0.76)], startPoint: .topLeading, endPoint: .bottomTrailing))
          RoundedRectangle(cornerRadius: 55.5, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 0.7)
        }
        .compositingGroup().shadow(color: .black.opacity(0.2), radius: 16, y: 10)
      }
  }

  private func key(_ height: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: 1.5).fill(LinearGradient(colors: [.init(white: 0.62), .init(white: 0.38)], startPoint: .leading, endPoint: .trailing))
      .frame(width: 4, height: height)
  }
}
