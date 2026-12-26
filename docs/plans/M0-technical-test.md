# خطة الاختبار التقني (مرحلة 0-أ)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** نعرف إذا كان صانع محتوى عادي يقدر يشغّل النشر والردود بمفاتيحه، من غير توثيق نشاط ولا مراجعة تطبيق.

**Architecture:** نسخة مؤقتة من خدمة الردود على حساب Cloudflare جديد، متوصلة بتطبيق Meta جديد. سكربت واحد صغير يبعت القواعد ويجرب النشر والتوكنات. كل ده تجربة تترمي بعد كتابة النتيجة، ومابتتنقلش للمنتج.

**Tech Stack:** Node 22+، `cf` CLI، Meta Graph API v27.0، ffmpeg وcloudflared المتسطبين، و`tools/publish_youtube.py` الموجود.

**Spec:** [2026-12-24-desktop-product-design.md](../DESIGN.md)، قسم 9 «مرحلة 0» جزء أ. جزء ب (المتابعين) ليه خطة بعد نجاح إنستجرام.

## Global Constraints

- الشغل كله في `~/phase0-spike/`، بره الـ repo. مفيش تعديل على أداة إسلام أو خدمة الردود الشغالة.
- أوامر Cloudflare كلها بـ `--profile phase0`. اسم الخدمة وقاعدة البيانات `phase0-replies`، ومش `ig-comment-replies` أبدًا.
- ممنوع استيراد كود `publisher/src` في السكربت: بيقرا `.env` الحقيقي وممكن ينشر على حساب إسلام الأساسي.
- إسلام بس اللي يعمل الحسابات، ويوافق على الشروط، ويكتب الباسوردات والمفاتيح. المفاتيح في `~/phase0-spike/.secrets.env` بصلاحية `600`، ومش في الشات أو النتائج.
- حساب إنستجرام وصفحة فيسبوك وقناة يوتيوب للتجربة، مش الأساسيين. حساب إنستجرام عام وBusiness أو Creator.
- تطبيق Meta جديد، غير مربوط بنشاط موثق. مانقدمش توثيق ولا App Review أثناء التجربة.
- حساب المعلّق **مالوش أي دور** على التطبيق.
- أي نشر عام محتاج «انشر» من إسلام قبله مباشرة.

## Review Focus

- كومنت واحد يوصل من الإشعار والفحص مع بعض: رسالة واحدة بس (Task 4).
- المعلّق مش متابع: مايوصلوش الرابط لحد ما يتابع (Task 3).
- توكن غلط أو منتهي: خطأ واضح من غير طباعة التوكن (Task 1).
- الفحص يبان ناجح لأن الإشعار هو اللي رد: كل مسار يتجرب والتاني مقفول (Task 3 و4).
- فيديو يوتيوب يتحول لخاص بعد الرفع: نراجعه بعد 24 ساعة وبعد 8 أيام (Task 6).

## الملفات

| الملف | وظيفته |
|---|---|
| `~/phase0-spike/worker/` | نسخة خدمة الردود من آخر commit |
| `~/phase0-spike/probe.mjs` | إرسال القواعد، تجربة النشر، وفحص التوكنات |
| `~/phase0-spike/.secrets.env` | مفاتيح التجربة |
| `~/phase0-spike/media/` | فيديوهات اختبار مولّدة |
| `docs/plans/M0-results.md` | النتائج، من غير مفاتيح أو أسماء حسابات |

---

### Task 1: خدمة الردود على Cloudflare جديد، والسكربت

**Files:**
- Create: `~/phase0-spike/worker/`, `~/phase0-spike/probe.mjs`, `~/phase0-spike/.secrets.env`
- Create: `docs/plans/M0-results.md`

**Interfaces:**
- Produces: `WORKER_URL` فيه `/webhook` و`/privacy` و`/sync` و`/log`، وأوامر `node probe.mjs <selfcheck|token|sync|publish-ig|publish-fb|renew-ig|renew-meta>`.

- [ ] **Step 1 (إسلام):** يعمل حساب Cloudflare مجاني جديد.
- [ ] **Step 2: النسخ**

```bash
mkdir -p ~/phase0-spike/media && git -C "$HOME/Motion Reel Studio/publisher" archive HEAD worker | tar -x -C ~/phase0-spike && cd ~/phase0-spike/worker && npm ci
```

