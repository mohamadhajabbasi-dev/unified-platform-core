> **D-013:** این ERD مبنای نمونه اجرایی مستقل است؛ جزئیات باز هنوز مصوب نهایی نیستند. وضعیت NO DDL مربوط به زمان تدوین V0 است؛ وضعیت کد و آزمون در PROJECT_STATE.

# TARGET_ERD_V0_FA — طرح اولیه مستقل دیتابیس جدید
وضعیت: **PROPOSED / NOT APPROVED / NO DDL** | تاریخ: 2026-11-24
**اولویت:** نیازهای اعلامی مالک > قواعد یکپارچگی و امنیت > ساختار دیتابیس قدیمی. نام‌ها، کلیدها و روابط پیشنهادی‌اند؛ هیچ جدول واقعی ساخته نشده است.

## طراحی کلان: یک PostgreSQL فیزیکی
```mermaid
flowchart TB
  SU["مدیر کل پلتفرم"] --> GOVERN["مدیریت کاربران، نقش‌ها، تایید ماژول‌ها و ممیزی"]
  GOVERN --> TA["تننت A / کاربران و مجوزهای خود"]
  GOVERN --> TB["تننت B / کاربران و مجوزهای خود"]
  TA --> API["سرویس مشترک امن / Tenant Context / RLS"]
  TB --> API
  APPS["ERPPlus | Commerce | CRM | Mobile | Messaging | Future"] --> API
  API --> DB["CentralDB - PostgreSQL واحد"]
  DB --> C["crm: مشتریان اختصاصی هر تننت"]
  DB --> P["catalog: محصولات و قیمت‌های هر تننت"]
  DB --> O["sales: سفارش‌های هر تننت"]
  DB --> F["finance: حسابداری تننت / platform billing"]
  DB --> M["platform: مجوز ماژول و زیرساخت"]
  DB --> OPS["ops: نظارت، ثبت رویداد، بکاپ"]
```

