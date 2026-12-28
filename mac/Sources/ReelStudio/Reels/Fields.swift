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
    case .tooLong(.youtube): "يوتيوب بياخد الريل لحد 3 دقايق. قصّر الفيديو أو اقفل يوتيوب."
    case .tooLong(.tiktok): "تيك توك بياخد من الكمبيوتر لحد 30 دقيقة. قصّر الفيديو أو اقفل تيك توك."
    case .badYouTubeTitle: "يوتيوب محتاج عنوان لحد 100 حرف، ومن غير علامتي < و>. عدّل العنوان اللي فوق."
    case .badYouTubeCaption: "يوتيوب مش بيقبل علامتي < و> في الكابشن. شيلهم أو اقفل يوتيوب."
    case .notVertical: "الفيديو مش بالطول، فممكن يتقص أو يظهر حواليه فراغ."
    case .tooWide: "إنستجرام بياخد لحد 2K، والفيديو ده أكبر. صدّره 2K أو 1080، أو اقفل إنستجرام."
    case .tooLarge: "الفيديو أكبر من \(Upload.largest / 1_000_000) ميجا. صدّره بحجم أصغر، أو اقفل إنستجرام وفيسبوك."
    case .tooHeavy: "الفيديو تقيل، وإنستجرام ممكن يرفضه. الأضمن تصدّره بجودة لحد 25 ميجابت (25 Mbps)."
    case .badFormat: "إنستجرام وفيسبوك مش هياخدوا الملف ده زي ما هو. صدّره MP4 بترميز H.264 ومسار صوت واحد AAC، وبسرعة 30 أو 60."
    case .badFacebookShape: "فيسبوك مش هياخد المقاس ده. صدّره 1080×1920، أو اقفل فيسبوك."
    case .hiddenCut: "فيه جزء مقصوص لسه جوه الملف، وممكن يظهر للناس. صدّر الفيديو من جديد بعد القص."
    case .captionTooLong: "الكابشن أطول من 2,200 حرف."
    case .tooManyHashtags: "الكابشن فيه أكتر من 30 هاشتاج."
    case .tooManyMentions: "الكابشن فيه أكتر من 20 منشن."
    case .keywordWithoutLink: "فيه رد من غير رابط الملف."
    case .linkWithoutKeyword: "فيه رابط ملف من غير كلمة الرد."
    case .keywordTooLong: "كلمة الرد أطول من 50 حرف. اختار كلمة قصيرة."
    case .notAStory: "الاستوري لحد 60 ثانية و100 ميجا. اقفل الاستوري للريل ده."
    case .firstCommentTooLong: "أول كومنت أطول من 2,200 حرف."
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
    case .youtube: "لحد 3 دقايق، وبينزل Short"
    case .tiktok: "التطبيق هيجهّز الفيديو والكابشن، وانت تنزّله بنفسك."
    }
  }

  /// YouTube needs a channel, and TikTok is posted by hand, so nobody gets them without choosing them.
  var isOnAtFirst: Bool { self == .instagram || self == .facebook }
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
  @State private var isFocused = false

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
      .fixedSize(horizontal: false, vertical: true)  // a crowded page would squeeze the box and not the text in it
      .background { if isEnabled { RoundedRectangle(cornerRadius: 14).fill(.token(.fill)) } }
      .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) }
      .focusMark(isFocused && isEnabled, radius: 14)
      .onChange(of: isEnabled) { isFocused = false }  // the field itself is replaced
    }
  }

  @ViewBuilder private var editable: some View {
    if lines > 1 {
      ArabicTextEditor(title: title, text: $text, onFocus: { isFocused = $0 }).frame(height: CGFloat(lines) * 24)
        .overlay(alignment: .topLeading) {
          if text.isEmpty { Text(prompt).foregroundStyle(.token(.muted)).allowsHitTesting(false) }
        }
    } else {
      ArabicTextField(title: title, text: $text, prompt: prompt, isLatin: isLatin, onFocus: { isFocused = $0 })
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
  /// The system tells no one when a field gets the keyboard.
  var onFocus: (Bool) -> Void = { _ in }
  @Environment(\.colorScheme) private var scheme
  @Environment(\.appTheme) private var theme

  func makeNSView(context: Context) -> NSTextField {
    let field = Field()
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
    (field as? Field)?.onFocus = onFocus
    let font = NSFont.plex(size, weight)
    field.font = font
    field.textColor = .token(.fg, dark: scheme == .dark, theme: theme)
    // A link is left to right inside, and still sits at the right like every other field. Never by what is typed: a
    // change here ends the typing.
    field.alignment = .right
    field.baseWritingDirection = isLatin ? .leftToRight : .rightToLeft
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

  private final class Field: NSTextField {
    var onFocus: (Bool) -> Void = { _ in }

    override func becomeFirstResponder() -> Bool {
      let accepted = super.becomeFirstResponder()
      if accepted { onFocus(true) }
      return accepted
    }

    override func textDidEndEditing(_ notification: Notification) {
      super.textDidEndEditing(notification)
      onFocus(currentEditor() != nil)  // Return ends the editing and keeps the field
    }
  }
}

struct ArabicTextEditor: NSViewRepresentable {
  let title: String
  @Binding var text: String
  var onFocus: (Bool) -> Void = { _ in }
  @Environment(\.colorScheme) private var scheme
  @Environment(\.appTheme) private var theme

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = Editor.scrollableTextView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    guard let view = scroll.documentView as? NSTextView else { return scroll }
    view.drawsBackground = false
    view.isRichText = false
    view.allowsUndo = true
    view.setAccessibilityLabel(title)
    view.textContainerInset = .zero
    view.textContainer?.lineFragmentPadding = 0
    view.delegate = context.coordinator
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.text = $text
    guard let view = scroll.documentView as? NSTextView else { return }
    (view as? Editor)?.onFocus = onFocus
    if view.string != text {
      view.string = text
      view.undoManager?.removeAllActions()  // its steps are about the text that was here before
    }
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

  private final class Editor: NSTextView {
    var onFocus: (Bool) -> Void = { _ in }

    override func becomeFirstResponder() -> Bool {
      let accepted = super.becomeFirstResponder()
      if accepted { onFocus(true) }
      return accepted
    }

    override func resignFirstResponder() -> Bool {
      let accepted = super.resignFirstResponder()
      if accepted { onFocus(false) }
      return accepted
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
        // Off is hollow. Filled in another dark colour it was taken for on.
        Capsule().fill(.token(configuration.isOn ? .infoInk : .card))
          .strokeBorder(.token(configuration.isOn ? .infoInk : .muted), lineWidth: 2)
          .frame(width: 48, height: 28)
          .overlay(alignment: configuration.isOn ? .trailing : .leading) {
            Circle().fill(.token(configuration.isOn ? .card : .muted)).padding(configuration.isOn ? 3 : 6)
          }
          .selectionMotion(configuration.isOn)
      }
      .frame(minHeight: 56)
      .contentShape(.rect)
    }
    .buttonStyle(.bare(14))
    .accessibilityAddTraits(.isToggle)
    .accessibilityValue(configuration.isOn ? "شغال" : "مقفول")
  }
}

/// A day and time, or nothing chosen yet.
struct TimeField: View {
  @Binding var date: Date?
  let now: Date
  var best: Date?
  @State private var isPicking = false
  @State private var choice = Date.now

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("الميعاد").font(.plex(13)).foregroundStyle(.token(.muted)).accessibilityHidden(true)
      Button {
        choice = TimeField.start(saved: date, now: .now)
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
      .buttonStyle(.bare(14))
      .accessibilityLabel("الميعاد: \(date.map { ArabicDate.text($0, now: now) } ?? "لسه ما اخترتش")")
      .popover(isPresented: $isPicking) { TimePicker(date: $date, choice: $choice, isPicking: $isPicking, best: best) }
    }
  }

  /// The saved time, or the next whole hour when there is none to keep.
  static func start(saved: Date?, now: Date) -> Date {
    if let saved, saved > now { return saved }
    return nextHour(after: now)
  }

  static func nextHour(after date: Date, calendar: Calendar = .current) -> Date {
    calendar.nextDate(after: date, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime) ?? date
  }
}

