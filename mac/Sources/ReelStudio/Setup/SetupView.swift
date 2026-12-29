import AppKit
import ReelStudioCore
import SwiftUI

extension SetupStep {
  var title: String {
    switch self {
    case .account: "جهّز حساب إنستجرام"
    case .service: "شغّل خدمتك المجانية"
    case .instagram: "اربط إنستجرام"
    case .test: "جرّب بكومنت حقيقي"
    }
  }

  var why: String {
    switch self {
    case .account: "إنستجرام بيسمح بالنشر والردود للحسابات الاحترافية بس. التحويل مجاني، وبيترجع في أي وقت."
    case .service: "دي اللي بترد وبتنشر والجهاز مقفول. على حسابك انت في Cloudflare، ومن غير فلوس."
    case .instagram: "بتعمل تطبيق صغير باسمك عند Meta، وتدّي مفتاحه لخدمتك. دي أطول خطوة، خد وقتك."
    case .test: "مفيش حاجة تأكد إن كل ده شغال غير كومنت من حساب تاني يوصله الملف."
    }
  }
}

/// The way from nothing to a file that reaches someone. One step at a time, and the app checks each itself.
struct SetupView: View {
  let model: AppModel
  let library: Library

  var body: some View {
    let current = model.setup.current
    PageHeader(
      Screen.setup.title,
      current == nil ? "كله جاهز." : "خطوة \(model.setup.number) من \(SetupStep.allCases.count). لو قفلت، هتكمّل من هنا.")
    ForEach(SetupStep.allCases, id: \.self) { step in
      if step == current {
        Card(step.title, .edit) {
          Note(step.why)
          video(step)
          content(step)
        }
      } else {
        summary(step)
      }
    }
    if current == nil {
      HStack(spacing: 12) {
        Button("ضيف أول ريل") { Task { await model.show(.newReel) } }.buttonStyle(PrimaryButton())
        Button("اربط فيسبوك ويوتيوب") { Task { await model.show(.accounts) } }.buttonStyle(QuietButton())
      }
    }
    HelpCard(model: model)
      .task {
        // The test is watched closely while someone waits for it.
        while !Task.isCancelled {
          await model.replies.refresh(in: library.store)
          await model.noteSetup()
          try? await Task.sleep(for: .seconds(model.setup.current == .test ? 10 : 60))
        }
      }
  }

  private func summary(_ step: SetupStep) -> some View {
    let isDone = model.setup.done.contains(step)
    return HStack(spacing: 12) {
      IconView(isDone ? .check : .lock).foregroundStyle(.token(isDone ? .goodInk : .muted))
      Text(step.title).font(.plex(15)).foregroundStyle(.token(isDone ? .fg : .muted))
      Spacer()
      if isDone {
        Badge(text: "خلصت", icon: .check, ground: .good, ink: .goodInk)
      } else {
        Text("بعد اللي قبلها").font(.plex(13)).foregroundStyle(.token(.muted))
      }
    }
    .padding(.horizontal, 20).frame(minHeight: 56).card()
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private func video(_ step: SetupStep) -> some View {
    if let url = model.feed?.videos[step] {
      Button {
        NSWorkspace.shared.open(url)
      } label: {
        HStack(spacing: 8) {
          IconView(.play, size: 20)
          Text("شوف الخطوة في فيديو")
        }
      }
      .buttonStyle(QuietButton())
    }
  }

  @ViewBuilder private func content(_ step: SetupStep) -> some View {
    switch step {
    case .account:
      Steps([
        "افتح إنستجرام على الموبايل، ومن الإعدادات ادخل على نوع الحساب والأدوات.", "حوّله لحساب احترافي: Creator أو Business.",
        "اتأكد إن الحساب عام، مش خاص.",
      ])
      Button("حسابي احترافي وعام") { Task { await model.confirmAccount() } }.buttonStyle(PrimaryButton())
    case .service:
      Steps(["اعمل حساب مجاني على Cloudflare، أو ادخل على حسابك.", "دوس «اعمل المفتاح»، وانسخ المفتاح اللي هيظهر.", "الصقه هنا وشغّل الخدمة."])
      Button("اعمل حساب Cloudflare") { NSWorkspace.shared.open(SetupLinks.cloudflareAccount) }.buttonStyle(QuietButton())
      ServiceForm(model: model, store: library.store)
    case .instagram:
      Steps(Self.instagramSteps)
      if model.replies.state != .notConnected { RepliesStatus(model: model) }
      InstagramForm(model: model, store: library.store)
    case .test: test
    }
  }

  /// Meta's own names, as its pages showed them on 2026-12-28.
  static let instagramSteps = [
    "افتح صفحة Meta بحساب فيسبوك بتاعك، ودوس Create App، واختار Manage messaging & content on Instagram.",
    "افتح API setup with Unified login. هيطلب Business portfolio: اعمل واحد جديد باسمك، مجاني، واربط بيه التطبيق.",
    "من Permissions and features دوس Add قدام الخمسة دول: instagram_basic وinstagram_content_publish وinstagram_manage_comments وinstagram_manage_messages وinstagram_manage_insights.",
    "من App roles دوس Add People، واختار Instagram Tester، واكتب اسم حسابك. بعدها اقبل الدعوة من إنستجرام في المتصفح: الإعدادات، وبعدها التطبيقات ومواقع الويب، وبعدها دعوات المختبرين.",
    "من Facebook Login for Business افتح Configurations ودوس Create configuration. اختار General، وSystem-user access token، وNever، وInstagram accounts، ونفس الصلاحيات الخمسة.",
    "ارجع لـ Unified login وافتح Configure webhooks. الصق العنوان وكلمة التأكيد اللي تحت ودوس Verify and save، وافتح الاشتراك في comments وmessages وmessaging_postbacks.",
    "من App settings افتح Basic. الصق عنوان سياسة الخصوصية واحفظ، وانسخ هنا رقم التطبيق (App ID) والمفتاح السري (App secret).",
    "افتح Publish ودوس زرار Publish، لحد ما يتكتب جنبها Published. من غير النشر محدش غيرك هيشوف ريلزك على فيسبوك.",
    "ارجع لـ Unified login، ودوس Generate token قدام حسابك. انسخ المفتاح على طول لأنه بيظهر مرة واحدة، وانسخ الرقم اللي تحت اسم حسابك.",
  ]

  @ViewBuilder private var test: some View {
    let hasWord = model.replies.rules.contains { $0.isOn && !$0.mediaIDs.isEmpty }
    let last = model.replies.log.first?.result
    if !hasWord {
      Steps(["اختار ريل موجود على حسابك، واكتبله كلمة ورابط. لو الحساب جديد، نزّل عليه أي ريل من الموبايل الأول."])
      Button("ضيف كلمة لريل") { Task { await model.show(.replies) } }.buttonStyle(PrimaryButton())
    } else {
      Steps([
        "من حساب تاني، اكتب الكلمة في كومنت على الريل.", "هتوصله رسالة فيها زرار. دوس عليه.",
        "لو الملف للمتابعين بس، تابع الحساب ودوس تاني.",
      ])
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text(Self.waiting(last)).font(.plex(15))
      }
      .accessibilityElement(children: .combine)
      RepliesStatus(model: model)
    }
  }

