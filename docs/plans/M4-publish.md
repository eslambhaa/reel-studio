# M4 النشر: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** الريل المتوافق عليه ينزل على إنستجرام وفيسبوك في ميعاده أو فورًا والجهاز مقفول، ومرة واحدة بس. وتيك توك يتجهّز والعميل ينزّله.

**Architecture:** التطبيق يحوّل الفيديو ويرفعه أجزاء 2 ميجا على Workers KV عند العميل، ويسلّم المنشور للخدمة. الخدمة وحدها اللي بتنشر، والتطبيق ياخد منها النتيجة. كل تسليم ليه رقم (وقت الموافقة)، والرقم الأقدم مايكسبش أبدًا.

**Tech Stack:** نفس M3، ومعاه Workers KV. `VideoConverter` من M2b.

**Spec:** [ROADMAP.md](ROADMAP.md) قسم M4 والقرار 1، و[M0-results.md](M0-results.md) (تقديم الفيديو).

## Global Constraints

- مفيش نشر حقيقي من الاختبارات. أي نشر عام محتاج «انشر» من إسلام قبله.
- **مرة واحدة:** إرسال النشر النهائي مابيتكررش تلقائيًا أبدًا. لو الرد ضاع، الحالة «راجعه بنفسك».
- **مفيش كلمة «مجدول»** قبل ما الخدمة تأكد إنها استلمت.
- **الجهاز مايحكمش على منشور متسلّم:** لا «فات ميعاده» ولا «منشور» غير من الخدمة.
- أي تغيير أو مسح أو إلغاء لريل متسلّم يستنى تأكيد الإلغاء من الخدمة الأول. من غير نت: مايتغيرش، ويتقال ليه.
- المنشور اللي فات ميعاده بأكتر من ساعتين مايتنشرش.
- عنوان الفيديو عشوائي (128 بت)، والملف يتمسح بعد النشر أو الإلغاء.
- مساحة KV المجانية 1 جيجا، و1000 كتابة في اليوم.

## Review Focus

- رد التسليم ضاع والخدمة استلمت: التطبيق مايعلّمش الريل «فات»، ومايسلّمهوش مرتين (Task 1 و2).
- طلب تسليم متأخر يوصل بعد الإلغاء: يترفض (Task 1).
- الإلغاء والنشر في نفس الثانية: واحد بس يكسب، والتطبيق يعرف مين (Task 1).
- الخدمة وقفت في نص النشر: «راجعه بنفسك» مش إعادة (Task 1).
- الجهاز اتقفل في نص الرفع: يكمل من آخر جزء (Task 3).

---

### Task 1: النشر في الخدمة

**Interfaces — Produces** (كلها بـ `x-sync-key` ما عدا الملف نفسه):
- `PUT /files/<hex32>/<n>`: جزء. `PUT /files/<hex32>/meta` بجسم `{size, piece, type: "video/mp4"|"image/jpeg"}`. header ‏`x-until` بالثواني. `DELETE /files/<hex32>`.
- `GET|HEAD /v/<hex32>.<mp4|jpg>` عام، وبيدعم Range.
- `PUT /posts/<uuid>` ‏`{reel, platform, attempt, due, caption, video, cover}` ← ‏`{ok, state}`، أو 409 ‏`{state, attempt}`.
- `DELETE /posts/<uuid>?attempt=<n>` ← ‏`{ok}`، أو 409 لو بدأ ينزل.
- `GET /posts` ← ‏`{ok, posts: [{id, attempt, state, externalId, url, error, publishedAt}]}`.
- `PUT /facebook` ‏`{token, pageId}` و`DELETE /facebook`. و`/status` يزيد ‏`facebook: <اسم الصفحة>|null`.
- `state`: ‏`waiting`, `preparing`, `ready`, `publishing`, `published`, `failed`, `unknown`, `missed`, `cancelled`.

