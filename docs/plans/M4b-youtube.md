# M4b يوتيوب: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans.

**Goal:** الريل ينزل Short على يوتيوب في ميعاده والجهاز مقفول، ومرة واحدة.

**Architecture:** التطبيق يرفع الفيديو من الجهاز لقناة العميل قبل الميعاد كخاص ومعاه `publishAt`، ويوتيوب نفسه ينشره. مفيش دور لخدمة Cloudflare. الدخول من متصفح العميل، ومفتاح التجديد في Keychain.

**Spec:** [ROADMAP.md](ROADMAP.md) M4 بند 7. مراجع: [رفع متقطع](https://developers.google.com/youtube/v3/guides/using_resumable_upload_protocol)، [الفيديو وحالته](https://developers.google.com/youtube/v3/docs/videos)، [دخول تطبيقات سطح المكتب](https://developers.google.com/identity/protocols/oauth2/native-app).

## Global Constraints

- **مرة واحدة:** لو الرد على آخر جزء ضاع، بنسأل يوتيوب عن نفس الرفع. مابنبدأش رفع جديد غير لو متأكدين إن القديم ما كملش.
- الإلغاء بيمسح الفيديو طول ما هو خاص. لو بقى عام، مابنمسحوش ونقول إنه نزل.
- يوتيوب مايظهرش في الاختيارات قبل ما العميل يربط قناته.
- الباسورد بيتكتب في المتصفح بس. التطبيق بيستقبل كود لمرة واحدة على الجهاز نفسه.

**يتثبت عند الربط:** صفحة يوتيوب بتقول إن المشاريع غير الموثّقة فيديوهاتها مش بتتقفل كخاص. التجربة (M0 Task 6) تأكد ده بعد 8 أيام.

### Task 1: `YouTube.swift` في Core: الدخول، الرفع، الحالة، والمسح.
### Task 2: `Publisher`: مسار يوتيوب، والإلغاء، وبعد الميعاد.
### Task 3: الشاشات: ربط القناة، والحالة في صفحة الريل.