- [ ] **Step 3: تعديل النسخة بس**
  - `cloudflare.config.ts`: الاسمين `phase0-replies`، و`triggers: []`، وشيل أسرار `YT_*` ومفيش `domains`.
  - `src/index.ts`: شيل نداء `pollYoutube()` من `scheduled`، وضيف `GET /privacy` بصفحة HTML عربي ثابتة: مين صاحب الأداة، البيانات المستخدمة (اسم المستخدم ونص الكومنت)، وإيميل للحذف. Meta ممكن تطلب الرابط ده.
- [ ] **Step 4: المفاتيح.** `.secrets.env` بصلاحية `600` وفيه: `IG_TOKEN`, `IG_USER_ID`, `APP_SECRET`, `VERIFY_TOKEN`, `SYNC_KEY`, `APP_ID`, `FB_PAGE_ID`, `WORKER_URL`, `TEST_LINK`. قيم `VERIFY_TOKEN` و`SYNC_KEY` من `openssl rand -hex 32`، ومفاتيح Meta تبدأ بقيمة `pending`.
- [ ] **Step 5: السكربت.** ملف واحد من غير packages، يقرا `.secrets.env` فقط:
  - `redact(text: string): string` تشيل كل قيم المفاتيح من أي خطأ قبل طباعته.
  - `syncBody(mediaId: string, link: string, now: string): object` ترجع `media: [{key: mediaId, episode_id: 1}]` و`files: []` وقاعدة واحدة: `id: 1`، `enabled: true`، `created_at: now`، `trigger: "any"`، `episode_ids: []`، `keywords: ["تجربة"]`، رد عام، رسالة افتتاحية، `follow_gate: true`، و`link_mode: "custom"` بالرابط. النصوص من `DEFAULT_AUTOMATION` في `worker/src/index.ts`.
  - `token` يطبع من `debug_token`: `is_valid`, `type`, `scopes`, `expires_at`, `data_access_expires_at` بس.
  - `sync <mediaId>` يعمل `POST /sync` بـ header `x-sync-key`.
- [ ] **Step 6: اختبار السكربت.** `selfcheck` فيه:

```js
const b = syncBody('17900000000000000', 'https://example.com/file', '2026-12-24T00:00:00.000Z');
assert.equal(b.media[0].episode_id, 1);
assert.deepEqual(b.automations[0].keywords, ['تجربة']);
assert.equal(b.automations[0].follow_gate, true);
assert.ok(!redact(`bad ${secrets.SYNC_KEY}`).includes(secrets.SYNC_KEY));
```

Run: `node ~/phase0-spike/probe.mjs selfcheck` · Expected: `ok`

- [ ] **Step 7: الدخول والتركيب**

```bash
cd ~/phase0-spike/worker && npx cf auth create phase0
```

```bash
cd ~/phase0-spike/worker && npx cf auth whoami --profile phase0 && npx cf deploy --profile phase0 --dry-run --secrets-file ../.secrets.env
```

راجع إن الحساب هو الجديد والاسم `phase0-replies`، وبعدها نفس أمر `deploy` من غير `--dry-run`. اكتب الرابط في `WORKER_URL`.

- [ ] **Step 8: فحص الخدمة.** `/privacy` يرجع `200`. `/webhook` بـ `hub.verify_token` الصح يرجع قيمة `hub.challenge`، وبالغلط `403`. `/log` من غير مفتاح `403`.
- [ ] **Step 9: توكن محدود.** إسلام يعمل Cloudflare API token بصلاحية تعديل Workers وD1 بس. نعيد التركيب بيه عن طريق `CLOUDFLARE_API_TOKEN` من `read -s`. نسجل أقل صلاحيات نجحت، لأن التطبيق هيحتاجها.

---

### Task 2: تطبيق Meta يبقى Live من غير توثيق (بوابة إيقاف)

**Interfaces:**
- Consumes: `WORKER_URL/webhook` و`WORKER_URL/privacy` من Task 1.
- Produces: تطبيق Live، و`IG_TOKEN`, `IG_USER_ID`, `APP_SECRET`, `APP_ID`, `FB_PAGE_ID` في `.secrets.env`.

