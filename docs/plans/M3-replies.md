# M3 الردود: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** العميل يكتب كلمة ورابط، وخدمة على حسابه في Cloudflare ترد على الكومنتات وتبعت الملف، والتطبيق يركّبها ويعرض حالتها وسجلها.

**Architecture:** `worker/worker.js` ملف واحد من غير مكتبات، والتطبيق يرفعه زي ما هو بـ Cloudflare API. القواعد كلها صف JSON واحد. توكن إنستجرام متشفر في قاعدة بيانات العميل. التطبيق يكلم الخدمة بمفتاح مزامنة عشوائي.

**Tech Stack:** JavaScript على Cloudflare Workers وD1، اختبارات `node --test` بـ `node:sqlite`، وSwift 6 من غير مكتبات خارجية.

**Spec:** [DESIGN.md](../DESIGN.md) أقسام 4 لـ 7، و[ROADMAP.md](ROADMAP.md) قسم M3.

## Global Constraints

- مفيش اتصال حقيقي بـ Meta أو Cloudflare من الاختبارات. كل الردود متقلدة.
- مفيش مفتاح في ملف أو سجل أو رسالة خطأ أو رابط. المفاتيح في Keychain بس، وتوكن Cloudflare يتمسح بعد التركيب.
- مفيش كود خاص بإسلام: لا يوتيوب، ولا استوري، ولا ManyChat، ولا روابط Drive بس.
- الرد مرة واحدة: أي إرسال نتيجته مش مؤكدة مايتكررش.
- الرابط مايوصلش لغير المتابع لو الشرط شغال، حتى لو فحص المتابعة فشل.
- الخطة المجانية: 10ms معالجة، 50 طلب خارجي، و50 استعلام D1 في التشغيلة.
- كلام الشاشات عربي بسيط، من غير «token» أو «webhook» بره خطوات الربط، ومن غير إيموجي.
- الاختبارات اللي بتضغط فيديو على GitHub بس. محليًا: بناء، واختبارات الخدمة، و`--filter` لاختبارات من غير فيديو.

## Review Focus

- ريل واحد فيه رابط أو كلمة غلط يوقف مزامنة كل الريلز (Task 2: نفس الحدود في الناحيتين).
- الإشعار والفحص يوصلوا لنفس الكومنت في نفس اللحظة: رسالة واحدة (Task 1).
- العميل يقفل كل الردود: القايمة الفاضية توصل وتوقفها فعلًا (Task 1 و4).
- إعادة التركيب: السجل والقواعد والربط مايتمسحوش (Task 3).
- التركيب وقف في النص: «حاول تاني» يكمل من غير نسخ مكررة (Task 3).

## الملفات

| الملف | وظيفته |
|---|---|
| `worker/worker.js` | الخدمة: الإشعارات، الفحص، المزامنة، الحالة، والسجل |
| `worker/test/` | الاختبارات، وD1 متقلدة على `node:sqlite` |
| `shared/cases/replies.json` | الحدود وحالات القواعد، للخدمة والتطبيقين |
| `mac/Sources/ReelStudioCore/ReplyRules.swift` | القواعد والنصوص، وبناء المزامنة |
| `mac/Sources/ReelStudioCore/Cloudflare.swift` | التركيب |
| `mac/Sources/ReelStudioCore/ReplyService.swift` | الكلام مع الخدمة |
| `mac/Sources/ReelStudio/Replies/` | صفحة الردود |

---

### Task 1: خدمة الردود