struct TimePicker: View {
  @Binding var date: Date?
  @Binding var choice: Date
  @Binding var isPicking: Bool
  /// When this account does best, if that is known.
  var best: Date?
  @State private var month: MonthGrid?
  @FocusState private var monthHasFocus: Bool
  private let calendar = Calendar.current

  var body: some View {
    let month = month ?? MonthGrid(containing: choice)
    let today = calendar.startOfDay(for: .now)
    VStack(spacing: 14) {
      HStack {
        arrow(.previous, "الشهر اللي فات") { self.month = month.moved(by: -1) }
          .disabled(month == MonthGrid(containing: .now))
        Spacer()
        Text(month.title).font(.plex(15, .semibold)).accessibilityAddTraits(.isHeader)
        Spacer()
        arrow(.next, "الشهر الجاي") { self.month = month.moved(by: 1) }
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
        ForEach(month.weekdays, id: \.self) { name in
          Text(name.replacingOccurrences(of: "ال", with: "", options: .anchored)).font(.plex(12)).lineLimit(1)
            .minimumScaleFactor(0.7).foregroundStyle(.token(.muted)).accessibilityHidden(true)
        }
        ForEach(Array(month.days.enumerated()), id: \.offset) { _, day in
          if let day { dayButton(day).disabled(day < today) } else { Color.clear.frame(height: 40) }
        }
      }
      .focusable()
      .focused($monthHasFocus)
      .focusEffectDisabled()
      .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
        // Arabic: the next day is to the left.
        let days = [.leftArrow: 1, .rightArrow: -1, .upArrow: -7, .downArrow: 7][press.key] ?? 0
        // Kept here: reading `choice` back right after setting it still gives the old day.
        let next = month.day(from: choice, moving: days, notBefore: .now)
        choice = next
        self.month = MonthGrid(containing: next)
        AccessibilityNotification.Announcement(ArabicDate.day(next)).post()
        return .handled
      }
      .onAppear { monthHasFocus = true }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("أيام \(month.title)")
      HStack(spacing: 8) {
        Text("الساعة").font(.plex(15))
        Spacer()
        Picker("الدقيقة", selection: minute) {
          ForEach(minutes, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
        }
        .frame(width: 76)
        Text(":").accessibilityHidden(true)
        Picker("الساعة", selection: hour) {
          ForEach(0..<24, id: \.self) {
            Text(ArabicDate.hour(MonthGrid.setting(hour: $0, minute: 0, of: choice))).tag($0)
          }
        }
        .frame(width: 92)
      }
      .labelsHidden()
      if let best {
        Button("أحسن وقت ليك: \(ArabicDate.text(best))") {
          choice = best
          self.month = MonthGrid(containing: best)
        }
        .buttonStyle(QuietButton())
      }
      Button("تمام") {
        date = choice
        isPicking = false
      }
      .buttonStyle(PrimaryButton())
      .keyboardShortcut(.defaultAction)
      .disabled(choice <= .now)
      if choice <= .now { Text("الوقت ده عدّى.").font(.plex(13)).foregroundStyle(.token(.warnInk)) }
    }
    .foregroundStyle(.token(.fg))
    .padding(20)
    .frame(width: 340)
    .background(.token(.card))
    .environment(\.layoutDirection, .rightToLeft)  // a popover takes the Mac's direction, not the page's
  }