- [ ] **Step 1 (إسلام):** تطبيق جديد بـ use case «Manage messaging & content on Instagram»، بطريقة **Unified login** لأن الكود الحالي شغال عليها. نسجل كل شاشة ووقتها.
- [ ] **Step 2 (إسلام):** يربط حساب التجربة، ويولّد التوكن، ويحط المفاتيح في الملف. نعيد التركيب بأمر Task 1 Step 7.
- [ ] **Step 3:** `node probe.mjs token` · Expected: `is_valid: true`. سجل الصلاحيات وتاريخ الانتهاء.
- [ ] **Step 4 (إسلام):** يحط رابط الإشعارات و`VERIFY_TOKEN` في لوحة Meta، ويشترك في `comments` و`messages` و`messaging_postbacks`.
- [ ] **Step 5 (إسلام):** يحط رابط الخصوصية ويدوس Publish.
- [ ] **Step 6: النتيجة.** اكتب: Live ولا لأ، وأي حاجة Meta طلبتها حرفيًا.

**لو طلبت توثيق نشاط:** جرّب مرة واحدة بطريقة **Instagram Login**. لو طلبته برضو، **وقّف** Tasks 3-5 وروح Task 7. Task 6 مستقل ويكمل.

---

### Task 3: كومنت من حد غريب، بالإشعار بس

**Interfaces:**
- Consumes: خدمة Task 1 من غير فحص دوري (`triggers: []`)، وتطبيق Task 2.
- Produces: `MEDIA_ID` لريل تجربة منشور يدوي.

- [ ] **Step 1 (إسلام):** ينشر ريل تجربة من الموبايل. نجيب رقمه من `GET /{IG_USER_ID}/media`، وبعدها `node probe.mjs sync <MEDIA_ID>` · Expected: `ok: true` و`automations: 1`.
- [ ] **Step 2:** افتح السجل المباشر: `npx cf observability tail --worker phase0-replies --profile phase0`
- [ ] **Step 3:** حساب مالوش دور ومش متابع يكتب «تجربة». Expected خلال دقيقة: `webhook: sent`، رد عام، ورسالة واحدة.
- [ ] **Step 4:** يدوس الزر قبل المتابعة. Expected: `asked_to_follow` ومن غير رابط.
- [ ] **Step 5:** يتابع ويدوس تاني. Expected: `file_sent` وزر الرابط يفتح.
- [ ] **Step 6:** يكتب كومنت من غير الكلمة. Expected: `no_match` ومفيش رسالة.
- [ ] **Step 7:** سجل كل خطوة لوحدها: الإشعار، الرد العام، الرسالة، الزر، فحص المتابعة. لو مفيش إشعار، ده مش فشل نهائي: كمّل Task 4.

---

### Task 4: نفس الاختبار بالفحص كل 5 دقايق

- [ ] **Step 1:** في نسخة التجربة، رجّع `triggers: [{ type: "scheduled", schedule: "*/5 * * * *" }]` وركّب.
- [ ] **Step 2 (إسلام):** يلغي اشتراك `comments` ويسيب `messaging_postbacks`.
- [ ] **Step 3:** كومنت «تجربة» جديد من الحساب الغريب. Expected خلال 10 دقايق: `instagram sweep: sent` ورسالة واحدة. الأزرار تكمل زي Task 3.
- [ ] **Step 4:** يرجّع اشتراك `comments`، وكومنت جديد. استنى 11 دقيقة. Expected: رسالة واحدة بس، و`/log` فيه صف `sent` واحد للكومنت.
- [ ] **Step 5:** اقفل الماك واعمل كومنت. Expected: الرسالة توصل.

**لو الإشعار والفحص فشلوا الاتنين مع حد غريب: وقّف وروح Task 7.**

---

### Task 5: النشر والتوكنات

**Interfaces:**
- Consumes: `IG_TOKEN`, `IG_USER_ID`, `FB_PAGE_ID`.
- Produces: أقل عدد توكنات، وطريقة تجديد كل واحد.

