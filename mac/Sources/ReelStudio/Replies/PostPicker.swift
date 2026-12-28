import ReelStudioCore
import SwiftUI

/// One of the account's own posts, in the look of the fields around it.
struct PostPicker: View {
  let posts: [AccountPost]
  @Binding var choice: AccountPost.ID?
  @State private var isChoosing = false

  var body: some View {
    let title = posts.first { $0.id == choice }?.title
    VStack(alignment: .leading, spacing: 4) {
      Text("الريل").font(.plex(13)).foregroundStyle(.token(.muted)).accessibilityHidden(true)
      Button {
        isChoosing = true
      } label: {
        HStack(spacing: 8) {
          Text(title?.fromTheRight ?? "اختار الريل").lineLimit(1).foregroundStyle(.token(title == nil ? .muted : .fg))
          Spacer(minLength: 0)
          IconView(.next, size: 20).rotationEffect(.degrees(90)).foregroundStyle(.token(.muted))
        }
        .font(.plex(15))
        .padding(.horizontal, 14).frame(minHeight: 46)
        .background(.token(.fill), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) }
        .contentShape(.rect)
      }
      .buttonStyle(.bare(14))
      .accessibilityLabel("الريل: \(title ?? "لسه ما اخترتش")")
      .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
        PostList(posts: posts, choice: choice) {
          choice = $0
          isChoosing = false
        }
      }
    }
  }
}

struct PostList: View {
  let posts: [AccountPost]
  let choice: AccountPost.ID?
  let choose: (AccountPost.ID) -> Void
  @State private var words = ""

  var body: some View {
    let found = posts.matching(words)
    VStack(spacing: 10) {
      if posts.count > 6 { LabeledField(title: "دوّر على ريل", text: $words, prompt: "دوّر بكلمة من الكابشن", hidesTitle: true) }
      if found.isEmpty {
        Text("مفيش ريل بالكلمة دي.").font(.plex(15)).foregroundStyle(.token(.muted)).frame(minHeight: 44)
      } else {
        ScrollViewReader { list in
          ScrollView {
            LazyVStack(spacing: 2) { ForEach(found) { row($0) } }.padding(3)  // room for the keyboard mark
          }
          .frame(height: min(CGFloat(found.count) * 46 + 4, 368))
          .onAppear { if let choice { list.scrollTo(choice, anchor: .center) } }
        }
      }
    }
    .foregroundStyle(.token(.fg))
    .padding(12).frame(width: 480).background(.token(.card))
    .environment(\.layoutDirection, .rightToLeft)  // a popover takes the Mac's direction, not the page's
  }

  private func row(_ post: AccountPost) -> some View {
    let isChosen = post.id == choice
    return Button {
      choose(post.id)
    } label: {
      HStack(spacing: 8) {
        Text(post.title.fromTheRight).font(.plex(15, isChosen ? .semibold : .regular)).lineLimit(1)
        Spacer(minLength: 0)
        if isChosen { IconView(.check, size: 20) }
      }
      .padding(.horizontal, 12).frame(minHeight: 44)
      .background(.token(isChosen ? .fill : .card), in: .rect(cornerRadius: 12))
      .contentShape(.rect)
    }
    .buttonStyle(.bare(12)).help(post.title).accessibilityAddTraits(isChosen ? .isSelected : [])
  }
}

extension [AccountPost] {
  func matching(_ words: String) -> [AccountPost] {
    let words = words.trimmingCharacters(in: .whitespacesAndNewlines).withoutMarks
    return words.isEmpty ? self : filter { $0.caption.withoutMarks.localizedStandardContains(words) }
  }
}

extension String {
  /// An Arabic line that starts with an English word or a hashtag is otherwise laid out from the left.
  fileprivate var fromTheRight: String { "\u{200F}" + self }

  /// «ازاي» finds «إزاي».
  fileprivate var withoutMarks: String { applyingTransform(.stripCombiningMarks, reverse: false) ?? self }
}
