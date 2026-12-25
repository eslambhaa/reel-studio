# M2: الريل والموافقة والجدولة

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** المستخدم يضيف ريل بفيديو حقيقي، يراجعه، يحدد ميعاده، ويوافق عليه. من غير نشر فعلي.

**Architecture:** القواعد كلها في `ReelStudioCore`: الحفظ والموافقة في `ReelStore` (كل عملية transaction واحدة)، الفحص في `ReelCheck`، والملفات في `MediaStore`. الواجهة في `ReelStudio` بتعرض وتنادي بس. كل ريل ليه نسخة فيديو جوه فولدر التطبيق.

**Tech Stack:** Swift 6، SwiftUI، AVFoundation، ImageIO، SQLite3، Swift Testing. **صفر مكتبات خارجية.**

**Spec:** [DESIGN.md](../DESIGN.md) قسم 4 (بند 2 و4) وقسم 6، و[PRODUCT.md](../PRODUCT.md). الشكل: [DESIGN-SYSTEM.md](../DESIGN-SYSTEM.md) و[prototype.html](../design/prototype.html): «ريل جديد»، والمراجعة، والريلز. **بتتبني فوق [M1b](M1b-new-look.md)**، بعد دمجها. ملاحظات M1 المؤجلة: issue 12.

## قرارات محتاجة موافقة إسلام

| القرار | ليه |
|---|---|
| التطبيق ياخد **نسخة** من الفيديو | لو العميل مسح الأصل أو عدّله بعد الموافقة، اللي وافق عليه هو اللي هينزل. على نفس القرص macOS غالبًا مابياخدش مساحة زيادة |
| كابشن واحد وميعاد واحد لإنستجرام وفيسبوك | أبسط لعميل غير تقني. لو منصة حالتها مختلفة، حالتها تظهر لوحدها. قاعدة البيانات تسمح بفصل الميعاد بعدين |
| الريل المتوافق عليه **مقفول**، وزر «عدّل» يفتحه ويلغي الموافقة | عشان حرف بالغلط مايلغيش موافقة من غير ما ياخد باله |
| «اقترح كابشن» و«انشر دلوقتي» مايظهروش | الأول محتاج مفتاح AI، والتاني محتاج النشر (M4). مفيش زرار شكله شغال وهو لأ |
| تحت زر الموافقة سطر واضح: «النشر لسه مش شغال في النسخة دي. الميعاد هيتحفظ، ومفيش حاجة هتنزل.» | عشان محدش يعتمد على الجدولة قبل M4 |

كابشن الـ AI في الـ spec ومالوش مرحلة. الاقتراح: يدخل M5.

## Global Constraints