- [ ] **Step 1:** ولّد `media/test.mp4` بـ ffmpeg من `testsrc2` وصوت `sine`: ‏1080×1920، 30fps، ‏60 ثانية، H.264 وAAC و`+faststart`.
- [ ] **Step 2:** `publish-ig <publicVideoUrl>` في السكربت: `POST /{IG_USER_ID}/media` بـ `media_type=REELS`، استنى `FINISHED`، ثم `media_publish`، واطبع الـ permalink.
- [ ] **Step 3:** `publish-fb <filePath>`: يجيب توكن الصفحة من `IG_TOKEN`، وبعدها `video_reels` بمراحل `start` ثم رفع الملف ثم `finish`. نفس خطوات `publishFacebookDirect` في `src/adapters/meta-direct.mjs`، من غير استيراده.
- [ ] **Step 4:** شغّل سيرفر على `127.0.0.1:8099` لفولدر `media` بس، وفوقه `cloudflared tunnel --url http://127.0.0.1:8099`. بعد «انشر»، شغّل `publish-ig`. Expected: ريل عام. اقفل الاتنين بعدها.
- [ ] **Step 5:** بعد «انشر»، شغّل `publish-fb media/test.mp4`. Expected: ريل عام على صفحة التجربة. لو توكن إنستجرام مايكفيش، سجل الصلاحية الناقصة وجرّب توكن منفصل.
- [ ] **Step 5ب (من M2b):** فيديو من محوّل التطبيق، من خدمة Cloudflare مؤقتة بأجزاء 2 ميجا، لإنستجرام وفيسبوك بعد «انشر». ومعاه: فيديو من غير صوت، فيديو موبايل HDR، وملف 250 ميجا. ده بيحسم القرار 1، وهل Meta تقبل الـ edit list اللي في بداية الصوت.
- [ ] **Step 6: التجديد الفعلي.** `renew-meta` ينادي `oauth/access_token` بـ `fb_exchange_token`. `renew-ig` ينادي `graph.instagram.com/refresh_access_token` بـ `ig_refresh_token`، لتوكن Instagram Login عمره أكتر من 24 ساعة. اكتب التوكن الجديد في الملف من غير طباعته.
- [ ] **Step 7:** بعد التجديد: `token` يرجع `is_valid: true`، وكومنت جديد يترد عليه بالتوكن الجديد بعد إعادة التركيب.

**القرار:** لو التوكن مالوش تجديد تلقائي وبيخلص، نسجل مدته. لو أقل من 60 يوم، المنتج هيحتاج إعادة ربط متكررة، وده يرجع لإسلام.

---

### Task 6: يوتيوب، 8 أيام (بالتوازي مع Task 2)

- [ ] **Step 1 (إسلام):** مشروع Google جديد، يفعّل YouTube Data API v3، يعمل OAuth من نوع Desktop، ويحوّل الحالة من **Testing لـ In production** من غير توثيق. يحط الملف في `~/phase0-spike/youtube/client_secret.json` بصلاحية `600`.
- [ ] **Step 2:** اعمل `~/phase0-spike/yt-project/final/youtube.txt` بعناوين `TITLE:` و`DESCRIPTION:` و`TAGS:` و`SETTINGS:` لفيديو تجربة.
- [ ] **Step 3:** بعد «انشر»، وبقناة التجربة:

```bash
MRS_YT_DIR="$HOME/phase0-spike/youtube" python3 "$HOME/Motion Reel Studio/tools/publish_youtube.py" "$HOME/phase0-spike/yt-project" --video "$HOME/phase0-spike/media/test.mp4" --public --confirm
```

- [ ] **Step 4:** افتح الرابط في نافذة خاصة فورًا، وبعد 24 ساعة. Expected: الفيديو ظاهر من غير تسجيل دخول.
- [ ] **Step 5:** في اليوم الثامن، راجع الفيديو الأول وارفع تاني بنفس الأمر بعد «انشر». Expected: يرفع من غير طلب تسجيل دخول، والفيديوهين عامين.

**القرار:** أي فيديو اتقفل كخاص، أو ربط وقف: يوتيوب يخرج من النسخة الأولى. ده مايوقفش المنتج.

---

### Task 7: النتيجة والتنضيف

- [ ] **Step 1:** ملف النتائج، جدول: الاختبار، نجح أو فشل، الدليل، الوقت، ورسالة المنصة. من غير مفاتيح أو أسماء.
- [ ] **Step 2: القرار**

| النتيجة | الخطوة الجاية |
|---|---|
| Live من غير توثيق + الرد شغال مع حد غريب + نشر إنستجرام | خطة تجربة الـ3 متابعين |
| الإشعار فشل والفحص نجح | نكمل، والتأخير المتوقع حتى 10 دقايق يتكتب للعميل |
| فيسبوك بس فشل | نكمل بإنستجرام، وفيسبوك يتأجل |
| Meta طلبت توثيق أو مراجعة، أو الرد فشل مع الغرباء | نوقف ونراجع شكل المنتج مع إسلام |

- [ ] **Step 3:** حدّث أقسام 4 و9 و11 في التصميم بالنتائج.
- [ ] **Step 4:** بعد موافقة إسلام على القرار، يتحدد إيه اللي يتمسح: خدمة التجربة، قاعدة بياناتها، التوكنات، المنشورات، و`~/phase0-spike`. مايتمسحش حاجة من غير تأكيده.
