import Foundation
import ReelStudioCore

extension Post {
  /// "Scheduled" is said only once the service has it.
  var badge: Badge { badge(at: .now) }

  func badge(at now: Date) -> Badge {
    let isWaiting = status == .scheduled && platform.isAutomatic && delivery.deliveredAt == nil
    if isWaiting { return Badge(text: "لسه ما اتسلّمش", icon: .upload, ground: .warn, ink: .warnInk) }
    if status == .scheduled && platform == .tiktok {
      return Badge(text: "جاهز تنزّله", icon: .clock, ground: .info, ink: .infoInk)
    }
    if isBeingMadeReady(at: now) { return Badge(text: "بيتجهّز", icon: .upload, ground: .info, ink: .infoInk) }
    if isRemoved { return Badge(text: "اتمسح", icon: .trash, ground: .fill, ink: .muted) }
    return status.badge
  }

  /// From here. Instagram asks for one more permission for it, and TikTok does not let the app.
  var canBeRemoved: Bool { status == .published && !isRemoved && [.youtube, .facebook].contains(platform) && delivery.externalID != nil }

  /// Where the user deletes it.
  var place: URL? { delivery.url ?? (platform == .tiktok ? URL(string: "https://www.tiktok.com/tiktokstudio/content") : nil) }

  /// Its time came and the service has it. The platform still takes some minutes with the video, and nothing is stuck.
  /// After those minutes home asks about it, and this does not say otherwise.
  func isBeingMadeReady(at now: Date) -> Bool {
    status == .scheduled && platform.isPublishedByService && delivery.deliveredAt != nil && (scheduledAt ?? .distantFuture) < now && !isOverdue(at: now)
  }

  /// Why it did not go out, and what to do.
  var failureText: String? {
    guard status == .failed else { return nil }
    let name = platform.title
    return switch delivery.failure {
    case "expired": "\(name): الربط انتهى. اربط الحساب تاني من صفحة الحسابات، وبعدها حاول تاني."
    case "not connected": "\(name): الحساب مش مربوط. اربطه من صفحة الحسابات، وبعدها حاول تاني."
    case "video": "\(name): رفض الملف بعد 3 محاولات. جرّب تاني، ولو اتكرر ضيفه من جديد بملف تاني."
    case "rejected": "\(name): رفض الفيديو. جرّب فيديو تاني."
    case "private": "\(name): كان سايبه خاص، فمسحناه من قناتك. تقدر تحاول تاني."
    case "gone": "\(name): الفيديو مابقاش على قناتك. تقدر تنشره تاني."
    case "other account": "\(name): ربطت حساب تاني بعد الموافقة، فوقفناه. لو عايزه على الحساب الجديد، حاول تاني."
    case "not published": "\(name): الرد ضاع، واتأكدنا إنه مانزلش. تقدر تحاول تاني."
    case let code?: "\(name): رفض النشر (رقم \(code)). راجع صلاحيات التطبيق عند Meta وحاول تاني."
    case nil: "\(name): مانزلش. حاول تاني."
    }
  }
}

extension Collection<Post> {
  /// One for the whole reel: the post that needs attention first, then one still waiting to be handed over.
  var badge: Badge {
    let leading = PostStatus.leading(map(\.status))
    let all = filter { $0.status == leading }
    let same = all.contains { !$0.isRemoved } ? all.filter { !$0.isRemoved } : all
    let waiting = same.first { $0.platform.isAutomatic && $0.delivery.deliveredAt == nil }
    return (waiting ?? same.first { $0.platform.isAutomatic } ?? same.first)?.badge ?? leading.badge
  }
}

extension Platform {
  /// What a reel can go to. YouTube only once a channel is connected, or when the reel already has it.
  static func offered(youTube: Bool) -> [Platform] { allCases.filter { $0 != .youtube || youTube } }
}

extension Post {
  /// The platform needs a few minutes before a look at it means anything.
  /// YouTube has already said all it can.
  func canBeSettled(at now: Date) -> Bool { platform == .youtube || now.timeIntervalSince(scheduledAt ?? now) > 15 * 60 }

