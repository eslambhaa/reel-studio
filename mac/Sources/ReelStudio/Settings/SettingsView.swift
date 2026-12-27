import AppKit
import ReelStudioCore
import SwiftUI

extension AppTheme {
  var title: String {
    switch self {
    case .paper: "ورقي"
    case .grey: "رمادي"
    case .mint: "نعناعي"
    case .rose: "وردي"
    }
  }
}

/// Work by others that ships inside the app.
enum Licence: CaseIterable {
  case icons, font

  var title: String { self == .icons ? "الأيقونات" : "الخط" }
  var detail: String { self == .icons ? "رخصة MIT، من Huge Icons" : "رخصة OFL، خط IBM Plex Sans Arabic" }

  func file(in resources: URL) -> URL {
    resources.appending(path: self == .icons ? "Icons/LICENSE.txt" : "Fonts/OFL.txt")
  }
}

/// Only settings that already do something.
struct SettingsView: View {
  let model: AppModel
  @Binding var theme: AppTheme
  @Binding var appearance: Appearance
  @AppStorage("newReel.followersOnly") private var followersOnly = true
  @Namespace private var selection

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      PageHeader(Screen.settings.title)
      Card("المظهر", .look) {
        HStack(spacing: 12) { ForEach(AppTheme.allCases, id: \.self, content: themeButton) }
          .overlay {
            RoundedRectangle(cornerRadius: 20).strokeBorder(.token(.fg), lineWidth: 2)
              .matchedGeometryEffect(id: theme, in: selection, isSource: false)
              .allowsHitTesting(false)
          }
          .selectionMotion(theme)
          .padding(.vertical, 8)
        HStack(spacing: 0) { ForEach(Appearance.allCases, id: \.self, content: appearanceButton) }
          .background {
            Capsule().fill(.token(.card)).matchedGeometryEffect(id: appearance, in: selection, isSource: false)
          }
          .selectionMotion(appearance)
          .padding(4)
          .background(.token(.fill), in: .capsule)
      }
      if let library = model.library {
        HealthCard(model: model)
        AccountsCard(model: model, store: library.store)
      }
      CaptionKeyCard()
      HelpCard(model: model)
      Card("الريل الجديد", .play) {
        Text("المختار من الأول في كل ريل جديد.").font(.plex(13)).foregroundStyle(.token(.muted))
        ForEach(Platform.offered(youTube: model.publisher.channel != nil), id: \.self) { PlatformDefault(platform: $0) }
        SwitchRow(title: "الملف للمتابعين بس", detail: "اللي مش متابع هيتطلب منه يتابع الأول", isOn: $followersOnly)
      }
      Card("بياناتك", .folder) {
        row("مكان الملفات", "كل حاجة محفوظة على جهازك.") {
          Button("افتح الفولدر") { if let folder = try? AppModel.dataDirectory() { NSWorkspace.shared.open(folder) } }
        }
      }
      Card("عن التطبيق", .info) {
        row(AppInfo.name, version) {
          if let update = model.update { Button("حمّل نسخة \(update.version)") { NSWorkspace.shared.open(update.download) } }
        }
        if model.licensing.state != .notNeeded {
          Rectangle().fill(.token(.border)).frame(height: 1)
          row("الترخيص", model.licensing.state.text) { EmptyView() }
        }
        ForEach(Licence.allCases, id: \.self) { licence in
          Rectangle().fill(.token(.border)).frame(height: 1)
          row(licence.title, licence.detail) {
            Button("اقرا الرخصة") {
              if let resources = Bundle.main.resourceURL { NSWorkspace.shared.open(licence.file(in: resources)) }
            }
            .accessibilityLabel("اقرا رخصة \(licence.title)")
          }
        }
      }
    }
  }

  private var version: String {
    let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    return number.map { "نسخة \($0)" } ?? "نسخة تجريبية"
  }

  private func row(_ title: String, _ detail: String, @ViewBuilder action: () -> some View) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.plex(15))
        Text(detail).font(.plex(13)).foregroundStyle(.token(.muted))
      }
      .accessibilityElement(children: .combine)
      Spacer()
      action().buttonStyle(QuietButton())
    }
    .frame(minHeight: 56)
  }

  private func themeButton(_ choice: AppTheme) -> some View {
    let selected = choice == theme
    return Button {
      theme = choice
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Color.clear.frame(width: 16).card(.rail, radius: 8)
          Color.clear.card(radius: 8)
        }
        .padding(8)
        .frame(height: 74)
        .background(.token(.ground), in: .rect(cornerRadius: 14))
        .environment(\.appTheme, choice)
        ChoiceLabel(selected: selected) { Text(choice.title).font(.plex(15, $0)) }.padding(.horizontal, 6)
      }
      .padding(8)
      .overlay {
        RoundedRectangle(cornerRadius: 20).strokeBorder(.token(.border))
      }
      .contentShape(.rect(cornerRadius: 20))
      .matchedGeometryEffect(id: choice, in: selection)
    }
    .buttonStyle(.bare(20))
    .accessibilityLabel("ثيم \(choice.title)")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func appearanceButton(_ choice: Appearance) -> some View {
    let selected = choice == appearance
    return Button {
      appearance = choice
    } label: {
      ChoiceLabel(selected: selected) { Text(choice.title).font(.plex(15, $0)) }
        .padding(.horizontal, 18).frame(minHeight: 44)
        .matchedGeometryEffect(id: choice, in: selection)
        .contentShape(.capsule)
    }
    .buttonStyle(.bare(999))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct PlatformDefault: View {
  private let platform: Platform
  @AppStorage private var isOn: Bool

  init(platform: Platform) {
    self.platform = platform
    _isOn = AppStorage(wrappedValue: platform.isOnAtFirst, "newReel.\(platform.rawValue)")
  }

  var body: some View { SwitchRow(title: "ينزل على \(platform.title)", detail: platform.limit, isOn: $isOn) }
}