**Interfaces — Produces:**
- `GET|POST /webhook`، `GET /privacy`، والباقي بـ header اسمه `x-sync-key`:
- `PUT /rules` بجسم `{texts, reels}`. الرد `{ok, reels: <count>}` أو 400 بـ `{ok: false, error, reel}`.
- `PUT /connection` بجسم `{host, userId, token, appSecret, appId}`. بيتأكد من إنستجرام قبل الحفظ. `DELETE /connection` يمسحه.
- `GET /status`: `{ok, version, connected, username, lastCheck, lastReply, problem, reels}`. قيم `problem`: ‏`null`، `"expired"`، `"unreachable"`.
- `GET /log?after=<id>`: ‏`{ok, rows: [{id, reel, username, text, result, at}]}` لحد 200.
- `GET /media`: آخر 50 ريل على الحساب `{id, caption, permalink, at}`.
- `texts`: ‏`{publicReplies: [..5], opening, openingButton, gate, gateButton, final, finalButton}`. قايمة فاضية يعني من غير رد عام.
- `reels[]`: ‏`{id: UUID, keyword, link, followersOnly, since: ISO, mediaIds: [..]}`. الريل المقفول مايتبعتش.
- `result`: ‏`sent`, `asked_to_follow`, `file_sent`, `failed`.
- bindings: ‏`DB`, `SYNC_KEY`, `TOKEN_KEY` (32 بايت hex), `VERIFY_TOKEN`.

- [ ] **Step 1: اختبارات تفشل** في `worker/test/worker.test.js`، بأسماء:
  - `rejects a wrong sync key, a bad signature, and a webhook before anyone connected`
  - `answers a matching comment once, publicly and privately` (إشعارين مع بعض ← رسالة واحدة)
  - `an uncertain send is logged as failed and never repeated`
  - `keeps the link from people who do not follow, even when the check itself fails`
  - `ignores its own comments, other words, unknown reels and comments from before the rule`
  - `an empty list of reels stops every reply`
  - `one bad reel is named and nothing is replaced`
  - `the sweep finds what the webhook missed, ten at a time, and carries on next minute`
  - `the token is never stored or returned as plain text`
  - `a refused token is reported as expired in the status`
  - `renews a token after a week and keeps the old one when that fails`
- [ ] **Step 2:** `node --test worker/test/` · Expected: FAIL، الملف مش موجود.
- [ ] **Step 3: التنفيذ.** الحجز `INSERT OR IGNORE` قبل الإرسال. `cron` كل دقيقة، والفحص كل 5 دقايق أو لو فيه باقي. 10 كومنتات في التشغيلة. التوكن AES-GCM بـ `TOKEN_KEY` وIV عشوائي. التجديد كل 7 أيام: `ig_refresh_token` لـ `graph.instagram.com`، و`fb_exchange_token` لـ `graph.facebook.com`.
- [ ] **Step 4:** نفس الأمر · Expected: PASS. و`.github/workflows/worker.yml` يشغّله لما `worker/` أو `shared/` يتغيروا.
- [ ] **Step 5: Commit**

### Task 2: القواعد في التطبيق

**Interfaces — Produces:**
- `ReelProblem.keywordTooLong` (أكتر من 50 حرف)، و`ReplyLink.parse` يحوّل `http` لـ `https` ويرفض أطول من 1000.
- `struct ReplyTexts: Codable, Equatable, Sendable` بقيم افتراضية من غير إيموجي، و`problems: [ReplyTextProblem]`.
- `struct ReplyRule: Identifiable, Equatable, Sendable` ‏`{id: UUID, title: String, keyword: String, link: URL, followersOnly: Bool, isOn: Bool, since: Date, mediaIDs: [String]}`
- `struct RulesPayload: Codable` = جسم `PUT /rules`.
- `ReelStore`: ‏`replyRules() -> [ReplyRule]`، ‏`setReplies(_ on: Bool, for: UUID)`، ‏`saveOldPost(_ rule: ReplyRule)`، ‏`deleteOldPost(_ id: UUID)`، ‏`setting(_:) / setSetting(_:_:)`.
- Schema 3: ‏`reels.replies_on`، جدول `old_posts`، وجدول `settings`.

- [ ] **Step 1: اختبارات تفشل:** `ReplyRulesTests` (حالات `shared/cases/replies.json`، والخدمة بتقرا نفس الملف)، `ReelStoreTests.upgradesAVersion2File`، و`ReelStoreTests.turningRepliesOffKeepsTheApproval`.
- [ ] **Step 2:** `swift test --filter "ReplyRules|ReelStore"` · Expected: FAIL.
- [ ] **Step 3: التنفيذ** · **Step 4:** Expected: PASS · **Step 5: Commit**

