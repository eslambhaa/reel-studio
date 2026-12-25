# M2b: شغل من غير Meta

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** التطبيق يتستخدم بالكيبورد وVoiceOver، أي فيديو يتحول للشكل اللي إنستجرام وفيسبوك بيقبلوه، ونعرف مساحة العميل على Cloudflare تنفع لتقديم الفيديو ولا لأ.

**Architecture:** الكيبورد وVoiceOver تعديلات صغيرة في مكونات `ReelStudio` الموجودة، من غير شاشات جديدة. التحويل ملف واحد في `ReelStudioCore` بيقرا بـ `AVAssetReader` ويكتب بـ `AVAssetWriter`. تجربة Cloudflare مؤقتة في `~/phase0-spike/video/`، بره الريبو، ونتيجتها بس هي اللي تدخل.

**Tech Stack:** Swift 6، SwiftUI، AppKit، AVFoundation، Swift Testing. التجربة: Node 24 وWorkers وKV. **صفر مكتبات خارجية في التطبيق.**

**Spec:** [ROADMAP.md](ROADMAP.md) قسم M2b والقرار 1، و[DESIGN.md](../DESIGN.md) أقسام 4 و6 و7، وissue 12.

## Global Constraints

- كل قيود [M2](M2-reel-approval.md#global-constraints) سارية: macOS 14، عربي RTL، أرقام غربية، والاختبارات في فولدر مؤقت.
- الشغل على branch اسمه `m2b-before-meta`.
- شكل البيانات يفضل إصدار 2.
- الفيديو الناتج: MP4، H.264، ‏1080×1920، ‏30 إطار، ألوان BT.709، وصوت AAC 48 كيلو ستريو 128k، و`moov` في أول الملف. الحدود من [صفحة Meta](https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media).
- حجم الناتج 250 مليون بايت أو أقل، تحت حد Meta (300 ميجا).
- التحويل مايتوصلش بزرار في M2b. M4 هي اللي بتناديه وقت التسليم.
- تجربة Cloudflare على حساب التجربة وباسم `phase0-video` بس. ممنوع لمس `ig-comment-replies` أو أي حاجة على حساب إسلام الأساسي.
- التوكن يكتبه إسلام بنفسه في `~/phase0-spike/.secrets.env`. مايتطبعش، ومايتقريش في الشات.
- إعدادات الماك بتاعة إسلام ماتتغيرش. التنقل بالكيبورد يتشغل لنسخة العينات بس، بـ `-AppleKeyboardUIMode 2` وقت الفتح.

## Review Focus

- القرص اتملى أو التحويل اتلغى في النص: مفيش ملف ناقص يفضل، والفيديو الأصلي ما اتلمسش (Task 3).
- فيديو الموبايل اللي متخزن بالعرض ومعاه لفّة: يطلع واقف مش نايم (Task 3).
- فيديو 15 دقيقة: الحجم يفضل تحت الحد (Task 3).
- فولدر ريل مش موجود في قاعدة البيانات: يروح لسلة المهملات، مايتمسحش نهائي. ولو قاعدة البيانات ما اتفتحتش، مفيش حاجة تتلمس (Task 2).
- المستخدم اختار 31 ونقل بالأسهم لشهر أقصر، أو رجع ليوم فات: يقف على يوم ينفع يتاختار (Task 1).

## الملفات

| الملف | التغيير |
|---|---|
| `App/Reels/Fields.swift` | علامة التركيز على الخانات، وأسهم التقويم |
| `App/Shell/Pieces.swift`, `App/Shell/Rail.swift`, `App/Reels/ReelsView.swift`, `App/Settings/SettingsView.swift` | علامة التركيز على الزراير، والارتفاع 44 |
| `Core/MonthGrid.swift` | اليوم اللي السهم بيوصله |
| `Core/MediaStore.swift`, `Core/Library.swift`, `Core/ReelStore.swift` | تنضيف فيديو اتساب بعد كراش |
| `Core/VideoConverter.swift` (جديد) | التحويل |
| `docs/plans/M0-results.md` | نتيجة تجربة Cloudflare |

`Core` = `mac/Sources/ReelStudioCore`، و`App` = `mac/Sources/ReelStudio`.

---

### Task 1: الكيبورد وVoiceOver

**Files:** Modify: `App/Reels/Fields.swift`, `App/Shell/{Pieces,Rail}.swift`, `App/Reels/ReelsView.swift`, `App/Settings/SettingsView.swift`, `App/Home/HomeView.swift`, `Core/MonthGrid.swift` · Test: `MonthGridTests`, `AccessibilityTests` (جديد)

**Interfaces:**
- Produces: `MonthGrid.day(from: Date, moving: Int, notBefore: Date, calendar: Calendar = .current) -> Date`، و`View.focusMark(_ shape: some InsettableShape) -> some View`

- [ ] **Step 1: نشوف الواقع الأول.** ابني نسخة العينات وافتحها بـ `open "…/Reel Studio Demo.app" --args -AppleKeyboardUIMode 2`. امشي بـ Tab في كل شاشة، واكتب في الـ ledger: كل زرار ما اتوصلوش، وكل مكان التركيز فيه مش ظاهر. واقرا شجرة VoiceOver بـ `app_ax_find`، واكتب أي عنصر من غير اسم.
- [ ] **Step 2: اختبارات تفشل** لأسهم التقويم:

```swift
@Test func arrowsMoveByDayAndWeek() {
  #expect(MonthGrid.day(from: day(2026, 12, 25), moving: 7, notBefore: day(2026, 12, 25)) == day(2027, 1, 1))
  #expect(MonthGrid.day(from: day(2026, 12, 31), moving: 1, notBefore: day(2026, 12, 25)) == day(2027, 1, 1))
}
@Test func arrowsStopAtToday() {
  #expect(MonthGrid.day(from: day(2026, 12, 26), moving: -7, notBefore: day(2026, 12, 25)) == day(2026, 12, 25))
}
```

- [ ] **Step 3:** شغّل `swift test --filter MonthGridTests` · Expected: FAIL، `day(from:moving:notBefore:)` مش موجودة.
- [ ] **Step 4: الأسهم.** نفّذ `MonthGrid.day`، ووصّلها بـ `.onMoveCommand` على شبكة الأيام. الشبكة كلها وقفة Tab واحدة، مش 30. السهم الشمال = اليوم اللي بعده لأن الشبكة RTL، والتحت = بعده بأسبوع. الشهر المعروض يتبع اليوم، والساعة ماتتغيرش.
- [ ] **Step 5: علامة التركيز.** `focusMark` بترسم خط 2 بلون `.fg` حوالين العنصر اللي عليه التركيز. تتحط على الخانات (لأن `focusRingType = .none` مخبّي العلامة) وعلى كل زرار Step 1 لقاه من غير علامة. مش بتظهر على زرار اتداس بالماوس.
- [ ] **Step 6: الارتفاع.** زراير «فاتح/داكن» وفلاتر الريلز من 40 لـ 44، وأسهم الشهر 44×44.
- [ ] **Step 7: اختبار الأسماء** في `AccessibilityTests`: افتح `RootView` في `NSWindow` على كل شاشة (الرئيسية، الريلز، ريل جديد، ريل، الإعدادات)، وامشي على `accessibilityChildren()`. كل عنصر دوره زرار أو خانة أو اختيار لازم اسمه مش فاضي، وعدد العناصر أكبر من صفر. أثبت إنه بيمسك: شيل `accessibilityLabel` من زرار المسح مؤقتًا، شوفه يفشل، ورجّعه.
  لو الشجرة طلعت فاضية جوه الاختبار، اكتب ruling، وخلّي الدليل من `app_ax_find` في التطبيق.
- [ ] **Step 8:** صلّح كل عنصر من غير اسم من Step 1.
- [ ] **Step 9:** شغّل كل الاختبارات · Expected: PASS. Commit: `feat: use the whole app from the keyboard`

---

### Task 2: تنضيف فيديو اتساب بعد كراش

**Files:** Modify: `Core/{MediaStore,Library,ReelStore}.swift` · Test: `MediaStoreTests`

**Interfaces:**
- Produces: `MediaStore.clearLeftovers(keeping reels: Set<UUID>)` بدل `clearLeftovers()`، و`Library.init(directory:exclusive:discard:)` بـ `discard` داخلي للاختبارات عشان مانملاش سلة المهملات، و`ReelStore.idsAtOpen: Set<UUID>` بتتقرا جوه `init`، فلو القراية فشلت الفتح كله يفشل.

**القاعدة:** عند الفتح، أي فولدر اسمه رقم ريل ومش موجود في قاعدة البيانات يروح لسلة المهملات بـ `discard`. القايمة تتقرا بعد فتح قاعدة البيانات بنجاح. لو القراية فشلت، مفيش تنضيف خالص. وده بيحصل مع `exclusive: true` بس، عشان نسخة تانية مفتوحة ممكن تكون بتنسخ فيديو دلوقتي. الفولدرات اللي اسمها مش رقم ماتتلمسش.

- [ ] **Step 1: اختبارات تفشل:**
  - `aCopyWithoutAReelGoesToTheTrash`: `addVideo` من غير `save`، وبعدها `Library` جديدة ← الفولدر اتشال، و`discard` اتنادت عليه مرة واحدة.
  - `savedReelsKeepTheirVideo`: `addVideo` ثم `save`، وبعدها `Library` جديدة ← الملف موجود بنفس البايتات.
  - `unreadableDataTouchesNoFiles`: قاعدة بيانات تالفة وفولدر ريل ← `Library.init` يرمي خطأ، والفولدر موجود.
  - `otherFoldersStay`: `media/notes/` ← موجود.
  - `aSharedOpenTouchesNoFolders`: من غير `exclusive` ← الفولدر موجود.
- [ ] **Step 2:** شغّل `swift test --filter MediaStoreTests` · Expected: الأول FAIL، الفولدر لسه موجود. الباقيين حماية وممكن ينجحوا من الأول.
- [ ] **Step 3:** نفّذ، وشغّل كل الاختبارات · Expected: PASS. Commit: `fix: clear a video whose reel was never saved`

---

### Task 3: تحويل الفيديو

**Files:** Create: `Core/VideoConverter.swift`, `mac/Tests/ReelStudioCoreTests/VideoConverterTests.swift` · Modify: `Core/SampleVideo.swift` (صوت اختياري)

**Interfaces:**
- Consumes: `MediaStore.info(of:)`، `MediaError`، `SampleVideo.make`.
- Produces:
  - `enum VideoConverter { static func convert(_ file: URL, to output: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws }`
  - `VideoConverter.videoBitRate(seconds: Double) -> Int`
  - `SampleVideo.make(..., sound: Bool = false)`

**القواعد:**
- المقاس 1080×1920، و720×1280 للريلز الأطول من حوالي 5 دقايق (اتغير بعد القياس على GitHub). الفيديو يتوسّط كامل من غير قص، والفراغ أسود. نفس اختيار أداة إسلام الشغالة.
- `videoBitRate` = الأقل من 10,000,000 و`(250,000,000 × 8 × 0.95 ÷ seconds) − 128,000`. الـ 5% لبيانات الملف.
- `AVVideoAllowFrameReorderingKey: false`، ومفتاح كل ثانيتين. `shouldOptimizeForNetworkUse = true`.
- HDR يتحول لـ BT.709 عن طريق `AVMutableVideoComposition`.
- فيديو من غير صوت يفضل من غير مسار صوت. قبوله عند Meta يتأكد في M0 Task 5.
- الكتابة في ملف `.part-` جنب الناتج، ويتنقل لاسمه بعد النجاح بس. أي خطأ أو إلغاء يمسحه. ناتج موجود قبلها مايتلمسش لو التحويل فشل.
- القرص المليان = `MediaError.noSpace`، ملف مش فيديو = `.notAVideo`، والباقي `.failed`. الإلغاء يرمي `CancellationError`.

- [ ] **Step 1: اختبارات تفشل:**

```swift
@Test func theBitRateKeepsLongReelsUnderTheLimit() {
  #expect(VideoConverter.videoBitRate(seconds: 60) == 10_000_000)
  let long = VideoConverter.videoBitRate(seconds: 900)
  #expect((long + 128_000) * 900 / 8 <= 250_000_000 && long > 1_500_000)
}
```

  - `aWideVideoIsFittedNotCropped`: مصدر 160×90 ← الناتج 1080×1920، بكسل النص بلون المصدر، وبكسل الركن أسود.
  - `aPhoneVideoStaysUpright`: مصدر 160×90 بـ `rotated` ← بكسل كل ركن بلون المصدر (مالي الشاشة).
  - `theResultIsWhatInstagramTakes`: codec = `avc1`، ‏30 إطار (±0.5)، transfer = ITU_R_709_2، صوت AAC ‏48000 وقناتين، و`moov` قبل `mdat`، والمدة ±0.1 ثانية.
  - `silentVideoStaysSilent`: صفر مسارات صوت.
  - `cancellingLeavesNothing`: إلغاء بعد أول `progress` ← `CancellationError`، الفولدر مافيهوش غير المصدر، وبايتات المصدر زي ما هي.
  - `aFailureKeepsTheOldResult`: ناتج قديم ومصدر نصي ← `.notAVideo`، والناتج القديم زي ما هو.
- [ ] **Step 2:** شغّل `swift test --filter VideoConverterTests` · Expected: FAIL، `VideoConverter` مش موجود.
- [ ] **Step 3:** نفّذ `convert`. الصوت والصورة يتكتبوا بالتوازي، وإلا الكتابة ممكن تقف مستنية.
- [ ] **Step 4:** شغّل الاختبارات · Expected: PASS، وكلهم مع بعض أقل من 20 ثانية.
- [ ] **Step 5: فيديوهات حقيقية** بـ ffmpeg في الـ scratchpad: 4K رأسي 10 ثواني، موبايل بالعرض ومعاه لفّة، HDR (HLG 10-bit)، ومن غير صوت. حوّلهم، وافحصهم بـ `ffprobe`، وشوف صورة من كل واحد. قارن HDR بالأصل بالعين. سجّل السرعة والحجم.
- [ ] **Step 6: الـ edit list.** Meta كاتبة «من غير edit lists». دوّر على `elst` في الناتج. لو موجود في الصورة، أصلحه. لو في الصوت بس (بداية AAC)، اكتب ruling وضيف سطر في M0 Task 5 يجرب قبوله.
- [ ] **Step 7:** Commit: `feat: convert any video to what the platforms take`

---

### Task 4: تجربة Cloudflare (تترمي بعدها)

**Files:** Create في `~/phase0-spike/video/`: `worker.js`, `probe.mjs` · Modify في الريبو: `docs/plans/M0-results.md`, `docs/plans/ROADMAP.md`

**السؤال:** خدمة العميل المجانية تقدر تستلم فيديو 75 ميجا وتقدمه كملف واحد، جوه الحدود، وبتوكن محدود؟

**اللي اتأكد من القراية:**
- الأجزاء 25 ميجا في KV، والطلب الواحد لحد 100 ميجا، و[المعالجة 10 مللي ثانية](https://developers.cloudflare.com/workers/platform/limits/) من غير وقت الانتظار.
- [شروط منصة المطورين](https://www.cloudflare.com/service-specific-terms-developer-platform/) بتسمح باستضافة محتوى عليها ومابتمنعش الفيديو. [شروط الـ CDN](https://www.cloudflare.com/service-specific-terms-application-services/) بتسمي منصة المطورين كطريقة مسموحة، بس بتقول «خدمات مدفوعة»، ومش واضح الخطة المجانية داخلة ولا لأ.

- [ ] **Step 1 (إسلام):** على حساب التجربة، يعمل توكن بتلات صلاحيات تعديل بس: Workers Scripts وWorkers KV Storage وD1. مدته أسبوع، ولحساب التجربة بس. ويحطه بنفسه في `~/phase0-spike/.secrets.env` باسم `CF_LIMITED_TOKEN`، ومعاه `CF_ACCOUNT_ID`.
- [ ] **Step 2:** `node probe.mjs install` · يعمل بـ `fetch` بس، من غير `cf`: مساحة KV، قاعدة D1 مؤقتة، رفع الخدمة، ميعاد كل 5 دقايق، وتشغيل العنوان. Expected: كل خطوة `ok`. لو صلاحية ناقصة، سجّل اسمها ورسالة Cloudflare. **ده إثبات إن التطبيق يقدر يركّب من غير Node.**
- [ ] **Step 3:** `node probe.mjs upload <ملف 75 ميجا من Task 3>` · أجزاء 20 ميجا، بمفتاح مزامنة عشوائي. من غير المفتاح: 403.
- [ ] **Step 4:** `node probe.mjs check` · Expected:
  - الملف كامل: 200، `Content-Length` صح، `Content-Type: video/mp4`، وSHA-256 مطابق.
  - `HEAD`: نفس الـ headers.
  - `Range` جوه جزء، وعلى حدود جزئين، ومن آخر الملف: 206 والبايتات صح. نطاق غلط: 416.
  - الرابط فيه رقم عشوائي طويل. رقم غلط: 404. و`/robots.txt` مايمنعش حد، لأن فيسبوك بيرفض المواقع اللي بتمنعه.
  - 10 مرات تحميل كامل: صفر أخطاء، ووقت المعالجة من سجل Cloudflare أقل من 10 مللي ثانية.
- [ ] **Step 5:** `node probe.mjs clear` يمسح الفيديو · Expected: الرابط 404 في خلال دقيقتين. سجّل الوقت الفعلي.
- [ ] **Step 6: النتيجة** في M0-results: كل فحص ورقمه. والقرار:

| النتيجة | الخطوة |
|---|---|
| كله نجح | القرار 1 يكمل لـ M0 Task 5، ونضيف له تجربة قبول إنستجرام وفيسبوك للرابط |
| المعالجة عدّت 10 مللي ثانية | نجرب R2 مرة واحدة (10 جيجا مجانًا). محتاج تفعيل من إسلام، وممكن يطلب كارت |
| الاتنين فشلوا | النشر يرجع للجهاز، ونعرض على إسلام بدايل الرابط المؤقت |

- [ ] **Step 7:** سؤال شروط الخطة المجانية يتكتب في ROADMAP «يتأكد قبل M4»، ونص سؤال جاهز لدعم Cloudflare. إسلام يبعته لو حب.
- [ ] **Step 8:** التنضيف بعد موافقة إسلام: الخدمة والمساحة والقاعدة اللي اسمهم `phase0-video` بس، وإسلام يلغي التوكن. Commit: `docs: record the Cloudflare video test`

---

## التحقق الأخير

- [ ] كل الاختبارات debug وrelease، على الجهاز وعلى GitHub. `check-private-data.sh` نضيف.
- [ ] في نسخة العينات، **بالكيبورد بس**: افتح الريلز، افتح ريل، اكتب كابشن، اختار ميعاد بالأسهم، وافق، «عدّل»، وارجع. ومن قايمة الاختيار: ضيف ريل جديد بفيديو.
- [ ] لقطات فاتح وداكن لعلامة التركيز على خانة وزرار ويوم.
- [ ] مراجعة مستقلة للـ branch كله.
- [ ] **إسلام:** 5 دقايق بـ VoiceOver (Command + F5) على «ريل جديد» والمراجعة. أنا أقدر أفحص الأسماء والترتيب، بس مش هقدر أسمع النطق العربي.