## جدول‌های پیشنهادی و علت وجود هرکدام
| حوزه | مرجع پیشنهادی | کلید/دامنه اصلی | توجیه، عدم تکرار |
|---|---|---|---|
| تننت | `core.tenants` | tenant_id PK | هر سازمان یک شناسه مرکزی |
| حساب کاربری | `core.users` | user_id PK | حساب ورود مرکزی، مستقل از تننت |
| عضویت | `iam.memberships` | (tenant_id,user_id) unique | یک کاربر در چند تننت با نقش مستقل |
| نقش/مجوز | `iam.roles`, `iam.permissions`, `iam.role_grants`, `iam.membership_roles` | tenant scope + role grants | مجوزها داده‌اند نه کدهای پراکنده؛ نیازمند الگوی inherited permission |
| کارمند پلتفرم | `iam.platform_staff_assignments` | user_id + scoped permission | از اعضای تننت تفکیک، بدون جدول کاربران دوم |
| ماژول | `platform.modules`, `platform.tenant_module_grants`, `platform.approval_requests` | tenant_id/module_id | فعال‌سازی فقط با تایید مدیر کل، ثبت تاریخچه |
| مشتری | **`crm.customers`** | customer_id PK + tenant_id | **یک مرجع مشتری در هر تننت**؛ برای هر Store یا App یک Customers جدید نساز |
| هویت/کانال مشتری | `crm.customer_identifiers` | tenant_id + (kind,normalized_value) با یکتایی هویت تاییدشده | تلفن/ایمیل/شناسه کانال‌ها به همان customer_id متصل؛ جلوگیری از ادغام اشتباه |
| آدرس/ارتباط | `crm.customer_addresses`, `crm.interactions` | (tenant_id,customer_id) FK | داده مستقل 1:N، نه مشتری موازی |
| محصول | **`catalog.products`** | product_id PK + tenant_id | **یک مرجع محصول متعلق به تننت**؛ global catalog الزامی/پیش‌فرض نیست |
| تنوع/دسته/عکس | `catalog.variants`, `catalog.categories`, `catalog.product_categories`, `catalog.product_media` | tenant+product FK | فرزند مستقل/رابطه چندبه‌چند یا metadata فایل، نه product mirror |
| قیمت | `catalog.price_entries` | tenant_id, variant_id, price_list/currency/effective period | فقط یک مرجع قیمت معتبر برای محدوده تعیین‌شده؛ عدم هم‌پوشانی تاریخ اعتبار؛ 0136 VERIFIED_MAIN تغییر زمانی و حفظ تاریخچه؛ 0137 candidate محافظت نوشتن مستقیم بدون جدول جدید |
| انبار و موجودی | `inventory.warehouses`, `inventory.stock_ledger`, `inventory.reservations` | tenant_id + variant_id + warehouse_id | ledger منبع معتبر؛ balance تجمیعی **مشتق/کش** نه موجودی مستقل قابل ویرایش |
| سفارش | **`sales.orders`** | order_id PK + tenant_id + customer_id | یک سفارش مرجع میان تمام کانال‌ها، external idempotency |
| قلم/پرداخت/استرداد | `sales.order_items`, `sales.payments`, `sales.refunds` | tenant_id + order_id | snapshot قیمت در لحظه سفارش تاریخچه قانونی است نه دیتای تکراری موازی |
| حسابداری تننت | `finance.accounts`, `finance.journal_entries`, `finance.journal_lines` | tenant_id + financial period | دفاتر هر تننت مستقل |
| درآمد پلتفرم | `platform.subscriptions`, `platform.subscription_invoices`, `platform.billing_payments` | platform billing scope | صورت‌حساب حق اشتراک با فروش تننت قاطی نشود |
| محتوا | `content.articles`, `content.assets` | tenant_id | مطالب هر تننت و فایل‌های مرتبط |
| نظارت | `ops.audit_events`, `ops.incidents`, `ops.health_snapshots` | tenant_id nullable + actor | بررسی سراسری مدیر کل و رخداد مختص تننت |
| رویداد تغییر | `ops.outbox_events` | event_id PK, tenant scope | اعلان تغییر از تراکنش مشترک، بدون Sync بین DB |
| بکاپ تننتی | `ops.tenant_backup_snapshots`, `ops.restore_jobs` | tenant_id + timestamp | metadata پشتیبان/بازیابی؛ فایل‌های بکاپ در storage امن خارج از repo |

**نکته کلیدی:** دو جدول `Customers` و `TenantCustomers` به‌طور خودکار ایجاد نمی‌شوند؛ چون مشتری‌ها از ابتدا tenant-owned هستند، جدول مشتری `tenant_id` دارد. اگر نیاز واقعی رابطه N:N متفاوت پیدا شد، فقط با توجیه و تایید مالک طراحی مجدد می‌کنیم. همین اصل برای Products/TenantProducts است.

## روابط اصلی پیشنهادی
```mermaid
erDiagram
  TENANTS ||--o{ CUSTOMERS : owns
  TENANTS ||--o{ PRODUCTS : owns
  TENANTS ||--o{ ORDERS : owns
  TENANTS ||--o{ MEMBERSHIPS : has
  USERS ||--o{ MEMBERSHIPS : joins
  CUSTOMERS ||--o{ CUSTOMER_IDENTIFIERS : verified_ids
  CUSTOMERS ||--o{ CUSTOMER_ADDRESSES : has
  CUSTOMERS ||--o{ ORDERS : places
  PRODUCTS ||--o{ VARIANTS : defines
  PRODUCTS ||--o{ PRODUCT_MEDIA : uses
  VARIANTS ||--o{ PRICE_ENTRIES : priced_by
  VARIANTS ||--o{ STOCK_LEDGER : moved_in
  ORDERS ||--|{ ORDER_ITEMS : contains
  ORDERS ||--o{ PAYMENTS : settled_by
  MODULES ||--o{ TENANT_MODULE_GRANTS : authorized
  TENANTS ||--o{ TENANT_MODULE_GRANTS : receives
```
**هشدار:** FKهای tenant-aware باید به‌گونه‌ای ساخته شوند که اتصال cross-tenant از مسیر شناسه مشتری/محصول ممکن نباشد، از جمله composite FK و RLS. این diagram فقط موجودیت‌های هسته‌ای را نشان می‌دهد، نه تمام جزئیات فیزیکی.