  static func waiting(_ last: ReplyResult?) -> String {
    switch last {
    case nil, .answered: "مستنيين الكومنت. ممكن ياخد لحد 10 دقايق."
    case .sent: "الكومنت وصل والرسالة اتبعتت. فاضل يدوس الزرار."
    case .askedToFollow: "داس الزرار، وطلبنا منه يتابع. يتابع ويدوس تاني."
    case .failed: "الكومنت وصل، والرسالة ما اتأكدش إرسالها. جرّب كومنت جديد من حساب تاني."
    case .fileSent: "الملف وصل."
    }
  }
}

struct Steps: View {
  let steps: [String]
  init(_ steps: [String]) { self.steps = steps }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          if steps.count > 1 { Text("\(index + 1)").font(.plex(13, .semibold)).foregroundStyle(.token(.muted)) }
          Text(step).font(.plex(15)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.vertical, 4)
  }
}

/// On the first page until the setup is over.
struct SetupCard: View {
  let model: AppModel

  var body: some View {
    if let step = model.setup.current, model.hasReadSetup {
      HStack(spacing: 12) {
        IconView(.link)
        VStack(alignment: .leading, spacing: 0) {
          Text(model.setup.done.isEmpty ? "اربط إنستجرام عشان تبدأ" : "كمّل ربط إنستجرام: \(step.title)").font(.plex(15, .semibold))
          Text("خطوة \(model.setup.number) من \(SetupStep.allCases.count). \(step == .test ? "فاضل نتأكد إن الملف بيوصل فعلًا." : "التطبيق ماشي معاك واحدة واحدة، وبتتعمل مرة واحدة.")")
            .font(.plex(13)).foregroundStyle(.token(.muted))
        }
        .accessibilityElement(children: .combine)
        Spacer(minLength: 0)
        Button(model.setup.done.isEmpty ? "ابدأ" : "كمّل") { Task { await model.show(.setup) } }.buttonStyle(PrimaryButton())
      }
      .foregroundStyle(.token(.fg))
      .padding(.horizontal, 20).padding(.vertical, 14).card()
    }
  }
}

/// Help is a text the user reads first and sends wherever they like. The app sends nothing itself.
struct HelpCard: View {
  let model: AppModel
  @State private var report: String?
  @State private var isCopied = false

  var body: some View {
    Card("وقفت في حاجة؟", .help) {
      Note("اعمل تقرير بحالة التطبيق وابعته للي بيساعدك. مفيهوش مفاتيح، ولا أسماء، ولا كلامك.")
      if let report {
        Text(verbatim: report).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
          .environment(\.layoutDirection, .leftToRight)
          .padding(14).frame(maxWidth: .infinity, alignment: .leading)
          .background(.token(.fill), in: .rect(cornerRadius: 14))
        HStack(spacing: 12) {
          Button(isCopied ? "اتنسخ" : "انسخ التقرير") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            isCopied = true
          }
          Button("اقفله") { self.report = nil }
        }
        .buttonStyle(QuietButton())
      } else {
        Button("اعمل تقرير") { (report, isCopied) = (model.report(), false) }.buttonStyle(QuietButton())
      }
    }
  }
}