- كل قيود [M1b](M1b-new-look.md#global-constraints) سارية: macOS 14، عربي RTL، أرقام غربية، مفيش شبكة، مفيش «token/API/webhook» في نص ظاهر، والاختبارات في فولدر مؤقت.
- مفيش منشور يوصل `scheduled` غير من `ReelStore.approve`، أو `apply(.approve)` في الاختبارات والعينات. الواجهة تستخدم `approve` بس.
- الفيديوهات في `<فولدر البيانات>/media/<reel id>/`. المسار في قاعدة البيانات نسبي. أي مسح مساره بيتبني من رقم الريل، مش من نص في قاعدة البيانات.
- حدود Meta المستخدمة في الفحص: مدة ريل [إنستجرام](https://developers.facebook.com/documentation/instagram-platform/instagram-graph-api/reference/ig-user/media) من 3 ثواني لـ 15 دقيقة، و[فيسبوك](https://developers.facebook.com/documentation/video-api/guides/reels-publishing) من 3 لـ 90 ثانية. الكابشن 2200 حرف، و30 هاشتاج، و20 منشن. تتراجع تاني في M4.
- باقي حدود Meta (300 ميجا، عرض 1920، من 23 لـ 60 إطار، وصيغة الصوت) على تحويل الفيديو في M4. لحد وقتها مانكتبش «جاهز للنشر»، نكتب المدة بس.
- شكل الجداول زي ما هو. رقم الإصدار بقى 2 لما يوتيوب وتيك توك اتضافوا بطلب إسلام (2026-12-25)، عشان نسخة أقدم ماتخبّيش منشوراتهم.
- الشغل على branch اسمه `m2-reel-approval`.

## Review Focus

- العميل بدّل الغلاف بعد الموافقة: الموافقة تتلغي زي الكابشن بالظبط (Task 3 و6).
- الريل اتغير بين ما ظهر على الشاشة وضغطة «وافق»: الموافقة تترفض، والشاشة تتحدث (Task 1).
- العميل سحب الفيديو من تطبيق Photos، مش من Finder: يتقبل زي أي ملف (Task 5).
- القرص اتملى أو الفلاشة اتشالت وسط النسخ: مفيش ريل نصه موجود، والخطأ يظهر، واللي اتكتب يفضل في الشاشة (Task 3 و5).
- العميل قفل التطبيق فور ما كتب: آخر حرف يتحفظ قبل القفل (Task 6).

## الملفات

| الملف | وظيفته |
|---|---|
| `Core/ReelDraft.swift` | `ReelDraft` و`ReelEntry` و`StoreError` |
| `Core/ReelStore.swift` | الحفظ والموافقة والإلغاء والمسح |
| `Core/ReelCheck.swift` + `shared/cases/reel-check.json` | هل الريل جاهز، وإيه الناقص |
| `Core/MediaStore.swift` | نسخ الفيديو، معلوماته، والغلاف |
| `Core/SampleVideo.swift` | فيديو قصير متولّد للاختبارات والعينات، `#if DEBUG` بس |
| `App/AppModel.swift` | الفتح بره الواجهة، الشاشة الحالية، والريل المختار |
| `App/Reels/{NewReelView,ReelView,ReelEditor,Fields}.swift` | الشاشتين، وحالة التعديل، والخانات المشتركة |
| `App/Reels/ReelsView.swift`, `App/Home/*`, `App/Settings/SettingsView.swift` | الاختيار، الفلاتر، الأغلفة، وكارت «الريل الجديد» |

`Core` = `mac/Sources/ReelStudioCore`، و`App` = `mac/Sources/ReelStudio`.

---

### Task 1: الحفظ والموافقة

**Files:** Create: `Core/ReelDraft.swift`, `mac/Tests/ReelStudioCoreTests/ApprovalTests.swift` · Modify: `Core/ReelStore.swift`, `Core/Post.swift`

**Interfaces:**
- Consumes: `Reel`, `Post`, `ReelStore.apply/library/posts`.
- Produces:
  - `struct ReelDraft: Equatable, Sendable { var reel: Reel; var platforms: Set<Platform>; var scheduledAt: Date? }`
  - `struct ReelEntry: Identifiable, Equatable, Sendable { let reel: Reel; let posts: [Post]; var draft: ReelDraft; var status: PostStatus; static func group(_ reels: [Reel], _ posts: [Post]) -> [ReelEntry] }`
  - `enum StoreError: Error, Equatable { case changed, notEditable, timePassed, noPlatform }`
  - `ReelStore.save(_ draft: ReelDraft, at now: Date) throws -> ReelEntry`
  - `ReelStore.approve(_ seen: ReelEntry, at now: Date) throws -> ReelEntry`
  - `ReelStore.cancelApproval(_ id: UUID, at now: Date) throws -> ReelEntry`
  - `ReelStore.delete(_ id: UUID) throws` (موجودة، وتبقى ترفض)

**القواعد:**
- `save`: يحفظ الريل ويظبط منشوراته: منصة جديدة تتضاف `draft`، منصة اتشالت يتمسح منشورها، وميعاد اتغير يعمل `reschedule`. `scheduledAt == nil` معناها «لسه ما اختارش»، ومابتمسحش ميعاد متسجل. أي تغيير يلغي الموافقة.
- `save` و`delete` يرموا `.notEditable` لو أي منشور `publishing` أو `published` أو `unknown`. (M4 يراجع تعديل ريل نزل على منصة ومانزلش على التانية.)
- `approve`: يقارن `seen` باللي متخزن. لو مختلف يرمي `.changed`. لو مفيش منشورات `.noPlatform`، ولو ميعاد منشور لسه ما اتوافقش عليه `<= now` يرمي `.timePassed`. بعدها `draft` ياخد `submit` ثم `approve`، و`awaitingApproval` ياخد `approve`. أي حالة تانية غير `scheduled` ترمي `TransitionError`. كله أو ولا حاجة.
- `ReelEntry.status` = أول حالة موجودة بالترتيب: `unknown, failed, missed, publishing, awaitingApproval, scheduled, draft, published`. من غير منشورات: `draft`.
- مواعيد `Post` تتقرب لـ millisecond زي `Reel.createdAt`، وإلا مقارنة `seen` تفشل بعد إعادة الفتح.

- [ ] **Step 1: اختبارات تفشل** في `ApprovalTests`:

```swift
@Test func approvesOnlyWhatWasOnScreen() async throws {
  // seen = save(draft); بعدها save(draft بكابشن جديد)
  await #expect(throws: StoreError.changed) { try await store.approve(seen, at: now) }
  #expect(try await store.posts().allSatisfy { $0.approvedAt == nil })
}
@Test func approvingSchedulesEveryChosenPlatform() async throws {
  let approved = try await store.approve(seen, at: now)
  #expect(approved.posts.map(\.status) == [.scheduled, .scheduled])
  #expect(approved.posts.allSatisfy { $0.approvedAt == now })
}
@Test func aPassedTimeApprovesNothing() async throws {        // ميعاد == now، وقبل now
  await #expect(throws: StoreError.timePassed) { try await store.approve(seen, at: due) }
}
@Test func entryIsTheSameAfterReopening() async throws {      // now فيها كسور أصغر من millisecond
  #expect(try await reopened.library(at: now).reels.map(\.id) == [saved.id])
  _ = try await reopened.approve(saved, at: now)             // مايرميش .changed
}
```

ومعاهم، كل واحد باسمه: `savingTheSameDraftKeepsTheApproval`، `aNewTimeCancelsTheApproval`، `aRemovedPlatformLosesItsPost`، `anAddedPlatformNeedsApproval` (والمنصة القديمة كمان ترجع `awaitingApproval`)، `cancelApprovalOpensTheReel`، `aReelBeingPublishedCannotChange` (arguments: `publishing, published, unknown`، لـ `save` و`delete`)، `aMissedReelNeedsANewTimeThenApproval`، `theWorstStatusLeads`.

- [ ] **Step 2:** `cd mac && swift test --filter ApprovalTests` · Expected: FAIL، الأسماء مش موجودة.
- [ ] **Step 3:** نفّذ الأنواع والدوال بالقواعد اللي فوق.
- [ ] **Step 4:** `swift test` · Expected: PASS، واختبارات M1 زي ما هي.
- [ ] **Step 5:** Commit: `Save a reel with its platforms and time, and approve only what was shown`

---

### Task 2: هل الريل جاهز؟

**Files:** Create: `Core/ReelCheck.swift`, `shared/cases/reel-check.json`, `mac/Tests/ReelStudioCoreTests/ReelCheckTests.swift`, `shared/cases/post-refusals.json` · Modify: `PostTests.swift`

**Interfaces:**
- Consumes: `ReelDraft`.
- Produces:
  - `struct VideoInfo: Equatable, Codable, Sendable { let seconds: Double; let width: Int; let height: Int }`
  - `enum ReelProblem: Hashable, Sendable { case noVideo, tooShort, tooLong(Platform), notVertical, captionTooLong, tooManyHashtags, tooManyMentions, keywordWithoutLink, linkWithoutKeyword, noPlatform, noTime, timePassed; var blocks: Bool }`
  - `ReelDraft.problems(video: VideoInfo?, now: Date) -> [ReelProblem]` بترتيب الـ enum
  - `enum ReplyLink { static func parse(_ text: String) -> URL? }`

**القواعد:** `notVertical` (العرض أكبر من أو يساوي الطول) تحذير، والباقي يمنع الموافقة. ولا واحد منهم يمنع حفظ المسودة. طول الكابشن بـ `utf16.count`. `tooLong(.facebook)` فوق 90 ثانية، و`tooLong(.instagram)` فوق 900، للمنصات المختارة بس. `ReplyLink.parse`: يشيل المسافات، يضيف `https://` لو مفيش بروتوكول، ويقبل `https` و`http` بس وبشرط يكون فيه اسم موقع فيه نقطة.

- [ ] **Step 1:** اكتب `reel-check.json`: قايمة `{ "name", "seconds", "width", "height", "captionLength", "hashtags", "mentions", "keyword", "link", "platforms", "minutesFromNow", "problems": [] }`. حالات الحدود: 2.9 و3 ثانية، 90 و90.1 بفيسبوك ومن غيره، 900 و900.1، كابشن 2200 و2201، هاشتاج 30 و31، منشن 20 و21، ميعاد 0 و1 دقيقة، مربع، كلمة من غير رابط والعكس، ومن غير فيديو (`seconds: null`).
- [ ] **Step 2: اختبارات تفشل:** `followsTheSharedCases` يمر على الملف كله، و`everyProblemHasACase` يتأكد إن كل نوع مشكلة ليه حالة. `linksAreCleaned`:

```swift
#expect(ReplyLink.parse(" drive.google.com/file/d/1 ")?.absoluteString == "https://drive.google.com/file/d/1")
#expect(ReplyLink.parse("javascript:alert(1)") == nil)
#expect(ReplyLink.parse("file:///etc/passwd") == nil)
#expect(ReplyLink.parse("كلام") == nil)
```

- [ ] **Step 3:** ملف جديد `shared/cases/post-refusals.json` للرفض المشروط (بند في issue 12): `[{ "from", "event", "minutesLate": 121 أو null }]`، و`null` معناها من غير ميعاد. فيه `scheduled + start` متأخر 121 دقيقة، و`awaitingApproval + approve` من غير ميعاد. اختبار `refusesTheSharedCases` يقراه. `post-status.json` واختباره (13 انتقال) زي ما هم.
- [ ] **Step 4:** نفّذ. `swift test` · Expected: PASS. Commit: `Check that a reel is ready, with cases shared with Windows`

---

### Task 3: الفيديو والغلاف

**Files:** Create: `Core/MediaStore.swift`, `Core/SampleVideo.swift`, `mac/Tests/ReelStudioCoreTests/MediaStoreTests.swift` · Modify: `Core/ReelStore.swift` (صلاحيات الفولدر الموجود)

**Interfaces:**
- Consumes: `VideoInfo`.
- Produces:
  - `struct MediaStore: Sendable { init(directory: URL) }`، و`directory` هو فولدر البيانات
  - `static func info(of file: URL) async throws -> VideoInfo`
  - `func addVideo(_ file: URL, to reel: UUID) async throws -> String` (بيرجع المسار النسبي، وبيعمل `frame.jpg` كمان)
  - `func setCover(_ image: URL, of reel: UUID) async throws -> String`
  - `func url(_ path: String) -> URL?`، و`func picture(of reel: Reel) -> URL?` (الغلاف المختار، ثم `frame.jpg`، ثم `nil`)
  - `func remove(_ reel: UUID) throws` (لسلة المهملات)
  - `enum MediaError: Error, Equatable { case notAVideo, notAnImage, noSpace, failed }`
  - `enum SampleVideo { static func make(at: URL, seconds: Double, width: Int, height: Int) async throws }`

**القواعد:** الأبعاد بعد تطبيق دوران الفيديو (فيديو الموبايل بيتسجل بالعرض ومعاه دوران). الـ symlink يتحل قبل النسخ، وإلا النسخة تبقى مجرد رابط. النسخ لاسم مؤقت في نفس الفولدر، ثم `rename`. أي فشل يمسح اللي اتكتب. الغلاف يتحول JPEG بـ sRGB، وأكبر ضلع 1920. **كل غلاف جديد باسم جديد** (`cover-<uuid>.jpg`)، عشان الريل نفسه يتغير فالموافقة تتلغي. الغلاف القديم يتمسح بعد ما الحفظ في قاعدة البيانات ينجح. `url()` ترفض أي مسار مطلق أو فيه `..`.

- [ ] **Step 1: اختبارات تفشل:** `aPhoneVideoIsVertical` (1920×1080 مع دوران 90)، `theCopySurvivesDeletingTheOriginal`، `aLinkedFileIsCopiedNotLinked`، `aTextFileNamedMP4IsRefused`، `aFailedCopyLeavesNothing` (فولدر `media` للقراية بس)، `thePictureFallsBackToTheFrame`، `aCoverBecomesAJPEG`، `aSecondCoverHasANewName`، `pathsCannotLeaveTheFolder` (arguments: `"/etc/passwd"`, `"../x"`, `"media/../../x"`)، `anOldOpenFolderIsClosed` (فولدر 0755 يبقى 0700 بعد فتح `ReelStore`). الملف كله `#if DEBUG` عشان `SampleVideo`.
- [ ] **Step 2:** Run · Expected: FAIL. نفّذ بـ `AVURLAsset` و`AVAssetImageGenerator` و`FileManager.copyItem` (بيعمل clone على APFS).
- [ ] **Step 3:** `swift test` و`swift test -c release -Xswiftc -enable-testing` · Expected: PASS في الاتنين. Commit: `Keep a private copy of each reel's video and cover`

---

### Task 4: الفتح والتنقل

**Files:** Modify: `App/AppModel.swift`, `App/ReelStudioApp.swift`, `App/Shell/RootView.swift`, `App/Shell/Rail.swift`, `AppModelTests.swift` (`Screen` مابقاش `CaseIterable`)

**Interfaces:**
- Consumes: Tasks 1 و3.
- Produces:
  - `enum Screen: Hashable { case home, reels, newReel, reel(UUID), settings }`. الشريط بيعلّم «الريلز» في `newReel` و`reel`
  - `AppModel.init(open: @escaping @Sendable () async throws -> (ReelStore, MediaStore))`
  - `AppModel.entries: [ReelEntry]` (من `library(at:)` بـ `ReelEntry.group`)، و`media: MediaStore?`، و`store: ReelStore?`
  - `AppModel.newReel: NewReel` (من Task 5)
  - `AppModel.leave: (() async -> Bool)?` (تتنادى قبل تغيير الشاشة وقبل القفل، و`false` معناها الحفظ فشل)، و`func show(_ screen: Screen) async`

- [ ] **Step 1: اختبارات تفشل:** `openingDoesNotBlockTheWindow` (فتح بياخد ثانية، و`isLoaded` بـ false والـ main actor بيرد)، `twoLoadsOpenOnce`، `aDeletedReelReturnsHome`، `leavingWaitsForTheSave`.
- [ ] **Step 2:** نفّذ. الفتح في `Task.detached`. `⌘N` لريل جديد. القفل: `applicationShouldTerminate` يرجّع `.terminateLater` لحد ما `leave` يخلص.
- [ ] **Step 3:** `swift test` · Expected: PASS. Commit: `Open data off the main thread and move between reels`

---

### Task 5: شاشة «ريل جديد»

**Files:** Create: `App/Reels/NewReelView.swift`, `App/Reels/Fields.swift`, `mac/Tests/ReelStudioTests/NewReelTests.swift` · Modify: `App/Home/EmptyHomeView.swift`

**Interfaces:**
- Consumes: `MediaStore`, `ReelStore.save`, `ReelDraft.problems`.
- Produces:
  - `@MainActor @Observable final class NewReel { var draft: ReelDraft; var linkText: String; private(set) var video: URL?; private(set) var info: VideoInfo?; private(set) var failure: String?; private(set) var isSaving: Bool; func choose(_ file: URL) async; func save(in: ReelStore, _: MediaStore, at: Date) async -> UUID? }`
  - `Fields.swift`: `LabeledField`, `SwitchRow`, `StepBar` (شريط الخطوة)، و`ReelProblem.text`

**زي `prototype.html`.** العنوان بييجي من اسم الملف، ويتعدل في المراجعة. المنصات و«للمتابعين بس» من الإعدادات، وافتراضيًا كلهم مفتوحين. الميعاد فاضي لحد ما يختاره.

اللي اتكتب يفضل لو راح لشاشة تانية ورجع: `AppModel` هو اللي ماسك `NewReel` لحد الحفظ. لو قفل التطبيق وفيه فيديو مختار، يتسأل: «احفظ مسودة» أو «اقفل من غير حفظ» أو «إلغاء».

- [ ] **Step 1: اختبارات تفشل:** `savingNeedsOnlyAVideo`، `theTitleComesFromTheFile`، `aFailedCopyKeepsWhatWasTyped` (`save` بترجع nil، و`failure` فيها نص، والكلمة موجودة، وقاعدة البيانات فاضية)، `aFailedDatabaseSaveRemovesTheCopy`، `aBadLinkIsNotSavedSilently` (`failure` بتقول الرابط مش مظبوط)، `savingTwiceQuicklyMakesOneReel`، `aDroppedFileSurvivesItsSource` (الأصل يتمسح بعد `choose` وقبل `save`)، `incomingFilesAreCleaned`.
- [ ] **Step 2:** نفّذ. السحب بـ `Transferable` و`FileRepresentation(importedContentType: .movie)`، عشان السحب من Photos يشتغل. الملف اللي بيوصل كده مؤقت: يتنسخ جوه الـ closure نفسها لفولدر تجهيز `media/.incoming/<uuid>/`. الفولدر ده يتمسح بعد الحفظ، أو اختيار فيديو تاني، وعند فتح التطبيق. زر الاختيار بـ `fileImporter`. «كمل للمراجعة» و«احفظ مسودة» الاتنين يحفظوا؛ الأول يفتح الريل، والتاني يرجع للرئيسية.
- [ ] **Step 3:** زر «ريل جديد» في شاشة أول يوم والرئيسية.
- [ ] **Step 4:** `swift test` · Expected: PASS. بإيدك في التطبيق: سحب من Finder، وسحب من Photos، واختيار بالزرار، والتنقل بالكيبورد. Commit: `Add a reel from a video`

---

### Task 6: شاشة المراجعة والموافقة

**Files:** Create: `App/Reels/ReelView.swift`, `App/Reels/ReelEditor.swift`, `mac/Tests/ReelStudioTests/ReelEditorTests.swift`

**Interfaces:**
- Consumes: Tasks 1 لـ 5.
- Produces: `@MainActor @Observable final class ReelEditor { var draft: ReelDraft { didSet }; var linkText: String { didSet }; private(set) var linkIsBad: Bool; private(set) var entry: ReelEntry; private(set) var problems: [ReelProblem]; private(set) var notice: Notice?; var isLocked: Bool; func approve(at: Date) async; func unlock(at: Date) async; func chooseCover(_: URL) async; func delete() async -> Bool; func finishSaving() async -> Bool }`

**السلوك:**
- الحفظ تلقائي: مهمة واحدة شغالة، وبتحفظ آخر نسخة لحد ما مايبقاش فيه جديد. لو الحفظ فشل يظهر خطأ والكلام يفضل.
- رابط نصه مكتوب أو غلط: `linkIsBad`، يمنع الموافقة، والرابط المحفوظ يفضل زي ما هو. يتمسح بس لو الخانة فاضية.
- لو الحفظ فشل وقت الخروج من الشاشة: يفضل فيها ويظهر الخطأ. وقت قفل التطبيق: يتسأل «حاول تاني» أو «اقفل من غير حفظ». `.terminateLater` لازم ياخد رد في كل الأحوال.
- `approve` تستنى `finishSaving` الأول، وتبعت الـ `entry` المعروضة. لو الحفظ فشل، مفيش موافقة.
- لو قفل كل المنصات وخرج، الميعاد بيضيع لأنه متسجل على المنشورات. مقبول.
- `isLocked` لما أي منشور `scheduled` أو `publishing` أو `published` أو `unknown`. لو كله `scheduled` الشريط يقول «عدّل»، ومعاها «هتحتاج توافق تاني». في الباقي مفيش «عدّل»، والحالة مكتوبة بس.
- نصوص ثابتة: `.changed` ← «الريل اتغير. راجعه تاني قبل ما توافق.» · `.timePassed` ← «الميعاد ده عدّى. اختار ميعاد جديد.» · `missed` ← «الميعاد عدّى والريل مانزلش. اختار ميعاد جديد ووافق تاني.»
- الشريط: «الميعاد: {الميعاد}، على {المنصات}.» وتحته سطر إن النشر لسه مش شغال.
- المسح بتأكيد بيذكر اسم الريل، وإن الفيديو هيروح لسلة المهملات.

- [ ] **Step 1: اختبارات تفشل:** `typingFastSavesTheLastText`، `quittingRightAfterTypingKeepsIt`، `approvingSavesFirst`، `anApprovedReelIsLocked`، `unlockingCancelsTheApproval`، `blockedReelsCannotBeApproved`، `aWarningDoesNotBlock`، `aChangeElsewhereRefreshesTheScreen`، `aFailedSaveKeepsTheText`، `aMissingVideoIsExplained`، `aNewCoverCancelsTheApproval` (غلاف مكان غلاف)، `aHalfTypedLinkKeepsTheSavedOne`، `anEmptyLinkRemovesIt`، `aPublishedReelCannotBeUnlocked`، `aFailedSaveStopsLeaving`.
- [ ] **Step 2:** نفّذ الشاشة زي `prototype.html`. الفيديو يشتغل جوه الشاشة بـ `VideoPlayer`. تعديل العنوان في مكانه.
- [ ] **Step 3:** `swift test` · Expected: PASS. Commit: `Review a reel, approve it, and open it again for changes`

---

### Task 7: صفحة الريلز والرئيسية والإعدادات

**Files:** Modify: `App/Reels/ReelsView.swift`, `App/Home/HomeView.swift`, `App/Settings/SettingsView.swift` والاختبارات

**Interfaces:** Consumes: `ReelEntry`, `MediaStore.picture`. Produces: `enum ReelFilter: CaseIterable { case all, unfinished, problems; func includes(_ entry: ReelEntry, now: Date) -> Bool }`

- [ ] **Step 1: اختبارات تفشل:** `everyStatusHasOneFilter`: «ناقص» = `draft, awaitingApproval`. «أخطاء» = `failed, missed, unknown` والمجدول اللي ميعاده عدّى. الباقي في «الكل» بس.
- [ ] **Step 2:** كل غلاف في صفحة الريلز زرار ومعاه حالته، وفوقهم الفلاتر الـ3. الأغلفة الحقيقية مصغرة وبتتحمل بره الواجهة، وتظهر كمان في صفوف الرئيسية والـ7 أيام، وكلها تفتح الريل. ريل من غير منشورات يظهر عادي. كارت «الريل الجديد» يتضاف للإعدادات: إنستجرام، فيسبوك، وللمتابعين بس، باختبار `newReelsUseTheDefaults`.
- [ ] **Step 3:** `swift test` · Expected: PASS. Commit: `Open reels from their page and home`

البحث مؤجل لـ M5: مالوش لازمة مع عدد ريلز صغير.

---

### Task 8: العينات والتجربة

**Files:** Modify: `App/Demo.swift`, `ScreenshotTests.swift`, `README.md`, `docs/WORKFLOW.md`, `docs/DESIGN.md` (قرارات M2)، `mac/VERSION` ← `0.2.0`

- [ ] **Step 1:** العينات تستخدم فيديوهات من `SampleVideo` بألوان الأغلفة في التجربة.
- [ ] **Step 2:** صوّر، فاتح وداكن: ريل جديد فاضي ومليان، مراجعة، متوافق عليه، فات ميعاده، والريلز، والرئيسية. قارنها بـ `prototype.html` وصلّح الفروق.
- [ ] **Step 3:** في التطبيق المبني، على فولدر تجربة: ضيف ريل ← راجع ← وافق ← اقفل ← افتح ← عدّل ← الموافقة اتلغت ← امسح.
- [ ] **Step 4:** Commit: `Show the demo with real sample videos`

---

## قبول M2

- [ ] كل الاختبارات ناجحة على الجهاز (debug وrelease) وGitHub.
- [ ] خطوات Task 8 Step 3 اتجربت في التطبيق نفسه.
- [ ] السحب من Photos اتجرب فعليًا.
- [ ] مفيش طريق في الواجهة يوصل منشور لـ `scheduled` من غير ضغطة «وافق وجدول».
- [ ] الصور مطابقة لـ `prototype.html`، فاتح وداكن.
- [ ] VoiceOver: كل زرار وخانة ليهم اسم، وإضافة ريل والموافقة عليه ممكنين بالكيبورد بس.
- [ ] مراجعة مستقلة من غير ملاحظة مهمة مفتوحة، وفحص البيانات الخاصة أخضر.
