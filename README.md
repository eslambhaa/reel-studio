# Reel Studio

تطبيق ماك (وبعده ويندوز) لصنّاع المحتوى: ينشر الريل، ويبعت الملف تلقائيًا للي يكتب الكلمة في الكومنتات. كل عميل بيستخدم حساباته المجانية، ومفاتيحه مابتوصلناش.

**الحالة:** M1b، الشكل الجديد: شريط جانبي، 4 ثيمات، وإعدادات. ولسه مابيضيفش ريلز ولا بينشر.

![الرئيسية بعينات](docs/screens/home-light.png)

## التشغيل

محتاج Xcode 26 أو أحدث.

```bash
cd mac && swift test
```

```bash
./mac/scripts/build-app.sh && open "mac/build/Reel Studio.app"
```

لو عايز تشوفه بعينات، من غير ما يلمس بياناتك:

```bash
./mac/scripts/build-app.sh --demo && open "mac/build/Reel Studio Demo.app"
```

| عايز تعرف | افتح |
|---|---|
| المنتج ولمين | [docs/PRODUCT.md](docs/PRODUCT.md) |
| التصميم والقرارات | [docs/DESIGN.md](docs/DESIGN.md) |
| الشكل والألوان | [docs/DESIGN-SYSTEM.md](docs/DESIGN-SYSTEM.md) |
| بنشتغل إزاي، والمراحل | [docs/WORKFLOW.md](docs/WORKFLOW.md) |
| خطط التنفيذ | [docs/plans](docs/plans) |
| الشاشات | [Figma](https://www.figma.com/design/QiILXXwgbnHDDXgwCEq82n) |

كل الحقوق محفوظة. الكود ظاهر للقراية بس، ومش مفتوح المصدر: ممنوع نسخه أو استخدامه أو توزيعه من غير إذن.
