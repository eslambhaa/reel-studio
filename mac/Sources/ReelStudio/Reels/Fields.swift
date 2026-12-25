import AppKit
import ReelStudioCore
import SwiftUI

extension ReelProblem {
  var text: String {
    switch self {
    case .noVideo: "اختار فيديو الأول."
    case .tooShort: "الفيديو أقصر من 3 ثواني."
    case .tooLong(.instagram): "إنستجرام بياخد لحد 15 دقيقة. قصّر الفيديو أو اقفل إنستجرام."
    case .tooLong(.facebook): "فيسبوك بياخد لحد 90 ثانية. قصّر الفيديو أو اقفل فيسبوك."
    case .notVertical: "الفيديو مش بالطول، فممكن يتقص أو يظهر حواليه فراغ."
    case .captionTooLong: "الكابشن أطول من 2,200 حرف."
    case .tooManyHashtags: "الكابشن فيه أكتر من 30 هاشتاج."
    case .tooManyMentions: "الكابشن فيه أكتر من 20 منشن."
    case .keywordWithoutLink: "فيه كلمة رد من غير رابط الملف."
    case .linkWithoutKeyword: "فيه رابط ملف من غير كلمة الرد."
    case .noPlatform: "اختار منصة واحدة على الأقل."
    case .noTime: "اختار الميعاد."
    case .timePassed: "الميعاد ده عدّى. اختار ميعاد جديد."
    }
  }
}

extension Platform {
  var limit: String {
    switch self {
    case .instagram: "لحد 15 دقيقة"
    case .facebook: "لحد 90 ثانية"
    }
  }
}

/// Disabled, it is plain text: readable, and it can be selected and copied.
struct LabeledField: View {
  let title: String
  @Binding var text: String
  var prompt = ""
  var lines = 1
  /// Links read left to right.
  var isLatin = false
  /// When a card's title already says it.
  var hidesTitle = false
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if !hidesTitle {
        Text(title).font(.plex(13)).foregroundStyle(.token(.muted)).accessibilityHidden(true)
      }
      Group {
        if isEnabled {
          editable
        } else {
          Text(text.isEmpty ? "فاضي" : text)
            .foregroundStyle(.token(text.isEmpty ? .muted : .fg))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("\(title): \(text.isEmpty ? "فاضي" : text)")
        }
      }
      .font(.plex(15))
      .padding(.horizontal, 14).padding(.vertical, 11)
      .frame(minHeight: 46)
      .background { if isEnabled { RoundedRectangle(cornerRadius: 14).fill(.token(.fill)) } }
      .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) }
    }
  }

  @ViewBuilder private var editable: some View {
    if lines > 1 {
      ArabicTextEditor(text: $text).frame(height: CGFloat(lines) * 24)
        .overlay(alignment: .topLeading) {
          if text.isEmpty { Text(prompt).foregroundStyle(.token(.muted)).allowsHitTesting(false) }
        }
        .accessibilityLabel(title)
    } else {
      ArabicTextField(title: title, text: $text, prompt: prompt, isLatin: isLatin)
    }
  }
}

/// SwiftUI's fields follow the Mac's language, so on an English Mac Arabic starts from the left. These start from the
/// right, whatever the Mac's language.
struct ArabicTextField: NSViewRepresentable {
  let title: String
  @Binding var text: String
  var prompt = ""
  var isLatin = false
  var size: CGFloat = 15
  var weight = Font.Weight.regular
  @Environment(\.colorScheme) private var scheme
  @Environment(\.appTheme) private var theme

  func makeNSView(context: Context) -> NSTextField {
    let field = NSTextField()
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.lineBreakMode = .byTruncatingTail
    field.cell?.isScrollable = true
    field.cell?.wraps = false
    field.delegate = context.coordinator
    field.setAccessibilityLabel(title)
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    context.coordinator.text = $text
    let font = NSFont.plex(size, weight)
    field.font = font
    field.textColor = .token(.fg, dark: scheme == .dark, theme: theme)
    // A link is left to right inside, and still sits at the right like every other field.
    field.alignment = .right
    field.baseWritingDirection = isLatin && !text.isEmpty ? .leftToRight : .rightToLeft
    let style = NSMutableParagraphStyle()
    style.alignment = .right
    style.baseWritingDirection = .rightToLeft
    field.placeholderAttributedString = NSAttributedString(
      string: prompt,
      attributes: [
        .font: font, .foregroundColor: NSColor.token(.muted, dark: scheme == .dark, theme: theme),
        .paragraphStyle: style,
      ])
    if field.stringValue != text { field.stringValue = text }
  }

  func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var text: Binding<String>
    init(text: Binding<String>) { self.text = text }
    func controlTextDidChange(_ notification: Notification) {
      if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
    }
  }
}

struct ArabicTextEditor: NSViewRepresentable {
  @Binding var text: String
  @Environment(\.colorScheme) private var scheme
  @Environment(\.appTheme) private var theme

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    guard let view = scroll.documentView as? NSTextView else { return scroll }
    view.drawsBackground = false
    view.isRichText = false
    view.allowsUndo = true
    view.textContainerInset = .zero
    view.textContainer?.lineFragmentPadding = 0
    view.delegate = context.coordinator
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.text = $text
    guard let view = scroll.documentView as? NSTextView else { return }
    if view.string != text { view.string = text }
    view.font = .plex(15, .regular)
    view.textColor = .token(.fg, dark: scheme == .dark, theme: theme)
    view.insertionPointColor = view.textColor ?? .labelColor
    view.alignment = .right
    view.baseWritingDirection = .rightToLeft
  }

  func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var text: Binding<String>
    init(text: Binding<String>) { self.text = text }
    func textDidChange(_ notification: Notification) {
      if let view = notification.object as? NSTextView { text.wrappedValue = view.string }
    }
    /// Tab moves on, as in every form.
    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
      switch selector {
      case #selector(NSResponder.insertTab(_:)): view.window?.selectNextKeyView(nil)
      case #selector(NSResponder.insertBacktab(_:)): view.window?.selectPreviousKeyView(nil)
      default: return false
      }
      return true
    }
  }
}