## سناریوهای پذیرش که باید قبل از مهاجرت پاس شوند
1. شماره مشتری در واتساپ تننت A ثبت و سپس سفارش با همان هویت تاییدشده در سایت تننت A ثبت می‌شود: **یک customer_id**، نام/آدرس کامل‌تر؛ نه Customer دیگر برای Store یا کانال دیگر.
2. همان فرد در تننت B خرید می‌کند: **customer_id مستقل برای B**؛ هیچ اطلاعات خصوصی تننت A برای B در دسترس نیست.
3. قیمت یا موجودی variant تننت A از ERPPlus عوض می‌شود: Commerce و اپ همان مرجع را می‌خوانند و cache/event به‌روز می‌شود؛ بدون mirror DB یا sync دستی.
4. کاهش موجودی سفارش و پرداخت idempotent باشد؛ هر بار ثبت سفارش فقط یک اثر روی ledger داشته باشد.
5. هر کارمند/کاربر فقط tenant و مجوز خود را ببیند؛ مدیر کل audit سراسری دارد؛ module بدون تایید فعال نشود.
6. بکاپ و restore آزمایشی tenant A هیچ تغییری در tenant B ایجاد نکند.
7. صفحات پنل مدیر کل خطا، مصرف، سفارش، مشتری، قیمت، امنیت و بکاپ تک‌تک تننت‌ها را با شاخص‌های قابل اندازه‌گیری نشان دهند.

## جدا نگه داشتن legacy از هدف
`docs/CURRENT_INVENTORY.md` و `docs/CURRENT_DATA_MAP.md` صرفاً **داده‌های ورودی تبدیل** را شرح می‌دهند. نباید مدل ERPPlus یا CommerceAI را کپی کرد. پس از تایید این مدل توسط مالک، `LEGACY_TO_TARGET_MAPPING.md` با نگاشت فیلد به فیلد، قواعد ادغام، ریسک مالی/شناسه/تاریخچه و تست سازگاری تهیه می‌شود. **خود دیتابیس زنده هنوز بررسی نشده و DDL/Migration اجرا نشده است.**


## الحاقیه 2026-11-24 — شناسنامه کامل تننت، شرکت/شرکا و تحلیل بازدید
نیازمندی‌ها و ساختار پیشنهادی در [TENANT_IDENTITY_VISITOR_ATTRIBUTION_FA.md](TENANT_IDENTITY_VISITOR_ATTRIBUTION_FA.md) ثبت شد. این فایل مبنای طراحی تکمیلی است، نه تأیید تعداد جدول یا اجرای Migration.
- `core.tenants` تنها مرجع سازمان/تننت باقی می‌ماند؛ شناسنامه حقوقی/حقیقی، شرکا و سهامداران، نمایندگان مجاز و آدرس‌های سازمان، اجزای وابسته‌اند نه Tenant یا Customer جایگزین.
- `core.users` تنها مرجع حساب ورود باقی می‌ماند؛ کاربر تننت اطلاعات کارمندی، ترجیحات، عضویت و مجوز اختصاصی از طریق `iam.memberships` و جداول وابسته می‌گیرد.
- جمع‌آوری `web.visitor_sessions` و `web.visit_events` فقط با حق استفاده معتبر و تأیید ماژول Commerce؛ بازدیدکننده ناشناس هرگز به‌صورت خودکار مشتری محسوب نمی‌شود.
- منبع جذب در `crm.customer_acquisition_events` به همان `crm.customers` تننت متصل می‌شود؛ منبع اولین ورود و انتساب هر سفارش را جداگانه محاسبه کن؛ از Customer/Users/Product دوباره‌سازی‌شده پرهیز کن.
- ساختار گزارش‌گیری هر تننت باید تحلیل منابع ورود، کمپین، بازدید، مشتری تبدیل‌شده و سفارش را همراه با جداسازی tenant و کنترل داده شخصی پوشش دهد.