  /// Every five minutes, and the saved minute if it is something else.
  private var minutes: [Int] {
    Set(stride(from: 0, to: 60, by: 5)).union([calendar.component(.minute, from: choice)]).sorted()
  }

  private var hour: Binding<Int> {
    Binding(
      get: { calendar.component(.hour, from: choice) },
      set: { choice = MonthGrid.setting(hour: $0, minute: minute.wrappedValue, of: choice) })
  }

  private var minute: Binding<Int> {
    Binding(
      get: { calendar.component(.minute, from: choice) },
      set: { choice = MonthGrid.setting(hour: calendar.component(.hour, from: choice), minute: $0, of: choice) })
  }

  private func arrow(_ icon: Icon, _ name: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      IconView(icon, size: 20).frame(width: 44, height: 44).contentShape(.rect)
    }
    .buttonStyle(.bare(14)).help(name).accessibilityLabel(name)
  }

  private func dayButton(_ day: Date) -> some View {
    let selected = calendar.isDate(day, inSameDayAs: choice)
    let isPast = day < calendar.startOfDay(for: .now)
    return Button {
      choice = MonthGrid.setting(day: day, of: choice)
    } label: {
      Text(verbatim: "\(calendar.component(.day, from: day))")
        .font(.plex(15, selected || calendar.isDateInToday(day) ? .semibold : .regular))
        .foregroundStyle(.token(selected ? .card : isPast ? .muted : .fg))
        .opacity(isPast ? 0.5 : 1)
        .frame(maxWidth: .infinity).frame(height: 40)
        .background { if selected { Circle().fill(.token(.fg)).padding(monthHasFocus ? 4 : 0) } }
        .overlay { if selected && monthHasFocus { Circle().strokeBorder(.token(.fg), lineWidth: 2) } }
        .contentShape(.rect)
    }
    .buttonStyle(.plain)  // not .bare: the month around it has the keyboard, so every day would show the mark
    .focusable(false)  // the whole month is one stop, and arrows move inside it
    .accessibilityLabel(ArabicDate.day(day))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

/// A page with its next step fixed at the bottom, and the way back beside it.
struct StepPage<Content: View, Bar: View>: View {
  let model: AppModel
  @ViewBuilder let content: Content
  @ViewBuilder let bar: Bar

  var body: some View {
    VStack(spacing: 12) {
      PageScroll { content }
      HStack(spacing: 10) {
        Button { Task { await model.goBack() } } label: {
          HStack(spacing: 6) {
            IconView(.previous, size: 18)
            Text("رجوع")
          }
        }
        .buttonStyle(QuietButton()).keyboardShortcut("[", modifiers: .command)
        bar
      }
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
