# M1: أساس تطبيق الماك

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** تطبيق Reel Studio يفتح على الماك بشكل Figma، ويحفظ الريلز على الجهاز والمفاتيح في Keychain، من غير أي اتصال بالإنترنت.

**Architecture:** Swift Package واحد في `mac/`. المنطق كله في `ReelStudioCore` من غير واجهة عشان يتختبر بسرعة، والواجهة في `ReelStudio`. القواعد اللي الويندوز هيحتاجها بعدين (شكل قاعدة البيانات وحالات المنشور) محفوظة كملفات في `shared/`.

**Tech Stack:** Swift 6، SwiftUI، SQLite3 وSecurity من النظام، Swift Testing. **صفر مكتبات خارجية.**

**Spec:** [DESIGN.md](../DESIGN.md) أقسام 4 و6 و7، و[PRODUCT.md](../PRODUCT.md). الشاشات: [Figma](https://www.figma.com/design/QiILXXwgbnHDDXgwCEq82n) صفحة 2.

## Global Constraints

- أقل نظام: macOS 14. ‏`swift-tools-version: 6.0`. Bundle ID: ‏`com.eslambahaa.reelstudio`.
- اسم التطبيق بالظبط: `Reel Studio`. الواجهة عربي RTL، والأرقام غربية (`1,234`).
- مفيش «token» أو «API» أو «webhook» في أي نص ظاهر للمستخدم.
- المفاتيح في Keychain بس. لو Keychain فشل، يظهر خطأ ومايتحفظش نص عادي أبدًا.
- مفيش طلبات شبكة، ولا نشر، ولا أزرار شكلها شغال وهي لسه لأ.
- بيانات التطبيق في `~/Library/Application Support/Reel Studio/`. الاختبارات بتستخدم فولدر مؤقت وخدمة Keychain مؤقتة، ومابتلمسش بيانات المستخدم.
- الشغل على branch اسمه `m1-mac-foundation`.

## Review Focus

- ملف قاعدة البيانات تالف: يتساب زي ما هو ويظهر خطأ، ومايتعملش بداله ملف فاضي (Task 3).
- قاعدة بيانات من إصدار أحدث: التطبيق يرفض يفتحها بدل ما يكسرها (Task 3).
- المستخدم عدّل ريل بعد الموافقة: الموافقة تتلغي (Task 5).
- عنوان عربي طويل، أو فيه إنجليزي وإيموجي: يتحفظ ويرجع زي ما هو، والواجهة تقصّه من غير ما تتكسر (Task 3 و6).
- الجهاز مقفول وقت الميعاد: المنشور يبقى «مانزلش»، ومايتنشرش متأخر لوحده (Task 5).

## الملفات

| الملف | وظيفته |
|---|---|
| `mac/Package.swift` | تعريف المشروع |
| `mac/Sources/ReelStudioCore/Database.swift` | فتح SQLite والترقيات |
| `mac/Sources/ReelStudioCore/ReelStore.swift` | حفظ وقراية الريلز والمنشورات |
| `mac/Sources/ReelStudioCore/Post.swift` | حالات المنشور والانتقال بينها |
| `mac/Sources/ReelStudioCore/SecretStore.swift` | Keychain |
| `mac/Sources/ReelStudioCore/Palette.swift` | ألوان Figma، فاتح وداكن |
| `mac/Sources/ReelStudio/` | التطبيق: `ReelStudioApp`, `AppModel`, `Shell/`, `Home/`, `Theme.swift` |
| `mac/Tests/ReelStudioCoreTests/`, `mac/Tests/ReelStudioTests/` | الاختبارات |
| `mac/scripts/build-app.sh` | يطلّع `mac/build/Reel Studio.app` |
| `shared/schema/001.sql`, `shared/cases/post-status.json` | المشترك مع الويندوز |
| `.github/workflows/mac.yml` | البناء والاختبارات على GitHub |

---

### Task 1: تطبيق يفتح، ويتبني على GitHub

**Files:** Create: `mac/Package.swift`, `mac/Sources/ReelStudioCore/AppInfo.swift`, `mac/Sources/ReelStudio/ReelStudioApp.swift`, `mac/Tests/ReelStudioCoreTests/AppInfoTests.swift`, `mac/scripts/build-app.sh`, `.github/workflows/mac.yml`

**Interfaces:**
- Produces: `enum AppInfo { static let name: String; static let bundleID: String; static func dataDirectory() throws -> URL }`. الـ targets: `ReelStudioCore` (library)، `ReelStudio` (executable)، واختبار لكل واحد.

- [ ] **Step 1: اختبار يفشل**

```swift
@Test func identity() throws {
  #expect(AppInfo.name == "Reel Studio")
  #expect(AppInfo.bundleID == "com.eslambahaa.reelstudio")
  #expect(try AppInfo.dataDirectory().path.hasSuffix("/Application Support/Reel Studio"))
}
```

- [ ] **Step 2:** `cd mac && swift test` · Expected: FAIL، `AppInfo` مش موجود.
- [ ] **Step 3:** اكتب `AppInfo`، وتطبيق بنافذة واحدة `1280×860`، أقل مقاس `1000×680`، و`layoutDirection` يمين لشمال.
- [ ] **Step 4:** `swift test` · Expected: PASS.
- [ ] **Step 5:** `build-app.sh`: ‏`swift build -c release`، ثم `.app` فيه `Info.plist` (الاسم والـ ID، `CFBundleDevelopmentRegion` = `ar`، `LSMinimumSystemVersion` = `14.0`، الإصدار من ملف `mac/VERSION` وقيمته `0.1.0`)، والـ resources، ثم توقيع محلي `codesign -s - --options runtime`، ثم `codesign --verify --strict`.
- [ ] **Step 6:** شغّله وافتح التطبيق. Expected: نافذة اسمها Reel Studio. صورها وراجعها.
- [ ] **Step 7:** `mac.yml` على `macos-latest`، لما `mac/**` أو `shared/**` يتغيروا، بـ `permissions: contents: read` و`timeout-minutes: 15` و`concurrency` بيلغي القديم: يطبع إصدار Swift، ثم `swift test`، ثم `build-app.sh`.
- [ ] **Step 8:** Commit وPush للـ branch. Expected: الفحص أخضر. لو Xcode على GitHub مايدعمش الكود، غيّر رقم الـ runner مش الكود.

---

### Task 2: الألوان والخط

**Files:** Create: `mac/Sources/ReelStudioCore/Palette.swift`, `mac/Sources/ReelStudio/Theme.swift`, `mac/Sources/ReelStudio/Resources/Fonts/`, `mac/Tests/ReelStudioCoreTests/PaletteTests.swift`

**Interfaces:**
- Produces: `struct RGBA: Equatable, Sendable { let r, g, b, a: Double }`، و`enum ColorToken: String, CaseIterable, Sendable` بـ `func value(dark: Bool) -> RGBA`، و`func contrast(_ a: RGBA, on b: RGBA) -> Double`. في الواجهة: `extension Color { init(_ token: ColorToken) }` بيتبع مظهر النظام، و`extension Font { static func plex(_ size: CGFloat, _ weight: Font.Weight) -> Font }`.

القيم من متغيرات Figma. اللي فيه شفافية مكتوبة جنبه:

| Token | فاتح | داكن |
|---|---|---|
| surface / warm | `FAF6EE` / `F2ECE1` | `151311` / `1D1A16` |
| sheet / strong | `FDFBF7` / `FFFFFF` | `171512` / `1F1C18` |
| fg / fg2 / muted | `1F1B16` / `544C42` / `786F63` | `F3EEE5` / `BEB6AA` / `8E867B` |
| border | `1F1B16` 12% | `F3EEE5` 14% |
| accent / onAccent | `2563EB` / `FFFFFF` | `3B82F6` / `FFFFFF` |
| success / successBg / successFg | `15803D` / `16A34A` 12% / `14532D` | `4ADE80` / `22C55E` 16% / `86EFAC` |
| warn / warnBg / warnFg | `B45309` / `D97706` 13% / `78350F` | `FBBF24` / `FBBF24` 16% / `FDE68A` |
| danger / dangerBg / dangerFg | `DC2626` / `DC2626` 11% / `7F1D1D` | `F87171` / `F87171` 16% / `FCA5A5` |
| infoBg / infoFg | `2563EB` 11% / `1E3A8A` | `3B82F6` 16% / `93C5FD` |

- [ ] **Step 1: اختبار يفشل**

```swift
@Test(arguments: [false, true]) func textIsReadable(dark: Bool) {
  for text in [ColorToken.fg, .fg2, .muted] {
    for ground in [ColorToken.surface, .sheet, .strong] {
      #expect(contrast(text.value(dark: dark), on: ground.value(dark: dark)) >= 4.5)
    }
  }
}
@Test func exactValues() {
  #expect(ColorToken.accent.value(dark: false) == RGBA(r: 0x25/255, g: 0x63/255, b: 0xEB/255, a: 1))
  #expect(ColorToken.border.value(dark: true).a == 0.14)
}
```

- [ ] **Step 2:** Run، Expected: FAIL. **Step 3:** اكتب الكود (معادلة WCAG للتباين). لو لون فشل في التباين، عدّله لأقرب درجة تنجح، وحدّث Figma، وسجّل ده في الـ PR.
- [ ] **Step 4:** نزّل IBM Plex Sans Arabic (Regular, Medium, SemiBold, Bold) من repo ‏IBM الرسمي `github.com/IBM/plex` بعد موافقة إسلام على التحميل، ومعاه ملف رخصة OFL، وسجّل الخط وقت التشغيل.
- [ ] **Step 5: اختبار الخط** في `ReelStudioTests`: ‏`#expect(NSFont(name: "IBMPlexSansArabic", size: 13) != nil)` بعد `Theme.registerFonts()`.
- [ ] **Step 6:** `swift test` · Expected: PASS. Commit.

---

### Task 3: قاعدة البيانات

**Files:** Create: `shared/schema/001.sql`, `mac/Sources/ReelStudioCore/Database.swift`, `mac/Sources/ReelStudioCore/ReelStore.swift`, `mac/Tests/ReelStudioCoreTests/ReelStoreTests.swift`

**Interfaces:**
- Produces:

```swift
public enum Platform: String, CaseIterable, Sendable { case instagram, facebook }
public struct Reel: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var title: String, videoPath: String, coverPath: String?, caption: String
  public var replyKeyword: String?, replyLink: URL?, followersOnly: Bool
  public let createdAt: Date
}
public enum DatabaseError: Error, Equatable { case damaged, newerVersion(Int), failed(String) }
public actor ReelStore {
  public init(directory: URL) throws
  public func save(_ reel: Reel) throws
  public func reels() throws -> [Reel]        // الأحدث الأول
  public func delete(_ id: UUID) throws       // ومعاه منشوراته
}
```

- [ ] **Step 1:** `001.sql`: جدول `reels` بنفس الحقول، وجدول `posts` بـ `id`, `reel_id` (‏`ON DELETE CASCADE`), `platform`, `status`, `scheduled_at`, `approved_at`, `published_at`, `external_id`, `external_url`, `last_error`، و`UNIQUE(reel_id, platform)`. التواريخ نص ISO-8601 بتوقيت UTC. رقم الإصدار في `PRAGMA user_version`.
- [ ] **Step 2: اختبارات تفشل**

```swift
@Test func reelSurvivesReopen() async throws        // عنوان "3 أخطاء في الإضاءة 💡 (Part 2)" ورابط، يتقفل ويتفتح ويرجع مساوي
@Test func openingTwiceKeepsData() async throws     // الترقية مابتتكررش
@Test func damagedFileIsKept() async throws         // محتوى عشوائي: يرمي .damaged، والـ bytes زي ما هي
@Test func newerFileIsRefused() async throws        // user_version = 999: يرمي .newerVersion(999)
@Test func deletingReelDeletesPosts() async throws
@Test func quotesAreSafe() async throws             // عنوان "'); DROP TABLE reels;--" يتحفظ كنص
```

- [ ] **Step 3:** Run، Expected: FAIL. **Step 4:** نفّذ بـ `SQLite3` مباشرة: كل القيم بـ bind، و`foreign_keys=ON`، و`journal_mode=WAL`، والترقية جوه transaction، وملف `reelstudio.sqlite` بصلاحية `0600`. `001.sql` يتنسخ كـ resource من `shared/` بخطوة في `build-app.sh`، والنسخة اللي في `mac/` عليها اختبار إنها مطابقة للأصل.
- [ ] **Step 5:** `swift test` · Expected: PASS. Commit.

---

### Task 4: المفاتيح في Keychain

**Files:** Create: `mac/Sources/ReelStudioCore/SecretStore.swift`, `mac/Tests/ReelStudioCoreTests/SecretStoreTests.swift`

**Interfaces:**
- Produces:

```swift
public enum SecretName: String, CaseIterable, Sendable { case instagram, facebook, cloudflare, ai, replySync, license }
public struct SecretError: Error, Equatable { public let status: OSStatus }
public struct SecretStore: Sendable {
  public init(service: String = AppInfo.bundleID)
  public func set(_ value: String, for name: SecretName) throws
  public func get(_ name: SecretName) throws -> String?
  public func remove(_ name: SecretName) throws
}
```

- [ ] **Step 1: اختبارات تفشل**، بخدمة `test.<UUID>` تتمسح في الآخر: حفظ وقراية، استبدال القيمة، مسح مفتاح مش موجود مايعملش خطأ، قراية مفتاح مش موجود ترجع `nil`، وكل اسم منفصل عن التاني.
- [ ] **Step 2:** Run، Expected: FAIL. **Step 3:** نفّذ بـ `kSecClassGenericPassword` و`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` ومن غير مزامنة iCloud. الخطأ يحمل رقم الحالة بس، مش القيمة.
- [ ] **Step 4:** `swift test` · Expected: PASS. لو Keychain مش متاح على GitHub، الاختبار يعمل keychain مؤقت في الـ workflow، ومايتشالش.
- [ ] **Step 5:** Commit. المهمة دي عليها `/security-review` قبل الدمج.

---

### Task 5: حالات المنشور

**Files:** Create: `shared/cases/post-status.json`, `mac/Sources/ReelStudioCore/Post.swift`, `mac/Tests/ReelStudioCoreTests/PostTests.swift`; Modify: `ReelStore.swift`

**Interfaces:**
- Consumes: `Platform`, `ReelStore` من Task 3.
- Produces:

```swift
public enum PostStatus: String, Codable, CaseIterable, Sendable {
  case draft, awaitingApproval, scheduled, publishing, published, failed, missed, unknown
}
public enum PostEvent: String, Codable, Sendable {
  case submit, approve, edit, start, succeed, failBeforeSend, loseTrack, expire, confirmPublished, confirmNotPublished
}
public struct Post: Identifiable, Equatable, Sendable {
  public let id: UUID; public let reelID: UUID; public let platform: Platform
  public var status: PostStatus; public var scheduledAt: Date?; public var approvedAt: Date?
  public mutating func apply(_ event: PostEvent, at now: Date) throws(TransitionError)
  public func isTooLate(at now: Date) -> Bool   // scheduled وفات ميعاده بأكتر من 120 دقيقة
}
public struct TransitionError: Error, Equatable { public let from: PostStatus; public let event: PostEvent }
// ReelStore: func save(_ post: Post) throws ; func posts() throws -> [Post] ; func expireLatePosts(at: Date) throws -> [Post]
```

الانتقالات المسموحة، وأي حاجة غيرها خطأ:

| من | الحدث | إلى |
|---|---|---|
| draft | submit | awaitingApproval |
| awaitingApproval | approve (لازم ميعاد) | scheduled |
| awaitingApproval, scheduled, failed, missed | edit | awaitingApproval، والموافقة تتمسح |
| scheduled | start | publishing |
| scheduled | expire | missed |
| publishing | succeed | published |
| publishing | failBeforeSend | failed |
| publishing | loseTrack | unknown |
| unknown | confirmPublished / confirmNotPublished | published / failed |

- [ ] **Step 1:** اكتب الجدول في `post-status.json` كقايمة `{from, event, to}`، واختبار يلف على **كل** الحالات × كل الأحداث: الموجود ينجح، والباقي يرمي `TransitionError` والمنشور مايتغيرش.
- [ ] **Step 2: اختبارات تانية تفشل**

```swift
@Test func approvalNeedsATime()          // approve من غير scheduledAt يترفض
@Test func editingRemovesApproval()      // approvedAt == nil بعد edit
@Test func publishedNeverStartsAgain()   // start من published ومن unknown يترفض
@Test func lateBoundary()                // 120 دقيقة بالظبط لأ، و120 وثانية أيوه
@Test func expiredPostsAreSaved() async throws
```

- [ ] **Step 3:** Run، Expected: FAIL. **Step 4:** نفّذ. **Step 5:** `swift test` · Expected: PASS. Commit.

---

### Task 6: هيكل التطبيق

**Files:** Create: `mac/Sources/ReelStudio/AppModel.swift`, `Shell/Sidebar.swift`, `Shell/TopBar.swift`, `Shell/RootView.swift`, `Shell/ErrorView.swift`, `mac/Tests/ReelStudioTests/AppModelTests.swift`

**Interfaces:**
- Consumes: `ReelStore`, `ColorToken`, `Font.plex`.
- Produces: `enum Screen: CaseIterable { case home, analytics, inbox, connections, log }`، و`@MainActor @Observable final class AppModel` فيه `screen: Screen`, `reels: [Reel]`, `posts: [Post]`, `problem: AppProblem?`, `init(open: () throws -> ReelStore)`, `func load() async`. و`enum AppProblem { case damagedData, newerData, cannotOpen }`.

- [ ] **Step 1: اختبارات تفشل:** التطبيق يبدأ على `.home`، و`.damaged` يبقى `.damagedData`، و`load()` يقرا الريلز ويعمل expire للمتأخر.
- [ ] **Step 2:** نفّذ الهيكل زي Figma: شريط جانبي 260 يمين، شريط علوي 56، ومساحة عمل بزوايا 20. عناصر النافذة وأزرارها من النظام نفسه.
- [ ] **Step 3:** في M1 بيظهر اللي شغال بس: الرئيسية، والريلز، والمظهر. باقي الصفحات في القايمة مطفية ومعاها «قريبًا». البحث وحالة الردود مايظهروش لسه.
- [ ] **Step 4:** شاشة الخطأ: «بياناتك زي ما هي، بس مش قادرين نفتحها»، ومعاها زر «افتح مكان الملف».
- [ ] **Step 5:** كل زر أيقونة ليه اسم للـ VoiceOver، والتنقل بالكيبورد `⌘1`، والعناوين الطويلة بتتقص بسطر واحد.
- [ ] **Step 6:** `swift test` · Expected: PASS. Commit.

---

### Task 7: الرئيسية

**Files:** Create: `mac/Sources/ReelStudioCore/HomeSummary.swift`, `mac/Sources/ReelStudio/Home/HomeView.swift`, `Home/EmptyHomeView.swift`, `mac/Tests/ReelStudioCoreTests/HomeSummaryTests.swift`

**Interfaces:**
- Consumes: `Reel`, `Post`, `AppModel`.
- Produces: `struct HomeSummary { let upcoming: [(Reel, Post)]; let needsYou: [(Reel, Post)]; let publishedCount: Int; init(reels: [Reel], posts: [Post], now: Date) }`

- [ ] **Step 1: اختبارات تفشل:** «جاي» فيه المجدول بعد دلوقتي، الأقرب الأول. «محتاجك» فيه `awaitingApproval` و`failed` و`missed` و`unknown`. منشور من غير ريل يتجاهل. من غير بيانات، كله فاضي.
- [ ] **Step 2:** نفّذ `HomeSummary`، ثم شاشة «أول يوم» وشاشة الرئيسية زي Figma: «جاي» و«محتاجك» وعدد المنشور. المشاهدات والمتابعين يستنوا M5، ومايظهرش مكانهم أرقام وهمية.
- [ ] **Step 3:** شاشة أول يوم مافيهاش زر «ريل جديد» في M1، لأنه بييجي في M2. مكتوب: «إضافة الريلز جاية في النسخة الجاية».
- [ ] **Step 4:** في نسخة Debug بس، متغير `REELSTUDIO_DEMO=1` يفتح فولدر مؤقت بعينات Figma. اختبار يثبت إنه مابيلمسش فولدر البيانات الحقيقي.
- [ ] **Step 5:** `build-app.sh`، وصوّر: أول يوم، والرئيسية بالعينات، وشاشة الخطأ، فاتح وداكن. قارنها بـ Figma وصلّح الفروق.
- [ ] **Step 6:** `swift test` · Expected: PASS. Commit.

---

## قبول M1

- [ ] كل الاختبارات ناجحة على الجهاز وGitHub.
- [ ] التطبيق يفتح من Finder، ويقفل ويفتح والبيانات موجودة.
- [ ] الصور مطابقة لـ Figma، فاتح وداكن.
- [ ] حجم التطبيق والذاكرة اتقاسوا واتكتبوا في الـ PR.
- [ ] مراجعة مستقلة ومراجعة أمان لـ Keychain، ومفيش ملاحظة مهمة مفتوحة.
- [ ] فحص البيانات الخاصة أخضر.