## الحاقیه REQ-016 — اپ و Multi-price؛ بدون تکرار مرجع
- کاتالوگ جدید **همین حالا** price_lists و price_entries دارد؛ چند قیمت همزمان برای یک variant در فهرست‌های مختلف پشتیبانی می‌شود. Price resolver/group/quantity tier و قیمت نهایی با مالیات/کوپن هنوز ناقص است. پیشنهاد: price-list assignment/rules و tiers وابسته، نه master price تکراری.
- به جای `web.visitor_sessions` و `mobile.app_sessions` مستقل، **یک `analytics.sessions` و `analytics.events`** با tenant/channel/application/site و consent/referrer/attribution، و منابع مستقل «دانلود رسمی تجمیعی مارکت» و «نصب/اولین اجرا» ایجاد شوند. هنوز فقط طرح است.
- مرجع‌های موجود `crm.customers`, `core.users`, `sales.orders`, `catalog.products` و `platform.modules` دست نخورده/یکتا بمانند؛ ردیابی اپ مجوز تننتی و داده واقعی خصوصی لازم دارد.
- مشخصات کامل، حد مرز حریم خصوصی، آزمون‌ها و ترتیب اجرا: [APP_ANALYTICS_MULTI_PRICE_FA.md](APP_ANALYTICS_MULTI_PRICE_FA.md).


## الحاقیه قیمت D-017 — چهار حالت اصلی
لیست‌های تجاری `original`, `discounted`, `colleague`, `wholesale` از **همان** `catalog.price_lists` استفاده می‌کنند و مبالغ با اعتبار زمانی در `catalog.price_entries` نگهداری می‌شوند. در `0014` برای قواعد مقدار خرید `price_quantity_tiers` نوشته شده ولی CI آن تأیید نشده است. هیچ چهارستون قیمتِ تکراری به `catalog.products` اضافه نکن. محدودیت تخفیف، تشخیص مشتری همکار و عمده، و حفاظت از قیمت خصوصی هنوز نیازمند کد اجرایی و تست هستند. مرجع: [FOUR_PRODUCT_PRICE_TYPES_FA.md](FOUR_PRODUCT_PRICE_TYPES_FA.md).

## 0131/0132 (2026-12-06)
0131 exact Main CI 47646803104 passed 86/86; no permanent relation added. 0132 candidate adds six scoped direct runtime INSERT/UPDATE policies on existing product, warehouse and article relations; no ERD entity or FK change. 0132 runtime unverified; see ai-handoff.

## 0132 verified main / 0133 catalog candidate — 2026-12-06
0132 VERIFIED_MAIN on 499952351826bc93d1478068e1db3de238f1cf1f, 86/86 CI 47652106989. PR #87 merged; no new permanent relation. Next contiguous pair 0133_typed_catalog_attributes.sql, source draft b3481dab692381271644bcdf04cb021b8d0699bd with exact isolated CI 47651347736 SUCCESS. Numbered candidate 1f54a7107e6d47ebb8a3a233b47c23635026c289 not yet verified by integrated CI. Existing catalog.attribute_definitions gains value_kind and allowed_options (legacy default text/empty array); existing variant_attribute_values retains one value per variant and definition; guarded types text/integer/decimal/boolean/option, immutable type/options in provisional contract. Legacy registration forwards to one canonical writer with same paid gates; variant_label_data(uuid) and variant_label_by_barcode(text) invoker projections use existing product/variant/barcode/value relations, no new relation or price source. Existing historical SQL/tests preserved, populated upgrade and concurrency gates added. 23 VERIFIED PROTOTYPE / 27 PARTIAL / 7 NOT IMPLEMENTED unchanged; category/attribute/barcode/label group still PARTIAL until editable options, combination identity, locale/symbology and print lifecycle resolved and verified. No production/legacy access.