  /// What to look for, when only the user can.
  var question: String {
    if platform == .youtube {
      return delivery.failure == "private"
        ? "الفيديو اترفع، ويوتيوب سايبه خاص. دوس «شوفه» وخليه عام من YouTube Studio، وبعدها دوس «نزل». لو دوست «مانزلش» هنمسحه من قناتك."
        : "مش عارفين الفيديو وصل يوتيوب ولا لأ. شوفه في YouTube Studio، في المحتوى. لو موجود دوس «نزل»، ولو مش موجود دوس «مانزلش»."
    }
    return "مش قادرين نتأكد لوحدنا. افتح \(platform.title) وشوف الريل نزل ولا لأ، عشان ما ينزلش مرتين."
  }
}

extension Publisher.Step {
  var text: String {
    switch self {
    case .waiting: "مستني دوره في الرفع، عشان النت مايتقلش. سيب التطبيق مفتوح."
    case .toYouTube(let done): "بيترفع على يوتيوب، \(Int(done * 100))%. سيب التطبيق مفتوح."
    case .uploading(let done): "بيترفع على خدمتك، \(Int(done * 100))%. سيب التطبيق مفتوح."
    }
  }
}

extension Publisher.Problem {
  var text: String {
    switch self {
    case .noService: "متوافق عليه، ومش هينزل لحد ما تشغّل الخدمة وتربط حساباتك."
    case .notConnected(let platform): "\(platform.title) مش مربوط، فالريل مش هينزل عليه لحد ما تربطه."
    case .offline: "مستني النت عشان يتسلّم. سيب التطبيق مفتوح لحد ما يخلص."
    case .service: "الخدمة مش راضية تستلم الريل. بنحاول تاني كل دقيقة، ولو طوّلت شغّلها تاني من صفحة الحسابات."
    case .oldService: "خدمتك أقدم من اللي في الريل ده. شغّلها تاني من صفحة الحسابات عشان تتحدّث، وهنكمّل لوحدنا."
    case .youTubeUsedUp: "يوتيوب بيسمح بعدد رفع محدود في اليوم، وخلص. هنكمّل لوحدنا بكرة، بس اللي ميعاده قبلها هيفوته."
    case .youTubeExpired: "ربط يوتيوب انتهى، فالريل مش هينزل عليه لحد ما تربط قناتك تاني."
    case .youTubeRefused: "يوتيوب رفض الريل. راجع العنوان والكابشن، ولو مظبوطين اربط القناة تاني."
    case .youTubeUnseen: "الفيديو على قناتك وبينزل في ميعاده لوحده، بس مش قادرين نتأكد لحد ما تربط قناته تاني."
    case .otherAccount(let platform): "\(platform.title): الريل متوافق عليه لحساب تاني غير المربوط دلوقتي، فمش هينزل. اربط الحساب الأول، أو عدّل الريل ووافق عليه للحساب الجديد."
    case .full: "المساحة المجانية لخدمتك مليانة بالريلز المستنية. هنكمّل لوحدنا أول ما ريل ينزل ويفضّي مكان."
    case .noSpace: "مفيش مساحة كفاية على الجهاز لتجهيز الفيديو. فضّي مساحة وهنكمّل لوحدنا."
    case .video: "مش قادرين نجهّز الملفات للنشر. امسحه وضيفه تاني بفيديو أو صور تانية."
    case .tooEarly: "الميعاد بعد أكتر من شهر. هنسلّمه قبلها بـ 30 يوم، فلازم تفتح التطبيق وقتها."
    }
  }

  /// The way out is on the settings page.
  var isAboutAccounts: Bool {
    switch self {
    case .noService, .notConnected, .otherAccount, .service, .oldService, .youTubeExpired, .youTubeUnseen: true
    default: false
    }
  }
}

extension [ReelEntry] {
  /// Whether to ask the user to look at this post as a stranger would: the first one on Facebook. What an unpublished
  /// app of Meta's posts is hidden from everyone else, and Facebook does not let us check.
  func asksWhoSees(_ post: Post) -> Bool {
    let isOut = { (post: Post) in post.platform == .facebook && post.status == .published && !post.isRemoved }
    return isOut(post) && !flatMap(\.posts).contains { $0.id != post.id && isOut($0) }
  }
}
