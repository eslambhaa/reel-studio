# M5 المتابعة: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** العميل يعرف إيه اللي نزل، وجاب إيه، وإيه المكسور ومعاه الحل. وممكن يطلب اقتراح كابشن بمفتاحه.

**Architecture:** الخدمة تسجل أرقام الريلز كل يوم والجهاز مقفول، والتطبيق ينسخها ويحسب الفروق بين الأيام ويرسمها بـ Swift Charts.

**Tech Stack:** نفس M4، ومعاه Charts من macOS.

**Spec:** [ROADMAP.md](ROADMAP.md) قسم M5.

## Global Constraints

- رقم ما رجعش من المنصة يبان «مش متاح»، مش صفر. ويوم من غير قياس يبان فاضي في الرسم.
- أرقام أول قياس لريل قديم مش «زيادة»: الزيادة بتبدأ من تاني قياس.
- كل حالة بكلمة وأيقونة، مش لون بس. وكل مشكلة معاها حلها.
- «اقترح كابشن» يظهر بس لو فيه مفتاح، ومايغيرش الكابشن غير بموافقة العميل.
- القياس مايزاحمش الردود أو النشر في حدود الخطة المجانية.

## Review Focus

- الجهاز كان مقفول أسبوع: الأيام تتملي من الخدمة (Task 1 و2).
- ريل اتمسح من إنستجرام: المجموع ماينقصش (Task 2).
- توكن من غير صلاحية الأرقام: اللايكات والكومنتات تظهر، والمشاهدات «مش متاح» (Task 1).
- الفترة الجديدة أطول من عمر القياس: المقارنة تختفي بدل نسبة غلط (Task 2).
- مفتاح الـAI غلط أو خلص حده: رسالة مفهومة، والكابشن زي ما هو (Task 4).

---

### Task 1: القياس في الخدمة
**Produces:** `measure(env, now)` في الدقايق الفاضية كل 6 ساعات. `GET /numbers?since=YYYY-MM-DD` ← ‏`{ok, more, days: [{day, followers}], media: [{id, platform, caption, permalink, at}], numbers: [{day, media, views, reach, saves, shares, likes, comments}]}`.
- [ ] اختبارات تفشل، تنفيذ، PASS، commit.

### Task 2: الأرقام في التطبيق
**Produces:** Schema 5، ‏`ReelStore.absorb(_ numbers:)`، ‏`struct Stats` ‏(`init(numbers:replies:period:now:)`): سلسلة لكل يوم، المجموع، المجموع اللي قبله، وأحسن الريلز.
- [ ] اختبارات تفشل، تنفيذ، PASS، commit.

### Task 3: صفحة التحليلات وسجل النشر وفحص الحالة
**Produces:** ‏`Screen.stats`، ‏`StatsView`، ‏`HealthCard`.
- [ ] اختبارات الكلام والحالات، بناء، صور من GitHub.

### Task 4: اقترح كابشن
**Produces:** ‏`CaptionWriter(key:http:)`، ‏`suggest(title:notes:keyword:)`، وخانة المفتاح في الإعدادات.
- [ ] اختبارات تفشل، تنفيذ، PASS، commit.