## 0133 verified main / 0134 option extension candidate — 2026-12-06
0133 VERIFIED_MAIN: PR #88 merged after 86/86 branch and independent PR jobs, 172/172 check runs; exact main e9616cceab16bb8d4e15662cf9df7bcfeb80f8ec, tree 52082ab2c2a4389446350b225ee2824b170ad1fe, main CI 47656801050 terminal SUCCESS 86/86 jobs and 86/86 checks. 133 contiguous pairs. Forward-ported append-only option extension from exact isolated candidate cbcfff4ea06c49b9580a0cb145484f9e50b4c7af, CI 47656409215 SUCCESS with 11 PASS including preserved populated rows/relations/labels/rollback and actual option replay/conflict/post-lock permission revoke. Next numbered pair 0134_catalog_option_extension.sql, SQL blob 80ab12c205ba4d8e2de6685fdb9b5062952ea336 unchanged. Adds protected catalog.extend_attribute_options(text,text[],text[]) to existing catalog.attribute_definitions.allowed_options, compare expected/current/desired, append-only preserving existing option ordering and values, exact desired-state replay no audit, stale conflict, existing registration lock and paid entitlement, column-specific executor UPDATE policy and shared audit. No table, column, role, FK or alternate master added; type and previous options stay protected. Existing numbered SQL/tests untouched. Foundation and existing module-security-integration extended for new paired test, committed upgrade and observed races. Self-contained numbered fixture isolated by distinct role key and tenant IDs. Full integrated branch/PR/main CI not yet verified. 23 VERIFIED PROTOTYPE / 27 PARTIAL / 7 NOT IMPLEMENTED unchanged; retirement of used options, variant combination identity, locale/symbology and print lifecycle remain open. No production/legacy access.


## VERIFY-0134-MAIN / BUILD-0135-RETIREMENT — 2026-12-06
0134 VERIFIED_MAIN, exact main fb2f80fa7f6f2b6e682c3393a98789beb450c425, CI 47661155656 SUCCESS 86/86. 0135 candidate forward-ported in 070f438e312ce45b61187ae4138a474ba65332c8. Remote tree b1748c60ca917d456f4b36befc0fdb9743c7caf2 verified 135 contiguous unique numeric migration/test pairs (historical 0028 suffix difference is allowed by guard). Existing catalog.attribute_definitions gains subordinate retired_options array and shape/append-only guards; same canonical writer/lock/audit and active selector; no new relation. Six actual races and populated upgrade included, isolated 20 PASS, integrated CI not yet verified. Irreversible retirement is provisional, not approved final product policy. 23/27/7 unchanged. No production/legacy access. Branch creation showed no exact push run at observation; this checkpoint also touches workflow comment only to trigger independent CI without changing workflow semantics. Next inspect exact push run on this branch, all 86 jobs and guard, then policy gate and independent PR CI. No merge before valid gates.


