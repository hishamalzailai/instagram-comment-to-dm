# Instagram Comment → DM (n8n)

**اكتب كلمة في التعليقات… وتوصلك رسالة في الخاص.** نفس الأتمتة اللي يستخدمها صناع المحتوى، بس مجانية وعلى سيرفرك، بـ n8n و Instagram API الرسمي.

> English summary at the bottom.

## وش يسوي

1. انستقرام يرسل كل تعليق جديد لـ n8n عبر **Webhook**.
2. n8n يتحقق أن الطلب فعلاً من Meta (توقيع **HMAC-SHA256**).
3. يدوّر على الكلمة المفتاحية في التعليق. يفهم العربي: يتجاهل التشكيل والهمزات و«ال» والإيموجي.
4. يرسل **رسالة خاصة** للمعلّق فيها الرابط (Private Reply).
5. (اختياري) يرد على التعليق علناً: «أرسلت لك في الخاص ✅».
6. يسجّل كل شي في Postgres، وما يرسل لنفس الشخص مرتين.

```
Comment ─► Webhook ─► Verify signature ─► Match keyword ─► Dedupe (Postgres)
        ─► POST /{ig-user-id}/messages {recipient:{comment_id}} ─► Public reply
```

## المتطلبات

- حساب انستقرام **Professional** (Creator أو Business) و**عام**.
- **n8n** على رابط HTTPS عام. يشتغل مع n8n 2.x و Task Runners الخارجية.
- **Postgres**. ينفع نفس قاعدة n8n، والجداول في schema منفصل اسمه `ig`.
- **Meta App** فيه Instagram API مع **Unified login**. يحتاج **Business portfolio** مجاني.

ما يحتاج أي متغيرات بيئة (env) أو تعديل على Docker. الأسرار كلها في Postgres، والتوقيع محسوب بـ JavaScript خالص بدون `require('crypto')`.

---

## خطوات التشغيل

### 1) انستقرام
فعّل من التطبيق: **Settings ← Messages and story replies ← Message controls ← Connected tools ← Allow access to messages**.

### 2) Meta App
1. [developers.facebook.com/apps](https://developers.facebook.com/apps) ← **Create App** ← Use case: **Instagram API**.
2. **Customize ← API setup with Unified login**. اربط Business portfolio (أو أنشئ واحد).
3. **1. Configure your app:** أنشئ Configuration فيها الصلاحيات:
   - `instagram_basic`
   - `instagram_manage_comments`
   - `instagram_manage_messages`
4. **2. Generate access tokens:** أضف حسابك كـ Instagram tester من **App roles**، ثم **Add account** و **Generate token**. احفظ الـ Token والـ **Instagram account ID**.
5. **App settings ← Basic:** انسخ الـ **App secret**.

### 3) Postgres
```bash
psql -U <user> -d <db> -f schema.sql
```
```sql
INSERT INTO ig.ig_app_config (id, app_secret, verify_token)
VALUES (1, '<APP_SECRET>', '<RANDOM_16+_CHARS>');

INSERT INTO ig.ig_account_token (ig_user_id, username, access_token)
VALUES ('<IG_ACCOUNT_ID>', '<username>', '<ACCESS_TOKEN>');
```

### 4) n8n
1. **Import from File** ← `instagram-comment-to-dm.workflow.json`.
2. أنشئ **Postgres credential**، واختره في كل nodes الـ Postgres (5).
3. افتح **Extract & match comments** وعدّل:
   - `RULES`: الكلمات والروابط ونص الرسالة.
   - `OWN_USERNAME`: يوزر حسابك.
   - `PUBLIC_REPLIES`: الردود العلنية. خلّها `[]` إذا ما تبي رد علني.
4. احفظ ثم **Publish** (أو Active في n8n 1.x).

### 5) الـ Webhook في Meta
في **3. Configure webhooks**:
- **Callback URL:** `https://<your-n8n>/webhook/instagram/comments`
- **Verify token:** نفس `verify_token` اللي في Postgres.
- **Verify and save**، ثم **Subscribe** على حقل `comments`.

### 6) Live
حوّل التطبيق إلى **Live** (App Mode). يحتاج Privacy Policy URL. في وضع Development ما توصل التعليقات الحقيقية.

**App Review:** إذا التطبيق لحسابك أنت بس، ما تحتاجه (Standard Access).

### 7) الاختبار
من **حساب ثاني** علّق الكلمة على أي منشور. لازم توصله الرسالة خلال ثواني. تقدر تراقب كل شي بهذا الاستعلام:
```sql
SELECT comment_id, commenter_username, rule, status, error, created_at
FROM ig.ig_comment_dm ORDER BY created_at DESC LIMIT 20;
```

---

## إضافة كلمة جديدة لريل جديد

أضف قاعدة في `RULES`:
```js
{
  name: 'my-new-tool',
  keywords: ['tool', 'اداة'],
  media_ids: ['<MEDIA_ID>'],   // [] = كل المنشورات
  link: 'https://github.com/<you>/<tool>',
  dm: 'هلا {username} 👋\nهذا الرابط:\n{link}',
},
```
- **ترتيب القواعد:** أول قاعدة تطابق هي اللي تتنفذ، فحط القواعد المربوطة بريل معيّن فوق.
- **`media_id`:** تلقاه في **Executions** بعد أول تعليق على الريل.

## القيود (من Meta)

- **رد خاص واحد** لكل تعليق، وخلال **7 أيام** من التعليق.
- بعدها ما تقدر ترسل رسالة ثانية إلا إذا رد الشخص، وخلال 24 ساعة من رده.
- الرسالة غالباً توصل في **طلبات الرسائل** إذا الشخص ما يتابعك.
- Meta يعيد إرسال الحدث لمدة تصل 36 ساعة. الـ workflow يمنع التكرار عبر `comment_id`.

## الأمان

- كل طلب POST يتم التحقق من توقيعه، وأي طلب مزوّر يرجع **401**.
- طلب التحقق GET يرجع `hub.challenge` فقط إذا الـ verify token صحيح.
- لا تحط أي Token أو Secret داخل الـ workflow أو في الـ repo.

## حل المشاكل

| المشكلة | السبب الغالب |
| --- | --- |
| Verify and save يفشل | الـ workflow مو Published، أو الـ verify token مختلف |
| Test يوصل والتعليقات الحقيقية لا | التطبيق مو Live، أو Webhook subscription للحساب مطفي، أو الحساب Private |
| 401 لكل الطلبات | `app_secret` خطأ، أو Raw Body مطفي في الـ Webhook node |
| فشل الإرسال `(#10)` أو `(#200)` | «Allow access to messages» مطفي، أو صلاحية ناقصة، أو التعليق أقدم من 7 أيام |

---

## English

n8n workflow that sends an Instagram **private reply** (DM) when someone comments a keyword. Instagram API with Unified login (`graph.facebook.com/v26.0`), webhook signature verification (pure-JS HMAC-SHA256, no `crypto` builtin needed), Arabic-aware keyword matching, Postgres idempotency, optional public reply. Secrets are stored in Postgres, not env vars.

Setup: run `schema.sql`, insert app secret / verify token / access token, import the workflow, attach a Postgres credential, edit `RULES`, publish, then point the Meta webhook (`comments` field) to `https://<n8n>/webhook/instagram/comments` and switch the app to Live.

## License

MIT