**القواعد:**
- `attempt` أقل من المحفوظ ← 409. مساوي والحالة `waiting` ← ‏ok من غير تغيير. أكبر ← يستبدل، إلا لو الحالة `publishing` أو `published` أو `unknown`.
- الإلغاء `UPDATE … WHERE state IN ('waiting','preparing','ready')`، ولو الصف مش موجود يتكتب `cancelled` بنفس الرقم.
- التجهيز يبدأ قبل الميعاد بـ 30 دقيقة، ويتعاد لحد 3 مرات لأنه مش نشر.
- `ready ← publishing` بـ `UPDATE … WHERE state = 'ready'` قبل الطلب الأخير. رفض واضح ← `failed`. رد ضايع ← `unknown`.
- `unknown` على إنستجرام: لو `status_code` بقى `PUBLISHED` ← `published`. لو فضل `FINISHED` بعد 5 دقايق ← `failed`.
- بعد نشر إنستجرام، رقم المنشور يدخل في قواعد الرد لنفس الريل، و`PUT /rules` يحافظ عليه.

- [ ] **Step 1: اختبارات تفشل** في `worker/test/posts.test.js`: كل قاعدة فوق باختبار، ومعاها `two runs at once publish once`، ‏`a run that died while publishing is never repeated`، ‏`serves any part of the video`، ‏`the word starts working the moment the reel is out`.
- [ ] **Step 2:** `node --test` · FAIL · **Step 3:** تنفيذ · **Step 4:** PASS، وتجربة `workerd` · **Step 5: Commit**

### Task 2: حالة المنشور في التطبيق

**Interfaces — Produces:**
- Schema 4: ‏`posts.sent_at`, `posts.delivered_at`، وجدول `uploads`.
- `Post`: ‏`sentAt`, `deliveredAt`, `url`, `externalID`, `failure`, `publishedAt`، و`isHandedOver`.
- `StoreError.handedOver`: أي `save` أو `cancelApproval` أو `delete` أو `setReplies` لنص متسلّم.
- `ReelStore`: ‏`markSent(_:at:)`, `absorb(_ remote: [RemotePost], at:)`, `recalled(_ ids:)`, `approveNow(_:at:)`, `postedByHand(_:at:)`.
- حدث `postByHand` في `shared/cases/post-status.json`، لتيك توك بس.

- [ ] **Steps 1–5:** اختبارات تفشل، تنفيذ، PASS، commit. منها: `aHandedOverPostNeverExpiresHere`، ‏`aLostAnswerDoesNotMakeItMissed`، ‏`whatTheServiceDidIsTaken` (كل حالة)، ‏`anOlderAnswerIsIgnored`، ‏`nothingChangesAHandedOverReel`.

### Task 3: التحويل والرفع والتسليم

**Interfaces — Produces:** ‏`@Observable final class Publisher`: ‏`step(in:)` كل دقيقة، ‏`progress(of:)`، ‏`recall(_:in:)`، ‏`connectFacebook(_:)`.

- [ ] **Steps 1–5:** اختبارات بـ `FakeHTTP` ومحوّل متقلد: التسليم بعد آخر جزء بس، التكملة بعد القفل، مرة واحدة لإنستجرام وفيسبوك من نفس الملف، المساحة المليانة، وإلغاء من غير نت.

### Task 4: الشاشات

- الريل: «بيتسلّم 40%»، «مجدول»، «بينزل دلوقتي»، «منشور» بالرابط، والسبب لو فشل. وزرار «انشر دلوقتي» بتأكيد، وزرار «نزّلته» لتيك توك.
- سطر «النشر لسه مش شغال» يتشال.
- الحسابات: فيسبوك.
- ريل متوافق عليه من غير ربط: «مستني تربط الحسابات»، ومعاه الزر.

- [ ] **Steps 1–5:** اختبارات الكلام والحالات، بناء، صور من GitHub.

---

## قبل المراجعة النهائية

- [ ] كل اختبارات الخدمة والتطبيق ناجحة · الخدمة في `workerd` · فحص البيانات الخاصة.
- [ ] مراجعة مستقلة، ثم PR مسودة فوق M3.

**يوتيوب** في خطة لوحدها بعد M4، لأنه بيترفع من الجهاز وبيتجدول عند يوتيوب نفسه.
