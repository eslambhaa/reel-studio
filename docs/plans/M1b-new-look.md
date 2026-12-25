# M1b: الشكل الجديد

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** التطبيق الحالي يفتح بالشكل الجديد: شريط جانبي بأيقونات مدوّرة، 4 ثيمات، وصفحة إعدادات.

**Architecture:** قيم الألوان في `shared/design/tokens.json` عشان الويندوز يستخدمها، ونسخة Swift منها في `ReelStudioCore` باختبار يثبت إنهم متطابقين. الثيم والوضع بيوصلوا للشاشات عن طريق الـ environment. البيانات وقواعد النشر مابتتلمسش.

**Tech Stack:** Swift 6، SwiftUI، AppKit، Swift Testing. **صفر مكتبات خارجية.** أيقونات Huge Icons ملفات SVG (رخصة MIT).

**Spec:** [DESIGN-SYSTEM.md](../DESIGN-SYSTEM.md)، والمرجع البصري [prototype.html](../design/prototype.html).

## Global Constraints

- قيود [M1](M1-mac-foundation.md#global-constraints) سارية، ما عدا مطابقة Figma: المرجع بقى `prototype.html`.
- كل لون أو مقاس من `DESIGN-SYSTEM.md`. مفيش رقم لون مكتوب جوه شاشة.
- اللي مش شغال مايظهرش: مفيش «قريبًا»، ومفيش «بحث» أو «الردود» أو «التحليلات» في الشريط لحد ما يشتغلوا.
- الثيم الافتراضي: ورقي. الوضع الافتراضي: زي الماك.
- الشغل على branch اسمه `m1b-new-look`.

## Review Focus

- أزرار النافذة بتبقى شمال أو يمين حسب لغة الماك: ماتغطيش الشريط ولا «ريل جديد» في الحالتين (Task 3).
- قيمة ثيم مش معروفة متسجلة (نسخة أحدث اتشالت): يرجع ورقي من غير كراش (Task 1).
- تغيير الثيم والتطبيق مفتوح: كل الشاشة تتغير فورًا، من غير حتة قديمة (Task 1 و4).
- أيقونة ناقصة من التطبيق المبني: البناء يفشل، مش مربع فاضي عند العميل (Task 2).
- النافذة في أصغر مقاس (1000×680): «الإعدادات» تفضل ظاهرة في الشريط (Task 3).

`Core` = `mac/Sources/ReelStudioCore`، و`App` = `mac/Sources/ReelStudio`.

---

### Task 1: الألوان والثيمات

**Files:** Create: `shared/design/tokens.json`, `App/Style.swift` · Modify: `Core/Palette.swift`, `App/Theme.swift` (الخط بس)، `App/Shell/RootView.swift`, `PaletteTests.swift`، وكل شاشة بتستخدم `Color(.token)`

**Interfaces — Produces:**
- `enum AppTheme: String, CaseIterable, Sendable { case paper, grey, mint, rose }`
- `enum ColorToken: String, CaseIterable, Sendable { case ground, rail, card, fill, fg, muted, border, info, infoInk, warn, warnInk, good, goodInk, bad, badInk }`، و`func value(dark: Bool, theme: AppTheme) -> RGBA`
- `struct TokenStyle: ShapeStyle` بـ `resolve(in:)` من `\.colorScheme` و`\.appTheme`، ويتكتب `.token(.fg)`
- `EnvironmentValues.appTheme`
- `@AppStorage("theme")` و`@AppStorage("appearance")` في `RootView`
- `extension View { func card(_ fill: ColorToken = .card, radius: CGFloat = 22) -> some View }`

- [ ] **Step 1: اختبارات تفشل:**

```swift
@Test func swiftMatchesTheSharedTokens() throws   // كل ثيم × وضع × token، من tokens.json، والأعداد متساوية
@Test(arguments: AppTheme.allCases, [false, true]) func textIsReadable(theme: AppTheme, dark: Bool) {
  // fg وmuted على ground, rail, card, fill >= 4.5 · card على fg >= 4.5 · كل Ink على خلفيته >= 4.5
}
@Test func anUnknownThemeIsPaper() { #expect(AppTheme(stored: "neon") == .paper) }
```

- [ ] **Step 2:** Run: `cd mac && swift test --filter Palette` · Expected: FAIL، `AppTheme` مش موجود.
- [ ] **Step 3:** اكتب `tokens.json` من جداول `DESIGN-SYSTEM.md`، ونفّذ. بدّل كل `Color(.x)` بـ `.token(.x)`: `surface→ground`, `sheet/strong→card`, `warm→fill`, `fg2→muted`, `accent→fg`, `xBg→x`, `xFg→xInk`.
- [ ] **Step 4:** `swift test` · Expected: PASS. Commit: `Add four themes from shared colour tokens`

---

### Task 2: الأيقونات

**Files:** Create: `App/Resources/Icons/*.svg` و`LICENSE.txt`, `App/Icon.swift`, `mac/Tests/ReelStudioTests/IconTests.swift` · Modify: `mac/scripts/build-app.sh`, `App/Shell/Pieces.swift`

**Interfaces — Produces:** `enum Icon: String, CaseIterable { case add, alert, bell, calendar, check, clock, close, edit, eye, folder, home, image, info, link, lock, look, play, settings, trash, upload }`، و`struct IconView: View { init(_ icon: Icon, size: CGFloat = 24) }`

الرسمة من الـ SVG بتتحمل بـ `NSImage(contentsOf:)` و`isTemplate = true`، فبتاخد لون الكلام. (اتجربت على الجهاز وبترسم.) `IconView` مخفية عن VoiceOver؛ الاسم بييجي من الزرار نفسه.

- [ ] **Step 1: اختبارات تفشل:** `everyIconHasAFileAndEveryFileAnIcon`، `everyIconDrawsSomething` (تترسم 48×48، وعدد النقط الملونة أكبر من صفر وأقل من نص المربع)، `theLicenceIsIncluded`.
- [ ] **Step 2:** نزّل الـ20 ملف من `@hugeicons/core-free-icons` 4.5.1 عن طريق `api.iconify.design/hugeicons`، ومعاهم نص الرخصة. `build-app.sh` ينسخ الفولدر ويفشل لو عدد الملفات أقل من عدد الـ cases.
- [ ] **Step 3:** بدّل كل `systemName`/`systemImage`. Run: `grep -rn "systemName\|systemImage" mac/Sources` · Expected: مفيش نتايج.
- [ ] **Step 4:** `swift test` و`./mac/scripts/build-app.sh` · Expected: PASS، وBuilt. Commit: `Use one rounded icon set`

---

### Task 3: الشريط والرئيسية والريلز

**Files:** Create: `App/Shell/Rail.swift`, `App/Reels/ReelsView.swift` · Delete: `App/Shell/Sidebar.swift`, `App/Shell/TopBar.swift` · Modify: `RootView`, `AppModel` (`Screen`)، `Home/*`, `Core/HomeSummary.swift` والاختبارات

**Interfaces — Produces:**
- `enum Screen: CaseIterable { case home, reels, settings }`
- `HomeSummary.week(now: Date, calendar: Calendar) -> [Day]`، و`struct Day: Identifiable { let date: Date; let items: [Item] }`: 7 أيام أولهم النهارده، من `upcoming` بس
- `struct PageHeader<Actions: View>: View`، `PrimaryButton`, `QuietButton`, `Card(title:icon:)`
- `Rail.topInset(titlebar: NSUserInterfaceLayoutDirection) -> CGFloat`، و`PageHeader.topInset(titlebar:)`

- [ ] **Step 1: اختبارات تفشل:** `weekStartsTodayAndHasSevenDays`، `aPostNearMidnightLandsOnItsOwnDay` (توقيت القاهرة، 23:59 و00:01)، `daylightSavingDoesNotSkipADay` (آخر جمعة في أبريل 2027، القاهرة)، `windowButtonsNeverCoverContent` (الناحية اللي فيها الأزرار inset بتاعها >= 36، والتانية >= 12)، `onlyWorkingScreensAreShown`.
- [ ] **Step 2:** نفّذ زي `prototype.html`. الشاشات: الرئيسية (اللي جاي، محتاجك، الـ7 أيام)، والريلز شبكة أغلفة (لون واحد هادي لحد الأغلفة الحقيقية في M2). «ريل جديد» يظهر في M2. `⌘1` و`⌘2` و`⌘,`.
- [ ] **Step 3:** حالات الخطأ والتحميل والفاضي وتنبيه الصفوف اللي ماتقريتش تفضل شغالة بالشكل الجديد.
- [ ] **Step 4:** `swift test` · Expected: PASS. Commit: `Replace the sidebar with a floating rail`

---

### Task 4: الإعدادات

**Files:** Create: `App/Settings/SettingsView.swift`, `mac/Tests/ReelStudioTests/SettingsTests.swift`

اللي شغال دلوقتي بس، 3 كروت: **المظهر** (4 ثيمات، وفاتح/داكن/زي الماك)، **بياناتك** (افتح الفولدر)، **عن التطبيق** (رقم النسخة، ورخص الخط والأيقونات).

| الكارت | بيظهر في |
|---|---|
| الريل الجديد (المنصات والمتابعين بس) | M2 |
| الحسابات | M3 وM4 |
| التنبيهات، والفتح مع تشغيل الماك | M4 |
| أول يوم في الأسبوع | مع التقويم، لو اتعمل |
| نسخة احتياطية، التحديثات، الترخيص، المساعدة | M7 |

- [ ] **Step 1: اختبارات تفشل:** `themeAndModeSurviveReopening` (بـ `UserDefaults` مؤقتة)، `licencesOpenFromTheApp` (الملفين موجودين ومش فاضيين).
- [ ] **Step 2:** نفّذ. كروت الثيم `Button` بـ `.isSelected`، واسمها مقروء.
- [ ] **Step 3:** `swift test` · Expected: PASS. Commit: `Add settings with themes`

---

### Task 5: المطابقة

- [ ] **Step 1:** `ScreenshotTests` تصوّر: الرئيسية في الـ4 ثيمات فاتح وداكن. والريلز والإعدادات والفاضي والخطأ بالورقي، فاتح وداكن. وواحدة بمقاس 1000×680.
- [ ] **Step 2:** قارنها بـ `prototype.html` جنب بعض، وصلّح الفروق. حدّث `docs/screens/` و`README.md`، و`mac/VERSION` ← `0.1.1`.
- [ ] **Step 3:** في التطبيق المبني: غيّر الثيم، اقفل وافتح، والثيم موجود. جرّب بالكيبورد بس.
- [ ] **Step 4:** Commit: `Update the screenshots for the new look`

## قبول M1b

- [ ] كل الاختبارات ناجحة على الجهاز (debug وrelease) وGitHub.
- [ ] الصور مطابقة لـ `prototype.html`، ما عدا اللي لسه مش شغال.
- [ ] تغيير الثيم اتجرب في التطبيق نفسه.
- [ ] مراجعة مستقلة من غير ملاحظة مهمة مفتوحة، وفحص البيانات الخاصة أخضر.