/// The whole row is the switch.
struct SwitchRow: View {
  let title: String
  var detail = ""
  @Binding var isOn: Bool
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    if isEnabled {
      toggle
    } else {
      HStack {
        Text(title)
        Spacer()
        Text(isOn ? "أيوه" : "لأ")
      }
      .font(.plex(15)).foregroundStyle(.token(.fg)).frame(minHeight: 44)
      .accessibilityElement(children: .combine)
    }
  }

  private var toggle: some View {
    Toggle(isOn: $isOn) {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.plex(15)).foregroundStyle(.token(.fg))
        if !detail.isEmpty { Text(detail).font(.plex(13)).foregroundStyle(.token(.muted)) }
      }
    }
    .toggleStyle(PillToggle())
  }
}

private struct PillToggle: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack(spacing: 12) {
        configuration.label
        Spacer(minLength: 0)
        Capsule().fill(.token(configuration.isOn ? .infoInk : .muted))
          .frame(width: 48, height: 28)
          .overlay(alignment: configuration.isOn ? .trailing : .leading) {
            Circle().fill(.token(.card)).padding(3)
          }
          .selectionMotion(configuration.isOn)
      }
      .frame(minHeight: 56)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(.isToggle)
    .accessibilityValue(configuration.isOn ? "شغال" : "مقفول")
  }
}

/// A day and time, or nothing chosen yet.
struct TimeField: View {
  @Binding var date: Date?
  let now: Date
  @State private var isPicking = false
  @State private var choice = Date.now

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("الميعاد").font(.plex(13)).foregroundStyle(.token(.muted)).accessibilityHidden(true)
      Button {
        choice = max(date ?? .distantPast, TimeField.nextHour(after: .now))
        isPicking = true
      } label: {
        HStack {
          Text(date.map { ArabicDate.text($0, now: now) } ?? "اختار اليوم والساعة")
            .foregroundStyle(.token(date == nil ? .muted : .fg))
          Spacer()
          IconView(.calendar, size: 20).foregroundStyle(.token(.muted))
        }
        .font(.plex(15))
        .padding(.horizontal, 14).frame(minHeight: 46)
        .background(.token(.fill), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) }
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("الميعاد: \(date.map { ArabicDate.text($0, now: now) } ?? "لسه ما اخترتش")")
      .popover(isPresented: $isPicking) { TimePicker(date: $date, choice: $choice, isPicking: $isPicking) }
    }
  }

  static func nextHour(after date: Date, calendar: Calendar = .current) -> Date {
    calendar.nextDate(after: date, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime) ?? date
  }
}

struct TimePicker: View {
  @Binding var date: Date?
  @Binding var choice: Date
  @Binding var isPicking: Bool

  var body: some View {
    VStack(spacing: 12) {
      DatePicker("اليوم", selection: $choice, in: Date.now..., displayedComponents: .date)
        .datePickerStyle(.graphical).labelsHidden()
      DatePicker("الساعة", selection: $choice, displayedComponents: .hourAndMinute)
        .datePickerStyle(.field).font(.plex(15))
      Button("تمام") {
        // Whole minutes: the picker keeps hidden seconds.
        date = Date(timeIntervalSinceReferenceDate: (choice.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
        isPicking = false
      }
      .buttonStyle(PrimaryButton())
      .keyboardShortcut(.defaultAction)
    }
    .padding(20)
    .background(.token(.card))
  }
}

/// A page with its next step fixed at the bottom.
struct StepPage<Content: View, Bar: View>: View {
  @ViewBuilder let content: Content
  @ViewBuilder let bar: Bar

  var body: some View {
    VStack(spacing: 12) {
      ScrollView { VStack(alignment: .leading, spacing: 16) { content }.padding(.bottom, 4) }
      HStack(spacing: 10) { bar }
        .font(.plex(15)).foregroundStyle(.token(.fg))
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .card(radius: 28)
    }
  }
}

struct WarningRow: View {
  let text: String
  var isBad = false

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      IconView(.alert, size: 18)
      Text(text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
    .font(.plex(13)).foregroundStyle(.token(isBad ? .badInk : .warnInk))
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 14).padding(.vertical, 8)
    .background(.token(isBad ? .bad : .warn), in: .rect(cornerRadius: 14))
    .accessibilityElement(children: .combine)
  }
}

extension Binding where Value == String? {
  /// An empty field is no value.
  var orEmpty: Binding<String> {
    Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0.isEmpty ? nil : $0 })
  }
}

extension Binding where Value == ReelDraft {
  func platform(_ platform: Platform) -> Binding<Bool> {
    Binding<Bool>(
      get: { wrappedValue.platforms.contains(platform) },
      set: { if $0 { wrappedValue.platforms.insert(platform) } else { wrappedValue.platforms.remove(platform) } })
  }
}

/// "42 ثانية", "1:05 دقيقة"
extension VideoInfo {
  var length: String {
    let total = Int(seconds.rounded())
    return total < 60 ? "\(total) ثانية" : "\(total / 60):\(String(format: "%02d", total % 60)) دقيقة"
  }
}