## VERIFY-0136-MAIN / BUILD-0137-DIRECT-PRICE-SECURITY — 2026-12-06
- Exact main 8add2ce8ec05c5696a3f65c5a619a55f9858635d tree 099ef171c44e01d0a46138bfa88b89333da3f910, PR #91. Branch 47668873342, PR 47670222103, main 47671755430 each terminal SUCCESS 88/88, total 264 jobs; 176 head and 88 main checks fully enumerated green. Foundation 146152266136 167 PASS, 136 contiguous pairs, measured 134 base tables; COGS 146152265983 24 races; populated pricing 146152269731 exact all domain rows/relations and stale checkout denial, history/replay; races 146152269665 four real races; module-security 146152269664 58 PASS. 0136 VERIFIED_MAIN, no new relation or price master. Reconciles checkpoint 771c9f32b99074195812c3286e05deebcdd5cb28 and isolated evidence without merging those branches.
- Exact isolated 381dfc64e65bc8551e6eeee3642f16b928890155 CI 47672604572 terminal 3/3 SUCCESS; 146154962792 baseline expired/unpaid admits 5/5 vs fixed 0/5, paid 5/5, diagnostic committed revoke admits 5/5; strict 146154963161 0/5 and positive retries; populated 146154963013 preserves every prior domain row, relation ACL/RLS, prior policies and roles, both checkout replay IDs and public/private quotes. Forward-port both candidate SQL blobs 9d1ea30dda56f3e3da45c8c485d0974744480cc0 and ab509f174b9dae5a03674925b61c6df3ba0bb22a into one atomic 0137 transaction, no functional change; five restrictive runtime write policies, existing lock trigger body recheck, narrow EXECUTE/schema USAGE for existing constraint reader, no new role/table/price master. New paired test self-contained from unchanged 0136 fixture and successful probe; populated and strict races forwarded; fix shell wait_condition loop counter scope so per-case labels no longer overwritten. Historical numbered inputs unchanged. Foundation appends 0137 + reruns 0136; two new independent jobs expected 90. Integrated candidate UNVERIFIED, branch/PR/main gate required. No claim of commit-time or wall-clock expiry guarantee, final pricing policy or production readiness.
- 57 groups remain 23 VERIFIED PROTOTYPE / 27 PARTIAL / 7 NOT IMPLEMENTED (delta 0/0/0): advanced pricing remains partial because persistent selectable-basis formulas and automatic dependent/tier recalculation (including direct-writer governance and manual override), currency/rounding and stacking/VIP/channel decisions are not closed. No scope change, production, server or legacy DB access. Original PDF retrieved previously as text; full visual/historical review not completed. First assembly hit connector call limit; branch absent and main unchanged before split retry. Next verify exact 0137 branch guard, all jobs and key logs, independent PR and main; while CI runs, develop bounded persistent formula candidate without allocating further migration ID or introducing a parallel price master.


## VERIFY-0139-MAIN — 2026-12-07
- PR #94 merged with expected head 5a3b92da08b7e8f01004f6ffd6b6152044673694 and base f4849e8cc2254c95247424aac6c0e84f131b7c7a; branch 47773182247 and PR 47776130827 each 94/94 SUCCESS (188 distinct checks). Exact Main d472feada168669ace77294f3f652ba48f3b218e, tree f9cafc8370351daae4eddab913b30d6412016f7c identical to tested branch; Main push 47781915896 terminal SUCCESS 94/94 jobs and 94/94 unique checks, all exact SHA. Foundation 146502665937: migration guard 139 contiguous pairs, four guard tests, 173 PASS lines. Main 146502675652 and 146502675835 logs independently checked: opt-in product identity, four actual races, stale snapshot and direct mutation denial, committed reconnect, populated preservation of all prior rows/ACL/RLS/roles/policies and historical label/barcode/stock/price/order/reservation facts.
- 0139 adds one FORCE RLS dependent catalog.product_identity_attributes mapping; no duplicate master. Catalog group remains PARTIAL: existing products opt-in only, immutable identity, provisional 16 attributes, durable creation replay and signature performance not proved; barcode active selection and label lifecycle open. 57 groups = 23 VERIFIED PROTOTYPE / 27 PARTIAL / 7 NOT IMPLEMENTED (delta 0/0/0). AC-09/10 open. Next bounded operational barcode selector over 0066/0133, existing product/variant active flags and explicit catalog paid gate; keep historical projection, no new relation, no scanner precedence, retirement/reactivation, print or symbology policy. Main unprotected; no repository settings, legacy/server/production access or historical SQL changes. Issue #84 checkpoints 7476483906 and 7476605866.
