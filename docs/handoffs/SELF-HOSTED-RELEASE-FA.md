# انتشار مستقل وب White Hat

مبنای نامزد شروع این مرحله PR شمارهٔ ۲۲ و کامیت `76ae97f83c6ab9db1ff330186cd0285967f59b4d` است. بستهٔ وب حاوی API کاتلین، BFF، فایل‌های پنل، Node و ابزار مقداردهی PostgreSQL است. PostgreSQL، IdP و پراکسی TLS سرویس‌های میزبان‌اند و بسته کلید، حساب آزمایشی، داده یا تنظیمات اختصاصی میزبانی ندارد.

[راهنمای پایلوت مستقل روی مک](WH-LOCAL-STAGING-FA.md) مسیر اجرای محلی با Apple Silicon، Keycloak و حساب‌های ساختگی را پوشش می‌دهد.

## ساخت و نصب

1. برای لینوکس، بستهٔ `white-hat-web-self-hosted-linux` را از گردش‌کار Kotlin روی کامیت پذیرش‌شده دریافت کنید. در پوشهٔ دانلود `sha256sum -c SHA256SUMS` را اجرا کنید. فایل `SOURCE` داخل بسته به‌ترتیب شناسهٔ commit ساخت و درخت کد آزموده‌شده را نشان می‌دهد. در PR ممکن است شناسهٔ ساخت، کامیت ادغام آزمایشی باشد.
2. برای ساخت روی میزبان دیگر از checkout مشخص، با Git، Java 21، Node 24، npm و Bash 4.3 یا جدیدتر، در ریشهٔ مخزن `bash deploy/self-hosted/build.sh` را اجرا کنید. خروجی `build/self-hosted` را روی سیستم‌عامل و معماری متناظر اجرا کنید. روی مک از Bash جدید نصب‌شده استفاده کنید. روی میزبان اجرا Java 21، Bash 4.3+ و curl لازم‌اند.
3. برای پایلوت، PostgreSQL خصوصی و اختصاصی تهیه کنید. با یک فرایند موقت دارای `PGHOST`، `PGPORT`، `PGUSER`، `PGPASSWORD`، `PGDATABASE` و رمزهای مستقل `WH_MIGRATION_PASSWORD`، `WH_DATABASE_PASSWORD`، `WH_SESSION_PASSWORD` و `WH_KEYCLOAK_PASSWORD`، از ریشهٔ بسته `bin/node web/bootstrap-db.mjs` را اجرا کنید. این ابزار سه پایگاه جدا برای API، نشست و Keycloak می‌سازد و Flyway را با نقش مهاجرت اجرا می‌کند. رسید schema باید V12 باشد. از پایگاه موجود قبل از مهاجرت snapshot بگیرید و نقش‌ها و مالکیت‌ها را با سیاست مقصد تطبیق دهید. رمزهای مدیریتی و مهاجرت فقط در فرایند مقداردهی بمانند.
4. یک IdP سازمانیِ HTTPS تنظیم کنید. کلاینت عمومی `whitehat-web` با Authorization Code و PKCE S256 و callback دقیق `https://<web-origin>/auth/callback`، audience برابر `whitehat-api` و claim توکن دسترسی `token_use=access` لازم است. برای Keycloak از دیتابیس جداگانهٔ `whitehat_keycloak` استفاده کنید. حساب‌ها را از مسیر هویت همان محیط ایجاد کنید. رمزها و کلید نشست در مخزن قرار نگیرند.
5. تنظیمات runtime را در مدیر اسرار میزبان ثبت کنید و از ریشهٔ بسته `bash start.sh` را زیر supervisor میزبان اجرا کنید. Kotlin به‌صورت پیش‌فرض روی 127.0.0.1:8081 و BFF روی 127.0.0.1:8080 اجرا می‌شوند. پراکسی روی همین میزبان فقط origin وب را از طریق TLS به BFF متصل کند و وضعیت HTTP و WebSocket را حفظ کند. PostgreSQL را در شبکهٔ خصوصی نگه دارید. از `/health` برای بررسی عمومی BFF و از `/api/v1/ready` روی loopback برای آمادگی API استفاده کنید.

| تنظیم runtime | مقدار |
| --- | --- |
| `WH_DATABASE_URL`, `WH_DATABASE_USER`, `WH_DATABASE_PASSWORD` | JDBC پایگاه `whitehat_api`، نقش `wh_api`، رمز آن |
| `WH_WEB_SESSION_DATABASE_URL`, `WH_WEB_SESSION_KEYS` | URL نقش `wh_sessions` روی پایگاه نشست و کلید رمزگذاری Base64 با ۳۲ بایت تصادفی |
| `WH_WEB_ORIGIN`, `WH_OIDC_ISSUER`, `WH_OIDC_CLIENT_ID`, `WH_AUTH_AUDIENCE` | origin بیرونی HTTPS، issuer دقیق، `whitehat-web` و `whitehat-api` |
| `WH_AUTH_JWKS_URL` | نشانی JWKS ارائه‌دهنده. پیش‌فرض از مسیر استاندارد Keycloak روی issuer به دست می‌آید. |
| `WH_PORT`, `WH_WEB_PORT` | پورت‌های داخلی اختیاری API و BFF |
| `WH_VOICE_PILOT`, `WH_G001_PILOT` | ابتدا هر دو ۰. فعال‌سازی تابع پذیرش و سقف مصرف هر پایلوت است. |

## گیت نسخه و بازگشت

1. روی دامنه و دیتابیس مقصد مشخص، با دو حساب ساختگی OWNER و SUPPORT ورود، هفت Mode، ثبت تصمیم، reload، محدودهٔ پشتیبانی، جداسازی دو حساب و ابطال نشست پس از خروج را ثبت کنید. روی گوشی، پاسخ دیررس هنگام تعویض workspace و هنگام ترک و بازگشت به سابقهٔ تحلیل و VoiceOver را هم بررسی کنید. [سناریوی گوشی](https://github.com/hypermindedd/white-hat/pull/22#issuecomment-7194853300)
2. قبل از ورود دادهٔ واقعی، نسخهٔ پشتیبان پایگاه همین میزبان را در مقصد خصوصی جدا بازیابی کنید. شناسه و زمان پشتیبان، نسخهٔ schema، شمار و تطابق تصمیم‌ها، اجراها و نوبت‌ها، RLS و زمان بازیابی را ثبت کنید. آزمون CI با دادهٔ ساختگی و دو پایگاه مستقل، شاهد آزمایشگاهی است.
3. پیش از جابه‌جایی نسخه، بسته و هش قبلی، snapshot و نسخهٔ schema را ثبت کنید. اگر نوشتن داده شروع شده، ابتدا نویسنده‌ها را متوقف کنید و روی مقصد جدا سازگاری و حفظ writeها را طبق [ADR-010](../architecture/ADR-010-KOTLIN-PLATFORMS-FA.md) بسنجید. پایلوت‌ها، نصب بومی، پرداخت و عرضهٔ عمومی گیت‌های مستقل خود را طبق [نقشهٔ محصول](../ROADMAP-FA.md) دارند.