### Task 3: التركيب على Cloudflare

**Interfaces — Produces:**
- `typealias HTTP = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)`
- `struct Cloudflare { init(token: String, http: @escaping HTTP); func install(script: Data, keys: ServiceKeys) async throws -> URL }`
- `struct ServiceKeys: Codable { sync, token, verify }`، عشوائية 32 بايت، بتتعمل مرة وتتحفظ في Keychain **قبل** التركيب.
- `enum InstallError: Error { case badToken, missingPermission, noAccount, severalAccounts, offline, refused }`

الخطوات: الحساب ← D1 باسم `reel-studio` لو مش موجودة ← عنوان `workers.dev` لو مش موجود ← الملف والمفاتيح ← الجدول الزمني ← تشغيل العنوان ← `GET /status` لحد ما ترد.

- [ ] **Step 1: اختبارات تفشل** في `CloudflareTests`: تركيب من الصفر بالترتيب، إعادة تركيب ماتعملش قاعدة تانية، وقوف في النص وتكملة، توكن غلط، صلاحية ناقصة، والتوكن مايظهرش في أي خطأ.
- [ ] **Step 2–4:** `swift test --filter Cloudflare` · FAIL ثم PASS. `build-app.sh` ينسخ `worker/worker.js`، ويفشل لو ناقص.
- [ ] **Step 5: Commit**

### Task 4: المزامنة والحالة

**Interfaces — Produces:**
- `struct ReplyService { init(url:syncKey:http:); push(_:), status(), log(after:), media(), connect(_:), disconnect() }`
- `@Observable final class Replies` في التطبيق: `state: .notInstalled | .notConnected | .working(ReplyStatus) | .stopped(ReplyProblem)`، ‏`refresh()`، ‏`install(token:)`، ‏`connect(_:)`.

المزامنة تتبعت لما القواعد تختلف عن آخر نسخة الخدمة أكدتها. السجل يتحفظ على الجهاز بآخر رقم.

- [ ] **Step 1: اختبارات تفشل** في `RepliesTests`: مزامنة مرة واحدة لنفس القواعد، قفل آخر ريل يبعت قايمة فاضية، فشل المزامنة يعيد في المرة الجاية ومايقولش «شغالة»، والسجل مايتكررش.
- [ ] **Step 2–4:** `swift test --filter Replies` · FAIL ثم PASS · **Step 5: Commit**

### Task 5: الشاشات

- صفحة «الردود» في الشريط: الحالة، القواعد بمفتاح لكل واحدة، نصوص الرد، رد لريل قديم، والسجل.
- كارت «الحسابات» في الإعدادات: خدمة الردود وإنستجرام، بخانات مخفية للمفاتيح.
- الرئيسية: سطر حالة الردود لو فيه قاعدة واحدة على الأقل، ومعاه زر الحل.
- من غير ربط تظهر الحقيقة: «الردود لسه مش شغالة»، ومفيش بيانات متقلدة.

- [ ] **Step 1: اختبارات تفشل:** `RepliesViewTests` لكل حالة وكلامها وزر الحل، وأيقونات جديدة في `IconTests`.
- [ ] **Step 2–4:** بناء، ثم الاختبارات على GitHub، وصور الشاشات من هناك.
- [ ] **Step 5: Commit**

---

## قبل المراجعة النهائية

- [ ] `node --test worker/test/` · Expected: كله ناجح.
- [ ] الخدمة تشتغل في بيئة Cloudflare المحلية (`workerd`): مزامنة، حالة، وإشعار موقّع · Expected: نفس نتايج الاختبارات.
- [ ] فحص الماك على GitHub · Expected: كله ناجح.
- [ ] `./scripts/check-private-data.sh` · Expected: `No private data found`.
- [ ] مراجعة مستقلة، ثم PR مسودة.
