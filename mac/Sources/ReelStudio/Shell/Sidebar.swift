import ReelStudioCore
import SwiftUI

extension Screen {
  var title: String {
    switch self {
    case .home: "حالة النشر"
    case .analytics: "التحليلات"
    case .inbox: "الكومنتات والرسائل"
    case .connections: "الربط والإعدادات"
    case .log: "سجل النشر"
    }
  }

  var icon: String {
    switch self {
    case .home: "square.grid.2x2"
    case .analytics: "chart.bar"
    case .inbox: "bubble"
    case .connections: "link"
    case .log: "list.bullet.rectangle"
    }
  }
}

struct Sidebar: View {
  @Bindable var model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      brand.padding(.bottom, 10)
      ForEach([Screen.home, .analytics, .inbox], id: \.self, content: row)
      if model.knowsReels { reels } else { Spacer() }
      Divider().overlay(Color(.border)).padding(.vertical, 4)
      ForEach([Screen.connections, .log], id: \.self, content: row)
    }
    .padding(12)
    .padding(.top, 30)  // room for the window's own buttons
    .frame(width: 260)
    .background(Color(.surface))
  }

  @ViewBuilder private var reels: some View {
    HStack {
      Text("الريلز").font(.plex(12, .medium)).foregroundStyle(Color(.muted))
      Spacer()
      Text(model.reels.count, format: .number.locale(.western)).font(.plex(12, .medium)).foregroundStyle(Color(.fg2))
    }
    .padding(EdgeInsets(top: 18, leading: 12, bottom: 4, trailing: 12))
    .accessibilityElement(children: .combine)
    if model.reels.isEmpty {
      Text("ريلزك هتظهر هنا.").font(.plex(12.5)).foregroundStyle(Color(.muted)).padding(.horizontal, 12)
      Spacer()
    } else {
      ScrollView {
        LazyVStack(spacing: 2) { ForEach(model.reels) { ReelRow(reel: $0) } }
      }
      .scrollIndicators(.never)
    }
  }

  private var brand: some View {
    HStack(spacing: 12) {
      Image(systemName: "play.rectangle.on.rectangle.fill")
        .font(.system(size: 16))
        .foregroundStyle(Color(.accent))
        .frame(width: 36, height: 36)
        .card(.strong, radius: 11)
        .accessibilityHidden(true)
      Text(AppInfo.name).font(.plex(14, .semibold)).foregroundStyle(Color(.fg))
    }
    .padding(.horizontal, 8)
  }

  private func row(_ screen: Screen) -> some View {
    let selected = model.screen == screen
    return Button {
      model.screen = screen
    } label: {
      HStack(spacing: 8) {
        Image(systemName: screen.icon).frame(width: 20).accessibilityHidden(true)
        Text(screen.title)
        Spacer()
        if !screen.isReady { Text("قريبًا").font(.plex(11)) }
      }
      .font(.plex(13.5, .medium))
      .foregroundStyle(Color(selected ? .fg : screen.isReady ? .fg2 : .muted))
      .padding(.horizontal, 12)
      .frame(height: 36)
      .contentShape(.rect)
      .background { if selected { Color.clear.card(.strong, radius: 10) } }
    }
    .buttonStyle(.plain)
    .disabled(!screen.isReady)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct ReelRow: View {
  let reel: Reel

  var body: some View {
    HStack(spacing: 12) {
      CoverTile()
      VStack(alignment: .leading, spacing: 0) {
        Text(reel.title).font(.plex(13, .medium)).foregroundStyle(Color(.fg)).lineLimit(1).help(reel.title)
        Text(reel.replyKeyword.map { "كلمة: \($0)" } ?? "من غير كلمة")
          .font(.plex(12)).foregroundStyle(Color(.muted)).lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .accessibilityElement(children: .combine)
  }
}

extension Locale {
  /// Arabic text with Western digits.
  static let western = Locale(identifier: "ar_EG@numbers=latn")
}
