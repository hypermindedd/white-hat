# پیش‌تولید محلی وایت‌هت

بر پایهٔ [بستهٔ macOS نسخهٔ دوم](https://drive.google.com/file/d/16wINcmqiVH7FAhoeARpqgX3fwIYuginG/view) و ادغام آن روی [PR #23](https://github.com/hypermindedd/white-hat/pull/23) برای پایلوت مستقل مک. فایل خود بستهٔ Drive به SHA256 `e27388722758f8ac23d403ceae9e916ebc88780e1099172d4c92eaa355889b93` تطبیق داده شد.

این محیط، وب، Kotlin/Ktor، Keycloak و PostgreSQL را روی `127.0.0.1` اجرا می‌کند. پایگاه‌های برنامه، نشست و هویت جدا و نقش‌های اجرایی محدودند. حساب‌های مالک و پشتیبان با رمزهای تازه روی همان دستگاه ساخته می‌شوند. کلید سرویس تحلیل و صوت لازم نیست. برای این محیط فقط از دادهٔ ساختگی استفاده کنید.

## راه‌اندازی

پیش‌نیازها JDK 21 کامل، Node 24.15 یا بالاتر در شاخهٔ 24، PostgreSQL 16 با ابزارهای سرور و کلاینت، OpenSSL و توزیع Keycloak هستند. برای ساخت اولیه و دریافت وابستگی‌ها دسترسی شبکه لازم است. مسیر `WH_LOCAL_PG_BIN` باید شامل `initdb` و `pg_ctl` باشد.

### macOS

بستهٔ `white-hat-mac-pilot-arm64` از گزارش آزمون PR شمارهٔ ۲۳ شامل سورس، لانچر و بستهٔ ساخته‌شدهٔ وب است. پس از بازکردن ZIP، `shasum -a 256 -c SHA256SUMS` را اجرا و فایل tar.gz را باز کنید. از پوشهٔ `white-hat-mac-pilot` دستور زیر را در ترمینال اجرا کنید. لانچر Homebrew نصب‌شده را در مسیر استاندارد هم پیدا می‌کند و پس از نصب وابستگی‌ها، Keycloak و وایت‌هت را راه می‌اندازد. اگر Homebrew در دستگاه نیست، مسیر نصب رسمی آن در [brew.sh](https://brew.sh/) آمده است.

```bash
bash scripts/local-staging-macos.sh --install-deps
```

برای شروع‌های بعدی یا استفاده از پیش‌نیازهای نصب‌شده، همین دستور را بدون گزینهٔ نصب اجرا کنید. با JDK 21 ثبت‌شده در macOS، Node روی `PATH` و PostgreSQL 16 از Postgres.app، این مسیر بدون Homebrew هم قابل استفاده است. برای مسیرهای نصب سفارشی، `JAVA_HOME` و `WH_LOCAL_PG_BIN` را تنظیم کنید.

```bash
bash scripts/local-staging-macos.sh
```

### Linux

توزیع Keycloak پین‌شده را از ریشهٔ مخزن با اسکریپت موجود آماده کنید. این دستور فقط توزیع رسمی Keycloak را دریافت می‌کند و هش نسخه را کنترل می‌کند.

```bash
bash deploy/self-hosted/build-idp.sh
export WH_LOCAL_KEYCLOAK_HOME="$PWD/build/whitehat-idp"
export WH_LOCAL_PG_BIN=/usr/lib/postgresql/16/bin
bash scripts/local-staging.sh
```

مقدار `WH_LOCAL_PG_BIN` را در صورت نیاز با پوشهٔ نصب PostgreSQL جایگزین کنید.

### ورود

نشانی پنل `https://127.0.0.1:29443` است و گواهی مرجع محلی در `build/local-staging/ca.crt` قرار دارد. برای مرور دستی، همین گواهی را در مرورگر آزمایشی به اعتماد اضافه کنید. نام حساب‌ها `wh-local-owner` و `wh-local-support` هستند. رمزهای تولیدشده در فایل خصوصی `build/local-staging/credentials.env` قرار دارند. این فایل و کلیدهای TLS را در Git یا Drive قرار ندهید.

برای ورود با ایمیل خودتان، پایلوت را روشن نگه دارید و از ریشهٔ همین نصب دستور زیر را اجرا کنید. اگر `WH_LOCAL_STATE` سفارشی است، مسیر همان پوشهٔ خصوصی را به‌عنوان آرگومان دوم بعد از ایمیل بدهید.

```bash
./build/self-hosted/bin/node scripts/local-owner-email.mjs 'you@example.com'
```

پس از `WHITEHAT_OWNER_EMAIL_READY`، با همان ایمیل یا نام `wh-local-owner` و رمز قبلی مالک وارد شوید. این فرمان ایمیل ورود مالک را روی همان شناسهٔ Keycloak ثبت می‌کند. مالکیت تصمیم‌ها و نقش‌های فضای کاری به آن شناسه متصل‌اند. رمز مالک در `WH_LOCAL_OWNER_PASSWORD` در فایل خصوصی همان نصب قرار دارد.

لانچر در ترمینال جاری می‌ماند. با `Ctrl+C` سرویس‌ها متوقف می‌شوند. اجرای دوباره، پایگاه و حساب‌های محلی را از همان پوشه باز می‌کند. اگر به محیط تمیز جدا نیاز دارید، `WH_LOCAL_STATE` را به یک پوشهٔ خصوصی تازه تنظیم کنید و اجرای قبلی را متوقف کنید. لاگ‌ها در زیرپوشهٔ `logs` همان مسیر قرار می‌گیرند.

## پذیرش و بازیابی

آزمون در مرورگر واقعی دو نشست مستقل می‌سازد، تصمیم ساختگی را در پنل ثبت می‌کند، ماندگاری پس از بازخوانی و محدودیت دسترسی پشتیبان را می‌سنجد و با خروج، ابطال هر دو نشست را بررسی می‌کند. ابزار مرورگر همان Playwright نسخهٔ 1.56.1 از گردش‌کار مخزن است.

```bash
npm install --prefix build/local-browser playwright@1.56.1
build/local-browser/node_modules/.bin/playwright install chromium
export WH_PLAYWRIGHT_MODULE="$PWD/build/local-browser/package.json"
node scripts/test-local-staging.mjs
```

مقادیر `workspaceId` و `decisionId` چاپ‌شده در نتیجهٔ مرورگر را به تمرین بازیابی بدهید. اگر ابزارهای کلاینت در پوشه‌ای جدا هستند، `WH_LOCAL_PG_CLIENT_BIN` را به مسیر `psql`، `pg_dump` و `pg_restore` از همان نسخهٔ اصلی PostgreSQL تنظیم کنید.

```bash
bash scripts/test-local-restore.sh '<workspaceId>' '<decisionId>'
```

این تمرین از پایگاه برنامه `whitehat_api` پشتیبان می‌گیرد، آن را روی خوشه‌ای جدا با پورت محلی مستقل برمی‌گرداند و شمار تصمیم‌ها، نسخهٔ مهاجرت و محدودیت دسترسی ردیف‌ها را بررسی می‌کند. فایل پشتیبان و رسید در پوشهٔ خصوصی `backups` می‌مانند. بازیابی محیط محلی شاهد پذیرش همین محیط است. پذیرش روی مک مالک به اجرای همین آزمون‌ها و ثبت رسید روی همان دستگاه نیاز دارد.


produced by Adel Hassanpour


## تغییر رمز حساب مالک بدون تغییر شناسه

در پنل جدید، «تنظیمات حساب» → «تغییر رمز عبور» از مسیر استاندارد OIDC و اقدام UPDATE_PASSWORD در Keycloak استفاده می‌کند و به Account Console وابسته نیست. احراز هویت مجدد و بررسی شناسهٔ قبلی در callback الزامی است. پس از بازگشت، ورود با رمز تازه و ثابت ماندن نقش OWNER را عملاً بررسی کنید. رمز در Git، Drive یا لاگ ثبت نشود. مقدار اولیهٔ رمز در credentials.env ممکن است پس از تغییر دیگر معتبر نباشد. برای محیط Keycloak، WH_KEYCLOAK_PASSWORD_ACTION=1 را تنظیم کنید. اگر مرورگر خطای Not Secure دارد، ابتدا اعتماد به CA محلی همین نصب را طبق راهنمای بالا بررسی کنید. هیچ حساب جدید، بازسازی realm یا تغییر شناسهٔ مالک لازم نیست.
