# NEXT_ACTIONS — مراحل بعدی به ترتیب

<!-- UPC_LATEST_CHECKPOINT -->
> Latest checkpoint: 0110 + BUILD-078/079 VERIFIED PROTOTYPE, main cd70148a70ab9528b6d977b06b47db04f62a1696, PR #53, branch/PR/main 58/58 SUCCESS; 110 pairs, 124 tables, 131 distinct foundation PASS, coverage 23/25/9. TEST-216 / REVIEW-080 / BUILD-080: immutable historical restore fixture CI wiring candidate; CI UNVERIFIED. Next exact branch CI; migration 0111 free; no production.
<!-- /UPC_LATEST_CHECKPOINT -->


1. تأیید اینکه اسناد اولیه و گزارش اقدامات به مخزن خصوصی commit شده‌اند؛ بررسی SHA و فهرست فایل‌ها.
2. در صورت لزوم اضافه‌کردن فایل‌های binary PDF/نمودار به مخزن فقط پس از بررسی privacy و ممنوعیت داده حساس. صرف وجود فایل در ZIP به معنی push آن نیست.
3. گرفتن تأیید مالک برای **صرفاً بررسی read-only** و دسترسی امن به سرویس‌های موجود.
4. دریافت اطلاعات نسخه MySQL/PostgreSQL، schema، table، PK/FK، index، trigger، job، view، حجم داده، mapping و منبع حقیقی هر موجودیت؛ بدون داده محرمانه.
5. ترسیم نقشه producer/consumer در ERPPlus، CommerceAI، storefront، اپ موبایل، CRM، پیام‌رسان‌ها، agentها و taskهای sync.
6. تولید `docs/CURRENT_INVENTORY.md`، `docs/CURRENT_DATA_MAP.md`، `docs/CURRENT_SYNC_MAP.md` و `docs/OPEN_QUESTIONS.md` با شواهد.
7. نوشتن ADR و ERD نهایی برای بررسی و تأیید، **بدون ایجاد جدول یا تغییر تولید**.
8. بعد از تأیید طراحی، staging و تست مهاجرت و بازگشت مطابق MASTER_PLAN.

**بعد از هر اقدام**: WORK_LOG append، PROJECT_STATE و NEXT_ACTIONS به‌روز، و commit ثبت شود. از کار تکراری جلوگیری کن؛ پیش از هر عمل، وضعیت فعلی را دوباره بررسی کن.

## Current checkpoint INV-001 — supersedes items 1–3 status above
- [x] Verify initial GitHub files and commit history (starting HEAD `503273567150bcf85893723085b145718956db37`).
- [ ] Optional archive: deferred; not a prerequisite for read-only inventory.
- [x] Owner authorizes read-only discovery in current request; actual secure access still unverified.
- [ ] First exact action: discover authorized ERPPlus/CommerceAI source repositories and available read-only DB connection or sanitized metadata exports. Confirm target engines/databases and scope before querying; no production changes, no secrets/PII. Then proceed with items 4–8 in order. Do not create tables/code or finalize mappings without evidence and owner approval.

## Current checkpoint INV-002 (latest)
- [x] Repository verification and read-only authorization.
- [x] Source repo discovery and preliminary inventory/data/sync map at pinned source commits; docs under docs/CURRENT_*.md and OPEN_QUESTIONS.md.
- [ ] BLOCKED — both authorized remote devices offline. First exact next action: connect an authorized device with access or receive sanitized metadata exports; verify actual ERPPlus engine (code SQL Server, initial statement MySQL), Commerce engine/version and target DB; prefer existing replica/backup or existing read-only account. Do not change server/DB access settings without approval.
- [ ] Collect metadata only: table/column/type, PK/FK, unique/index, views/triggers/jobs, RLS/grants and estimated volume, no secrets or business rows; timeouts and load limits. Compare live evidence with pinned code and map source ownership, tenant/store and field semantics, then identify actual duplicate risk. Complete maps with evidence.
- [ ] Inventory remaining producers/consumers and active sync. Propose ADR/ERD for owner approval after inventory; staging/migration only after gates. Never disable sync or modify live systems in this phase.
- [ ] Original binary archive optional, deferred.


## Checkpoint INV-003 — GitHub-only work is unblocked
- [x] Read original code evidence directly from GitHub and write `docs/GITHUB_ONLY_DISCOVERY_PLAN.md` (`05bff1977c2a8b61c18a1b8978fd80a8ef29fd90`).
- [ ] **Next action now**: inspect Customer/BusinessPartner entities, Commerce Customer API/upsert, ERP CRM mapping, EF migrations; write `docs/CUSTOMER_SOURCE_AUDIT.md` with precise code anchors.
- [ ] Then catalog/variant/price/inventory source audit; IAM/modules; orders/accounting; conceptual ERD and decisions.
- [ ] Live database metadata verification remains a later gate before migration. **Do not require or repeatedly request Desktop Commander for source audit.**
- [ ] Update WORK_LOG, PROJECT_STATE and this file after every action; commit and verify SHA.

## Checkpoint DESIGN-001 — newest priority / owner correction
- [x] Registered requirement-first redesign brief `docs/TARGET_ARCHITECTURE_REQUIREMENTS_FIRST_FA.md`; original legacy analysis remains **only migration evidence**.
- [ ] **NEXT ACTION**: create **new greenfield conceptual target ERD** from the approved business invariants, then draft table dictionary/tenant scope/PK-FK/RLS/uniqueness and ask owner to approve. Do NOT copy current EF tables by default.
- [ ] Legacy source audits may proceed as parallel **migration mapping**, not as gate for defining the proposed target. Live database inventory is required later for safe migration, not to start architecture design.
- [ ] Keep reports/decisions logged after every step. No actual DDL or production changes.

## Checkpoint DESIGN-002 — newest
- [x] Create **new requirements-first** proposed conceptual ERD: `docs/TARGET_ERD_V0_FA.md`.
- [ ] **NEXT:** review draft with owner; amend proposed schema and record choices. No legacy-schema cloning and no server dependency for this stage.
- [ ] Once approved, create precise PK/FK/unique/RLS table dictionary and first versioned staging migration code; legacy mapping, reconciliation and live metadata verification only as migration gates.

## Checkpoint DESIGN-003 — current; overrides prior sequence
- [x] Verify current repository and requirements; record owner D-013.
- [ ] Implement first isolated SQL migration (core tenant/user, membership, canonical customer + identifiers, tenant-aware FK/RLS) and tests. Use only disposable GitHub-hosted PostgreSQL, no legacy endpoints/secrets.
- [ ] Verify CI evidence; then IAM permissions/modules, catalog/pricing, stock ledger/reservations, order/payment/finance, content/outbox/audit/backup and integration tests in incremental migrations.
- [ ] Final design review, isolation/load/recovery tests, migration/rollback plan and owner approval before any legacy transfer. Do not access legacy now.

## Checkpoint BUILD-001 — current
- [x] Author first isolated foundation migration and synthetic acceptance tests; CI definition included if accepted by GitHub.
- [ ] First: verify actual GitHub Actions run and job logs for BUILD-001, record exact run/SHA and pass/fail; no PASS claim until evidence. Fix failures without touching legacy.
- [ ] Harden non-superuser function ownership, verified identity linking/ambiguity and concurrency, RLS write/permissions/audit; add IAM roles and approved module grants; then catalog/price, stock, order/payment/finance, content/outbox/backup and integration/recovery/load tests.
- [ ] Final review and owner approval only after isolated tests and migration/rollback plan; legacy remains entirely outside current scope.

## TEST-001 — current
- [x] Verify committed SQL and CI trigger, observe both unsuccessful runs.
- [ ] Inspect GitHub Actions run 45404619911 summary, fix confirmed issue, verify isolated PostgreSQL tests. No additional retry without evidence; no legacy or production access.
- [ ] After foundation passes, continue BUILD-001 domain checklist.

## TEST-002 — current
- [x] Retry after owner changed visibility; GitHub runner initialized.
- [ ] Read final run 45404619911 attempt 3 and job logs; fix demonstrated failures or proceed with foundation hardening and IAM on PASS.

## TEST-003 — current
- [x] Foundation CI passed; logs and code SHA verified.
- [ ] Next: harden SECURITY DEFINER ownership, add tenant IAM and module approvals with negative tests and rerun all migrations and tests. Then remaining domains as BUILD-001 checklist. Keep all data synthetic and CI isolated.

## BUILD-002 — current
- [x] Author incremental IAM/module approval SQL and tests; harden function owners.
- [ ] First: verify BUILD-002 CI logs for all migrations/tests; fix any failure and document result.
- [ ] Enforce IAM/module checks on CRM reads/writes and subsequent domains; add verified identity linking/concurrency and RLS write tests. Then catalog/price and remaining domains. Approval request workflow, delegated access and audited superadmin access remain open.

## TEST-004 — current
- [x] BUILD-002 CI confirmed PASS for both migrations and both test suites.
- [ ] Next: enforce permission and module gates on CRM and test allowed/denied calls, revocation, cross-tenant write; strengthen identity linking/concurrency. Then catalog/price and other domains. No legacy access.

## BUILD-003 — current
- [x] Implement CRM read/write module/permission gates and verified link; add two-session test.
- [ ] Verify all regression and concurrency tests in CI; fix demonstrated failures. Then catalog/product variants/price entries with tenant constraints and permissions. Audit, verification workflow and final security review remain open.

## FIX-001 — current
- [x] Correct observed test delimiter error.
- [ ] Verify new full CI run; do not claim PASS until logs confirmed. Then catalog as BUILD-003 checklist.

## TEST-005 — current
- [x] Verify full regression and concurrent resolution; all PASS.
- [ ] Next: implement catalog product, variants, categories, product-category and price model; test isolation, uniqueness, temporal non-overlap and IAM/module enforcement. Then inventory/sales and other domains; no legacy access.

## BUILD-004 — current
- [x] Implement canonical catalog and pricing SQL plus acceptance tests.
- [ ] Verify 0001–0004 regression and concurrency CI; fix observed failures. Then inventory warehouses, append-only stock ledger and reservations, derived balances; catalog media/hierarchy and pricing policy remain pending.

## TEST-006 — current
- [x] Verify full catalog, CRM, IAM, foundation and concurrent identity regression; all PASS.
- [ ] Next: implement inventory warehouses, append-only stock ledger, reservations and derived balances. Use tenant-aware FK to catalog. Test idempotency, oversell, concurrency and module/permission gates. Then orders/payment/finance and remaining domains; catalog hierarchy, media, pricing policies and final security review remain open. No legacy access.

## BUILD-005 — current
- [x] Author stock ledger, warehouses, reservations and derived balances; CI negative/concurrent tests.
- [ ] Verify full regression and inventory contention tests, fix demonstrated failures. Then implement sales order and payment core linked to canonical customer/catalog/reservations; finance/returns/transfer/valuation and other domains pending. No legacy access.

## TEST-007 — current
- [x] Verify all five migrations, regression suites and both concurrency suites; all PASS.
- [ ] Next: implement canonical sales order, order lines and payment records with tenant-aware customer/catalog/reservation FKs, price snapshots, atomic state transitions and idempotency; test checkout and duplicate payment. Then returns/finance, catalog media/hierarchy, inventory transfers/valuation and remaining domains. No legacy access or deployment.

## BUILD-006 — current
- [x] Author canonical physical checkout, order lines, capture records, derived totals and lifecycle tests.
- [ ] Verify full regression CI; fix demonstrated failures. Then concurrent checkout/capture tests, refund/late-capture recovery and finance; digital/service delivery, tax/shipping/discount and audit remain open. No legacy access.

## TEST-008 — current
- [x] Verify six migrations and eight regression suites; all PASS.
- [ ] Next: add concurrent checkout and capture duplicate tests; then design refund/late payment reconciliation and tenant finance journal; digital/service checkout, payment verification service and remaining domains pending. No legacy access or deployment.

## BUILD-007 — current
- [x] Author full return/refund, late full capture review and concurrent sales tests.
- [ ] Verify CI including actual sales contention. Fix demonstrated errors. Next tenant double-entry finance journal with canonical capture/refund source linkage; partial returns/refunds, reconciliation inbox and remaining domains pending.

## FIX-002 — current
- [x] Fix observed duplicate synthetic role grants in sales race setup.
- [ ] Verify full CI and actual checkout/capture contention; then finance journal.

## TEST-009 — current
- [x] Verify all seven migrations and ten test suites; actual sales concurrency PASS.
- [ ] Next: implement tenant chart of accounts, balanced immutable journals and verified capture/refund posting links. Preserve separation from platform billing. Then remaining finance workflows, reconciliation, content, ops and backup; no legacy access.

## BUILD-008 — current
- [x] Author chart of accounts, double-entry journals, source postings and negative tests.
- [ ] Verify full regression and finance test logs, fix demonstrated failures. Then fiscal period/recognition policy, platform subscription billing separate, remaining catalog/CRM/content/ops/backup/API domains. No legacy access.

## TEST-010 — current
- [x] Verify all eight migrations, eleven test suites and cleanup; all PASS.
- [ ] Next: extend accounting lifecycle with fiscal periods/closing and recognition policy as provisional, then independent platform subscription/invoice/payment billing; no posting tenant sales into platform revenue. Add relevant negative/concurrency tests. Then remaining CRM/catalog/content/ops/backup/API and production readiness gates. No legacy access or deployment.

## BUILD-009 — current
- [x] Implement period gate and recognition/refund lifecycle, tests.
- [ ] Verify CI then separate subscription billing. Fiscal policy and period closing workflow remain provisional.

## TEST-011 — current
- [x] Verify nine migrations and twelve suites; all PASS.
- [ ] Next: platform subscription terms, non-overlapping invoice service periods, verified payment and isolated billing permissions, tenant own read-only visibility. No automatic grant of modules; approved module decisions remain sole entitlement. Then remaining content/ops/backup/API domains. Accounting policies remain provisional.

## BUILD-010 — current
- [x] Implement separate subscription terms, invoices and verified billing receipts; tests.
- [ ] Verify full CI then complete CRM interactions, catalog media/category hierarchy and tenant content, before ops/outbox/backup/API. Platform billing lifecycle and accounting policy remain provisional.


## Checkpoint REQ-015 — newest next actions, supersedes previous priorities
- [x] Inspect latest repo (as of baseline BUILD-009) and existing prototypes for duplicate schema; add owner-requested legal/partners/org/user settings + Commerce-only visitor/source tracking design in `docs/TENANT_IDENTITY_VISITOR_ATTRIBUTION_FA.md`.
- [x] Extend target ERD, master plan, AGENTS and decisions; note **public** repository and no real personal data allowed.
- [ ] **First** verify 0009 run on GitHub Actions and test logs (if workflow quota prevents, record blocker; do not label PASS).
- [ ] In next versioned migration after 0009, implement scoped tenant legal profile, partner/representative and organization/user setting entities with composite FK, RLS, permissions and negative tests; reuse existing Tenants/Users/Memberships.
- [ ] Implement real Commerce entitlement/purchase **AND** superadmin module approval check; source-of-truth for entitlement must be independent of a second module-enabled flag.
- [ ] Add visitor sessions/events (consent, privacy, retention, bot filtering, tenant-safe attribution) and link verified traffic/CRM channels to existing `crm.customers` without creating duplicate Customers. Add isolation, non-entitled tenant, cross-store same-customer, and conversion tests.
- [ ] Build eventual API/dashboard by tenant: visitor source/UTM/campaign, conversion, orders, legal info, partners, users and settings with auditable export.
- [ ] CI/load/security tests with synthetic data; no legacy/production modifications or access. After **each action** append WORK_LOG and update state/next actions with remote commits.

## TEST-012 — current (supersedes REQ-015 stale test status, not its scope)
- [x] Verify 0009 and 0010 CI: runs 45413678605 and 45414085343, all 13 suites PASS at latest tested code.
- [ ] Next migration 0011: implement D-014/REQ-015 legal tenant dossier, stakeholder/representative records, addresses and constrained tenant/membership settings with tenant-safe FK, RLS, synthetic tests; preserve existing canonical Tenants/Users/Customers.
- [ ] Explicit Commerce paid entitlement tied to verified billing and separately approved module; then consent-aware sessions/events, customer acquisition and order attribution. No inferred entitlement from generic subscription; no real personal data. Then CRM/catalog/content/ops/outbox/backup/API and performance/security review. No legacy access/deployment.

## BUILD-011 — current
- [x] Implement five dependent dossier/settings tables and shared audit metadata, tests.
- [ ] Verify full CI; then explicit Commerce purchase entitlement plus approved module, privacy-aware visits and attribution. Legal vault, platform audit access, ownership validation and complete audit coverage pending.

## TEST-013 — current
- [x] Verify full 11 migration/14 suite CI; all PASS.
- [ ] Next explicit paid Commerce entitlement sourced from verified platform billing and independent approved module gate. Then privacy-aware visitor sessions/events, verified customer source and order attribution. Complete legal dossier verification/vault/audit later; no real personal data, legacy access or deployment.

## BUILD-012 — current
- [x] Author explicit paid Commerce entitlement and approval gate, tests.
- [ ] Verify CI then add consent-aware visitor sessions/events and verified acquisition attribution using canonical CRM customer. No real tracking or legacy access.

## TEST-014 — current
- [x] Verify all 12 migrations and 15 suites; PASS.
- [ ] Next migration 0013: consent-aware visitor sessions/events with Commerce eligibility, trusted collector, tenant isolation, idempotency, retention and synthetic tests. Then verified customer acquisition and order attribution, no duplicate customers. No real data, legacy access or deployment.

## BUILD-013 — current
- [x] Author paid/approved consented visitor sessions/events and derived source reports.
- [ ] Verify CI then verified customer acquisition and order attribution; design privacy-safe retention and consent evidence, multi-site and load tests. No actual visitor tracking, legacy access or deployment.


## Checkpoint REQ-016 — most recent action list (supersedes earlier scope and old web-only plan)
- [x] Verify existing product pricing and app-model status in GitHub. Price lists/temporal entries exist; automatic multi-price customer/quantity/channel resolver not implemented. No app analytics SQL found in migrations reviewed.
- [x] Add complete app install/distribution/first-open/visitor/attribution/quality and cross-channel reporting requirements, plus multi-price scenarios in `docs/APP_ANALYTICS_MULTI_PRICE_FA.md`, with appendages to AGENTS, TARGET_ERD, MASTER_PLAN, WEB ATTRIBUTION design and D-015.
- [ ] **NEXT EXACT ACTION**: verify 0012 Commerce entitlement SQL tests and GitHub Actions evidence (do not claim PASS without it).
- [ ] Check for any newly added migrations before writing next numbered SQL; avoid duplicate schema under concurrent work.
- [ ] Implement unified `analytics.sessions` and `analytics.events` for web and apps, tenant/app eligibility, consent, first-open/install references, official marketplace aggregates and customer-source linkage (same CRM customer, no duplicate Users/Customers/Orders). Incremental migrations + synthetic tests and meaningful privacy limits.
- [ ] Add `platform.applications`/`app_releases` only after verifying no equivalent registry; consider multi-tenant application ownership with explicit scope.
- [ ] Build price selection from **existing** `catalog.price_lists` and `catalog.price_entries`: client groups, wholesale/VIP/retail, contract, channel/app/site, quantity tiers, valid periods, currency and checkout consistency. New rules/child relations only where necessary, no parallel price master.
- [ ] Report app/download/active user/conversion per tenant to superadmin and authorized tenant admin; downloads from stores as externally sourced aggregate, not inferred from app opens. Test cross-tenant denial, consent/retention, dedupe, pricing conflict and concurrent checkout. No real data, legacy access or deployment.
- [ ] Commit WORK_LOG, PROJECT_STATE and NEXT_ACTIONS after each action and verify SHA.

## TEST-015 — current (D-015/REQ-016)
- [x] Verify 13 migrations/16 suites, including 0012 and 0013; PASS.
- [ ] Read docs/APP_ANALYTICS_MULTI_PRICE_FA.md and migrate/generalize 0013 tables into shared analytics.sessions/events. Separate app paid entitlement plus approval, scoped registry/releases, installs/first_open and distribution reports; synthetic tests. No parallel masters.
- [ ] Verified customer/order attribution, consent and retention; extend existing catalog price lists/entries with audience/channel/quantity resolution and server checkout enforcement. No second price master. Then remaining CRM/catalog/content/ops/backup/API and security/performance. No real data or legacy access.

## BUILD-014 — current
- [x] Implement shared analytics and app installation/registry foundation, tests.
- [ ] Verify CI and actual logs; then official distribution reports with independent source metrics and idempotency; verified customer/order attribution and price resolver using existing price lists. Shared apps, privacy, quality metrics and load tests remain pending. No real data or legacy access.

## TEST-016 — current
- [x] Verify 14 migrations, 17 suites including shared analytics and previous concurrency tests; PASS.
- [ ] Next: official app distribution report ingestion with provider provenance, tenant/app/release scope, exact idempotency, explicit unknown vs zero and distinct market metric definitions. No fabricated download statistics or user-level inference. Then verified acquisition/order attribution and existing price list audience/channel/quantity resolution and checkout checks. Shared app assignment, quality telemetry, consent/retention scheduler and load tests remain pending. No legacy/production access.

## BUILD-015 — current
- [x] Author official distribution aggregate schema/import API and tests.
- [ ] Verify full CI including parallel content/CRM changes; resolve duplicate numeric migration prefix by coordination before deployment. Then verified customer/order attribution using existing CRM consent/session references; authorized price list resolution. Actual provider connectors, coverage and reconciliation pending. No real data or legacy access.

## TEST-017 — current
- [x] Verify distribution and integrated regression, including 0013_content_crm_engagement and all 3 concurrency suites; 19 suites PASS at af330fdd8dbc2b07175bea1e68ae1cb70a8e10f2.
- [ ] Reconcile unique migration identifiers with parallel work before production migration tracking; do not overwrite or delete other contributor changes.
- [ ] Implement verified customer acquisition and order attribution from shared analytics sessions, canonical CRM and sales, with consent/retention and no duplicate master; inspect current tree for overlapping parallel work first. Then existing price list audience/channel/quantity resolution and checkout enforcement. Provider adapters and ownership verification, coverage matrix, shared apps, quality metrics, privacy scheduling and load/security review remain pending. No real data or legacy access.


## Checkpoint SOURCE-004 / BUILD-013..015 — MOST RECENT (supersedes prior outdated TODOs)
- [x] GitHub-only read of source models from both legacy repos; **182 ERPPlus, 52 CommerceAI EF DbSets** inventoried. No old DB reads or writes.
- [x] Add full source declaration register, pinned sample field evidence and **57 canonical target table groups** in `docs/LEGACY_DBSET_COVERAGE_2026-11-24.md`, `docs/SOURCE_FIELD_EVIDENCE_FA.md`, `docs/CANONICAL_TARGET_TABLE_DICTIONARY_V1_FA.md`.
- [x] Author 0013 (content/CRM, 5 tables + tests), 0014 (catalog/media/volume pricing, 6 tables + tests), 0015 (HR/payroll/commission, 7 tables + tests). **No test PASS claim yet**.
- [ ] **IMMEDIATE ACTION:** read latest GitHub main/CI Actions results for **0012–0015**, obtain exact run/job/SHA evidence. Fix any observed migration/test failures before writing more overlapping SQL; don't assume public repo => Actions quota available. If CI inaccessible, label UNVERIFIED, not PASS.
- [ ] Verify security/tenant isolation, module authorization, FK, encrypted CRM messages, HR privacy, price-tier quote vs actual checkout. Check existing 0014 quantities selection does not implicitly authorize VIP/wholesale price list.
- [ ] Complete remaining source field/relationship inventory (the 234 DbSet enumeration is name coverage, not field completeness) and raw-SQL/file/job storage discovery from GitHub code only, no live database.
- [ ] Next independent canonical business domains (in order, not parallel duplications): supplier/purchasing & warehouse transfers/lot/serial/cost; shipping/promotion/tax/invoices; receivables/bank/cheques/installments; CRM knowledge/articles/SEO/notifications; AI jobs/usage credits; integration market price observations/workflow; app/web analytics, tenant backup/restore and admin metrics.
- [ ] After each domain, write versioned migration + synthetic acceptance/negative/concurrent tests, update mapping; preserve prior tables and do not copy legacy EF models blindly.
- [ ] Require final owner approval, migration/rollback and staging isolation/load/recovery tests before any transfer of old data. Don't touch existing servers or databases or request Desktop Commander.
- [ ] Update WORK_LOG, PROJECT_STATE, NEXT_ACTIONS, CHANGELOG after each action and verify GitHub commit SHAs.

## BUILD-016 — current
- [x] Verify parallel catalog/HR baseline runtime (21 suites PASS); implement verified acquisition and order attribution on current canonical masters.
- [ ] Verify current full CI, fix observed errors; then inspect existing price tiers and implement authorized list resolution and checkout integration, and remaining D-016 procurement/warehouse, banking, shipping, AI/ops domains. Coordinate migration prefix collisions and privacy scheduler; no operational access.


## Checkpoint PRICE-017 — LATEST, takes precedence on catalog pricing
- [x] Reopen source 0004, 0014 and handoff; confirm existing single canonical price list+entries and authored quantity tiers.
- [x] Register owner's 4 categories **original / discounted / colleague / wholesale** in new design `docs/FOUR_PRODUCT_PRICE_TYPES_FA.md`, AGENTS D-017, DECISIONS, ERD and MASTER_PLAN. No price master duplication.
- [ ] **Immediate gate**: get exact GitHub Actions CI evidence for migrations 0012–0015 (including 0013–0015 tests) and fix demonstrated failures; if unable mark UNVERIFIED.
- [ ] Next incremental implementation: bootstrap 4 standard tenant price lists, validate discount <= original with identical currency/variant/validity, implement wholesale quantity threshold, colleague entitlement, deny public reading private price lists and prevent client-controlled list id escalation. Use only existing `catalog.price_lists`, `catalog.price_entries`, `catalog.price_quantity_tiers`.
- [ ] Test ordinary guest view (original struck-through when discount), colleague and wholesale authorization, expired discounts, invalid price, tenant isolation, quantity thresholds, concurrency and checkout server-side price recalculation + immutable order price snapshot.
- [ ] No Desktop Commander, old DB, old repos writes or production server changes; record actual tests/commits after every action.

## TEST-019 — current (D-017/PRICE-017)
- [x] Verify latest 19 migration files/22 suites including attribution, HR and catalog; PASS.
- [ ] Read docs/FOUR_PRODUCT_PRICE_TYPES_FA.md, D-017, and current pricing and checkout SQL; implement original, discounted, colleague, wholesale categories in existing price lists, authorization, discount consistency, deterministic quantity selection and server checkout snapshot; prevent direct private-price exposure. No duplicate price master. Recheck main before edits.
- [ ] Positive app attribution and end-to-end checkout, authenticated messenger sources, consent revocation when CRM disabled, privacy scheduler, anonymized aggregates; then remaining D-016 procurement, transfers, costing, fiscal invoices, banking, AI/integrations/ops. Coordinate duplicate migration prefixes before deployment. No production access or real data.

## BUILD-017 — current
- [x] Author four-price controls, resolver and line checkout snapshot, tests.
- [ ] Verify CI; add actual concurrency price/eligibility and mixed standard cart/paid channels tests, inspect private price bypasses and remove legacy retail compatibility before production. Then remaining D-016 domains.

## TEST-020 — current
- [x] Verify four-price migration and all 23 suites; PASS.
- [ ] Harden 0017: mixed-list carts, paid web/app checkout, discount and eligibility expiration/currency tests, direct private list/entry/tier access and service capability boundary, concurrent price/eligibility mutation vs checkout with lock-order review. Replace legacy retail fixtures and remove legacy fallback; validate bootstrap/upgrade constraints without relying on unmapped superuser. No customer-facing API until trusted authentication and row access review.
- [ ] Then suppliers and purchasing, warehouse transfers/lot/serial/cost, shipping/promotion/tax/invoicing, banking/installments, AI/ops/backup/API. Coordinate duplicate migration identifiers. No operational access or deployment.

## BUILD-018 — current
- [x] Author original-only checkout, separate channel capabilities, bootstrap validation, lock-first pricing, mixed cart/expiry and race tests.
- [ ] Verify all CI and fix observed failures; then canonical counterparties/supplier purchasing and goods receipt into existing stock ledger. Review payable accounting and remaining D-016 domains. No deployment.

## TEST-021 — current
- [x] Verify 0018 and complete regression: 25 suites PASS, actual two competing price/eligibility checkout locks observed. Removed retail checkout bypass; synthetic fixtures updated, paid app/web tested.
- [ ] Next inspect current tree and D-016 source evidence/dictionary, design one canonical tenant counterparty/supplier relationship without copying customer master; purchase orders and lines, idempotent goods receipts into existing inventory.stock_ledger. Provisional full receipt and explicit payable/accounting policy; test cross-tenant and concurrent receipts. Then transfers/lots/cost, shipping/tax/invoices, banking/AI/ops/backups/API. Coordinate duplicate migration IDs and production gates; no real data or operational access.

## BUILD-019 — current
- [x] Author counterparty/purchase commitment/full receipt, stock movement integration and actual receipt race test.
- [ ] Verify full CI, fix failures; then supplier invoice, payable/settlement accounting via existing journal, cost valuation and partial receipt lifecycle. No deployment, real data or legacy access.

## TEST-022 — current
- [x] Verify 0019 and full regression; 27 suites PASS, actual concurrent receipt lock and exactly one movement observed.
- [ ] Next inspect latest tree and D-016 dictionary/evidence. Implement verified supplier invoice linked to canonical received purchase, no duplicate party/product/stock master; unique invoice ref, derived payable balance and balanced journal recognition, idempotent settlement and period/account checks. Separate physical receipt from invoice/financial liability. Provisional single full invoice/payment if appropriate, no actual money or production access.
- [ ] Extend partial receipts/returns, cost valuation, transfers/lot/serial/expiry, shipping/promotions/tax/invoicing, bank/cheques/installments, AI/ops/backup/API. Coordinate migration IDs, authenticated service and full security/performance/rollback review.

## BUILD-020 — current
- [x] Author supplier invoice, settlement and derived payable, atomic journal tests.
- [ ] Verify CI, fix failures. Add concurrent settlement and closed-period settlement tests, then transfers and valuation/lot/serial, partial receipts and returns. Accounting policy, bank verification and real deployment remain pending.

## TEST-023 — current
- [x] Verify 0020 and all prior regressions: 28 suites PASS, including five previous concurrency suites.
- [ ] Add actual competing supplier settlement race (distinct refs, overpay denial, exact retry), closed-period settlement rollback and account mapping review. No actual disbursement. Then implement interwarehouse transfers through existing stock ledger, traceability and valuation, partial receipt/returns. Continue tax/shipping, banking/cheques/installments, AI/ops/backups/API and coordinated migration IDs, service authentication, security/performance and rollback review. No production access or real data.

## BUILD-021 — current
- [x] Author atomic interwarehouse transfer and supplier settlement hardening, tests.
- [ ] Verify all CI; then actual concurrent transfer vs reserve/transfer, cost valuation and lot/serial/expiry integration with all existing stock mutation paths. Transit/approval and bank account mapping remain pending. No deployment.

## TEST-024 — current
- [x] Verify 0021 and all previous regressions; 30 suites PASS including six actual concurrency suites. Competing supplier settlement rejected without duplicate payment/journal.
- [ ] Next exercise concurrent transfer versus reservation/transfer and opposite direction lock ordering. Then design canonical lot/serial/expiry traceability integrated with receipt, reservation, sale, return, adjustment and transfer; costing and COGS via existing journal. No second stock master. Transit/approval, partial receipts/returns, bank account semantic mapping, tax/shipping, banking/cheques/installments, AI/ops/backups/API and unique migration identifiers pending. No real data or deployment.

## BUILD-022 — current
- [x] Author traceability foundation and transfer/reserve concurrency tests.
- [ ] Verify CI; then integrate trace-aware receipts, reservations/fulfillment, return and transfer with same ledger; add expiry/FEFO and cost layers, actual serial contention and lock order tests. Tracked variants currently fail closed for unadapted paths. No real data or deployment.

## FIX-003 — current
- [ ] Verify rerun including inventory/transfer races; do not mark BUILD-022 passed until logs confirm. Trace-aware receipt/reservation/fulfillment/return/transfer still pending.

## TEST-025 — current
- [x] Verify 0022, FIX-003 and full regression; 32 suites PASS including competing transfer/reserve and reverse transfers.
- [ ] Next implement trace-aware purchase receipts and atomic transfers with exact lot/serial ledger provenance, then trace allocations in reservations/checkout/fulfillment and returns. Test expired stock, duplicate serial contention, rollback and lock order across variants. FEFO and costing/COGS follow; no parallel inventory master. Review tenant scoping, privileged bootstrap, transit, partial receiving and all remaining D-016 domains. No operational access, real data or deployment.

## BUILD-023 — current
- [x] Author trace-aware receipt and transfer allocation in existing relations.
- [ ] Verify full CI; then dedicated concurrent serial receipt/transfer and trace reservations, fulfillment/returns, FEFO and cost. No production changes.

## TEST-026 — current
- [x] Verify 0023 and all regressions: 33 suites PASS, seven previous concurrency suites.
- [ ] Next tracked reservation allocation, checkout/fulfillment and return with exact lot/serial movement provenance, expiry handling and FEFO. Add tracked serial contention tests. Then valuation/COGS and remaining D-016 domains; full receipt only, no transit/partial receiving or historical backfill yet. No operational access, real data or deployment.

## BUILD-024 — current
- [x] Author tracked allocation and sale/return lifecycle; update prior trace tests.
- [ ] Verify full CI, fix failures; add actual competing tracked serial reservation and receipt races, then valuation/COGS and remaining domains. No real data or deployment.

## FIX-004 — current
- [ ] Verify 0024 rerun, including tracked sales and prior regressions. First run failed before tests; not yet certified.

## FIX-005 — current
- [ ] Verify third full CI attempt including 0024 and previous return/refund tests. No production changes.

## TEST-027 — current
- [x] Verify 0024 with FIX-004/FIX-005; 34 suites PASS. FEFO and tracked sale/return lifecycle enabled in synthetic tests.
- [ ] Add actual competing tracked serial reservation and receipt/transfer races; align total order allocation limit with return normalization cap (1000 total vs per-reservation), cover expiry/permissions/rollback. Then implement cost layers and valuation FIFO/weighted average, journal COGS and reversal, without duplicate stock. Partial/damaged/expired returns, historical migration, transit, additional D-016 domains and unique migration IDs, production review remain pending. No operational access or real data.

## TEST-028 candidate — current
- [x] Author three tracked serial contention tests.
- [ ] Verify CI and fix failures; align total checkout allocation cap with return normalization (1000), then cost valuation and journal COGS; no duplicate inventory. Partial/damaged returns and production review pending.

## TEST-028 — current
- [x] Verify dedicated serial concurrency and full regression; 35 suites PASS.
- [ ] Align total tracked checkout allocation cap with return normalization cap (1000), with boundary regression. Then cost valuation using existing stock ledger and journal: explicit FIFO/weighted average policy, cost provenance, COGS and reversals. No duplicate inventory master. Partial/damaged/expired returns, historical migration, transit, remaining D-016 domains, unique migration IDs and production review pending. No real data or deployment.

## BUILD-025 — current
- [x] Author total checkout allocation cap, boundary and rollback test, receipt cost provenance view, provisional valuation design.
- [ ] Verify CI. Then implement actual opt-in FIFO and moving weighted-average cost layers/allocation and journal COGS, handling cost provenance and transfer/return. Do not equate receipt cost evidence with stock valuation. Review accounting policy, opening/adjustment costs, partial/damaged returns, security and concurrency; no operational access.

## TEST-029 — current
- [x] Verify allocation boundary and receipt cost evidence; all 36 suites PASS.
- [ ] Implement opt-in FIFO and moving weighted average using canonical stock movements and immutable cost provenance, staged synthetic tests. Address transfers, returns, invoice timing and balanced journal COGS, rounding and unknown cost; no duplicate inventory. Accounting policy provisional pending approval. Remaining lifecycle and D-016 domains, migration IDs and production security review pending. No real data or deployment.


## BUILD-026A — current
- [x] Author restricted valuation preview and synthetic acceptance test.
- [ ] Verify exact GitHub CI run; fix failures. Next persist opt-in policy and immutable cost allocations, integrate lifecycle and balanced COGS/reversal. Preview must not be treated as accounting truth. No production access.


## TEST-030 / BUILD-026B — current
- [x] Verify 0026 all 37 suites; author immutable experimental policy and tests.
- [ ] Verify 0027 CI and repair. Then implement immutable cost allocations with canonical movement FKs, actual opt-in lifecycle guards, transfer/return and balanced COGS. No production access.


## TEST-031 / BUILD-026C — current
- [x] Verify 0027 and 38 suites; author canonical movement cost capture and tests.
- [ ] Verify 0028 CI, repair failures. Next FIFO receipt-level allocation provenance and COGS journal/reversal with matched inventory accounts, lifecycle guards and concurrent capture tests. No production access.


## TEST-032 / BUILD-026D — current
- [x] Verify 0028 and 39 suites; author FIFO receipt provenance and tests.
- [ ] Verify 0029 CI, repair. Next explicit COGS journal with source FK, matched inventory account and fiscal gate, then reversal, transfers and concurrency. No production access.


## FIX-006 — current
- [x] Diagnose CI failure and correct conflicting fixture aliases without weakening assertions.
- [ ] Verify new CI SHA, all 32 SQL + eight concurrency suites; repair any failure before COGS migration. No operational access.


## TEST-033 / BUILD-026E — current
- [x] Verify FIX-006 and 40 suites; author FIFO COGS posting and tests.
- [ ] Verify 0030 CI, repair. Then full sellable return reversal (no unbalanced asset), moving average, transfer and concurrent posting; no production access.


## FIX-007 / MIG-ID-001 — current (canonical IDs supersede historical numbering)
- [x] Diagnose failed COGS migration, correct delimiter, normalize migration/test IDs and add CI guard.
- [ ] Verify exact new CI SHA: guard (4 unit tests), 33 SQL suites and 8 concurrency suites. Fix any failure first. COGS now 0033; next new migration 0034. Then continue return reversal, moving-average posting, transfer valuation and lifecycle/concurrency. No production access.


## FIX-008 — current
- [x] Verify renumbered tree and repair actual delimiter after read-back detected replacement escaping.
- [ ] Check CI for latest exact SHA (33 SQL, eight concurrency, four guard tests). Record outcome. Next 0034 only after full PASS.


## TEST-034 / TEST-035 candidate — current
- [x] Verify FIX-008, renumbering guard and all 41 SQL/concurrency suites; add dedicated concurrent cost capture/COGS posting tests.
- [ ] Verify exact new CI SHA (33 migrations, 33 SQL + nine concurrency suites, four guard unit tests); fix failures. Next canonical 0034: return cost and journal reversal, then moving-average posting, transfer valuation and lifecycle guard. No production access.


## TEST-035 / BUILD-026F — current
- [x] Verify concurrent cost capture/COGS; author canonical 0034 full return reversal and tests.
- [ ] Verify exact new CI (34 SQL, nine concurrency, four guard unit tests), fix failures. Next integrate returned stock cost into replay with original receipt provenance, moving average, transfers and lifecycle guards. No production access.


## FIX-009 — current
- [x] Diagnose failed return reversal test and remove ambiguous PL/pgSQL variable without weakening tests.
- [ ] Verify exact new CI SHA (34 SQL + nine concurrency, four guard tests). Then canonical 0035: integrate returned stock into replay with original cost provenance; moving average, transfer, lifecycle and policy approval remain pending. No production access.


## TEST-036 / BUILD-026G — current
- [x] Verify FIX-009, author 0035 FIFO return replay and resale tests.
- [ ] Verify exact new CI SHA (35 SQL + nine concurrency, four guard tests), repair. Next moving-average confirmed COGS and returns, transfer value, lifecycle guards and return concurrency. No production access.


## FIX-010 — current
- [x] Diagnose failed combined assertion and separate capture, retry and read statements with precise failure diagnostics.
- [ ] Verify exact CI SHA (35 SQL, nine concurrency, four guard tests). If still failing inspect specific assertion/count; fix before next migration. Next canonical 0036 moving-average COGS/return, transfer and lifecycle guards. No production access.


## TEST-037 / BUILD-026H — current
- [x] Verify FIX-010 and return replay; author 0036 shared moving-average COGS and tests.
- [ ] Verify exact new CI SHA (36 SQL + nine concurrency, four guard tests), fix failures. Next 0037 moving-average historical return, transfer cost, lifecycle and concurrency. No production access.


## TEST-038 / BUILD-026I — current
- [x] Verify 0036; author 0037 moving-average historical return and resale using shared APIs.
- [ ] Verify exact new CI SHA (37 SQL + nine concurrency, four guard tests); repair. Next 0038 transfer valuation with exact paired movements and account provenance, lifecycle gates and concurrent returns. No production access.


## TEST-039 / BUILD-026J — current
- [x] Verify 0037; author 0038 ordinary moving-average atomic transfer cost capture and conservation tests.
- [ ] Verify exact new CI SHA (38 SQL + nine concurrency, four guard tests), repair. Next transfer-in account provenance and downstream COGS, FIFO cross-warehouse receipt provenance, lifecycle and concurrency. No production access.


## TEST-040 / BUILD-026K — current
- [x] Verify 0038; author 0039 recursive same-asset transfer provenance and COGS tests.
- [ ] Verify exact new CI SHA (39 SQL + nine concurrency, four guard tests), repair. Next FIFO transfer provenance across warehouses (do not duplicate ledger or allocation table), lifecycle and concurrency. No production access.


## TEST-041 / BUILD-026L — current
- [x] Verify 0039; author 0040 ordinary FIFO paired transfers and remote receipt provenance.
- [ ] Verify exact new CI SHA (40 SQL + nine concurrency, four guard tests); repair. Next cost transfer/return concurrency and lifecycle guards, complex chain capture, tracked valuation and policy approval. No production access.


## TEST-042 / TEST-043 — current
- [x] Verify 0040; extend the existing COGS concurrency suite with actual transfer, reversal and restored cost capture contention.
- [ ] Verify exact CI SHA (40 SQL + nine concurrency, five COGS race cases, four guard unit tests). Repair any failures. Next lifecycle fail-closed checks for configured variants and unposted sale/return costs; moving-average concurrency, complex dependency chains and tracked valuation remain pending. No production access.


## TEST-043 / BUILD-026M — current
- [x] Verify five concurrency races; author 0041 explicit read-only inventory-cost readiness guard.
- [ ] Verify exact new CI SHA (41 SQL + nine concurrency, four guard tests), repair. Next broaden reconciliation and lifecycle enforcement only under approved design; moving-average races, complex transfer chains and tracked valuation pending. No production access.


## FIX-011 — current
- [x] Diagnose 0041 test syntax failure and repair literal delimiters, preserving assertions.
- [ ] Verify exact new CI SHA (41 SQL + nine concurrency, four guard tests); fix remaining failures before 0042 reconciliation of replay and posted journal amounts. No production access.


## TEST-044 / BUILD-026N — current
- [x] Verify FIX-011; extend readiness with replay and journal amount reconciliation.
- [ ] Verify exact new CI SHA (42 SQL + nine concurrency, four guard tests), repair before further migrations. Next moving-average cost contention, tenant-level account reconciliation design, tracked valuation and complex transfer chains. Policy/production approval still pending. No production access.


## TEST-045 / TEST-046 — current
- [x] Verify 0042; extend current COGS harness to ten actual lock races, five per method.
- [ ] Verify exact new CI SHA (42 SQL + nine concurrency, ten COGS race cases, four guard tests). Repair failures. Next canonical 0043 tenant-level inventory cost reconciliation, complex transfer chains and tracked valuation. No production access.


## TEST-047 / BUILD-026O — current
- [x] Verify ten COGS races; author 0043 tenant-level reconciliation.
- [ ] Verify exact new CI SHA (43 SQL + nine concurrency, ten COGS race cases, four guard tests). Repair failures. Next complex transfer dependency capture, tracked valuation, accounting policy and period-close review. No production access.


## FIX-012 — current
- [x] Diagnose failed 0043 test and remove alias collision from both assertions.
- [ ] Verify exact FIX-012 CI SHA (43 SQL + nine concurrency, ten COGS races, four guard tests). Repair any subsequent failures. Only after success proceed to 0044 complex transfer chain cost capture. No production access.


## TEST-048 / BUILD-026P — current
- [x] Verify FIX-012; author 0044 connected transfer capture for both methods.
- [ ] Verify exact new CI SHA (44 SQL + nine concurrency, ten COGS races, four guard tests), repair. Next chain-specific concurrency/performance and tracked valuation design; financial policy and period-close review pending. No production access.


## TEST-049 / TEST-050 — current
- [x] Verify 0044 and add two distinct-entry chain races and bounded timing sample to existing COGS suite.
- [ ] Verify exact new CI SHA (44 SQL + nine concurrency, twelve COGS races, four guard tests); record actual CHAIN_TIMING results, repair before proceeding. Next 0045 tracked inventory valuation design/implementation preserving canonical stock ledger and source facts. No production access.


## DESIGN-0045 — current
- [x] Review canonical tracked sources and document staged design, acceptance and limitations.
- [ ] Verify TEST-050 exact SHA 9410c90335794e4b2b27b04278315deca3e2bc67 (or repair) before writing migration 0045. First 0045A read-only evidence via existing joins and tenant/permission gates, then phased tracked policy/replay/COGS. No production access.


## TEST-051 / BUILD-026Q — current
- [x] Verify TEST-050, document invalid timing, author 0045 traced evidence and monotonic timing fix.
- [ ] Verify exact new CI SHA (45 SQL + nine concurrency, twelve COGS races, four guard tests); record valid timings; repair before proceeding to 0046 explicit tracked valuation policy and shared replay design. No production access.


## TEST-052 / BUILD-026R — current
- [x] Verify 0045 and valid timings; author explicit tracked policy methods and correct stale README.
- [ ] Verify exact new CI SHA (46 SQL + nine concurrency, twelve COGS races, four guard tests). Repair before 0047 shared trace-aware replay/prefix and receipt/sale cost capture. Multi-line transfer capture, tracked COGS/returns and final policy pending. No production access.


## TEST-053 / BUILD-026S — current
- [x] Verify 0046, implement shared 0047 traced receipt/sale cost replay and capture.
- [ ] Verify exact new CI SHA (47 SQL + nine concurrency, twelve COGS races, four guard tests), repair. Next 0048 exact traced multi-line transfers via connected component; then traced COGS, return reversal and readiness. Policy approval and load testing pending. No production access.


## TEST-054 / BUILD-026T — current
- [x] Verify 0047, author 0048 multi-line traced transfer capture.
- [ ] Verify exact CI SHA (48 SQL + nine concurrency, twelve COGS races, four guard tests), repair. Next 0049 traced COGS and then return reversal/replay/readiness. No production access.


## TEST-055 / BUILD-026U — current
- [x] Verify 0048, author 0049 shared traced COGS and scoped readiness.
- [ ] Verify exact CI SHA (49 SQL + nine concurrency, twelve COGS races, four guard tests), repair. Next 0050 tracked full-return reversal and historical cost replay, reconciliation and traced concurrency. No production access.


## TEST-056 / BUILD-026V — current
- [x] Verify 0049, author 0050 exact traced return reversal and replay.
- [ ] Verify exact CI SHA (50 SQL + nine concurrency, twelve COGS races, four guard tests), repair. Next tracked cost/transfer/COGS/reversal contention and period-close design. Partial/damaged/expired returns and financial policy approval pending. No production access.


## TEST-057 / TEST-058 — current
- [x] Verify 0050; add six traced cost races per method in existing COGS suite.
- [ ] Verify exact new CI SHA (50 SQL + nine concurrency, 24 COGS races, four guard tests); repair any failures. Next period-close invariant and policy review, partial/damaged/expired return design, then other outstanding domain coverage. No production access.


## TEST-059 / BUILD-026W — current
- [x] Verify all 24 contention cases, implement 0051 read-only conservative period preflight.
- [ ] Verify exact new CI SHA (51 SQL + nine concurrency, 24 COGS races, four guard tests), repair. Next atomic period closure with explicit cutoff semantics and tenant write barrier, preserve one close_period API and exact retries, review module coverage and historical as-of policy. No production access.


## DESIGN-0052 — current
- [x] Review existing mutation and lock paths; document tenant barrier and staged acceptance.
- [ ] Verify 0051 exact run 45596926623 / aa77ac75e4245c908dad2a9c2744f65cfc8511c7 before new DDL. Then implement 0052 private tenant mutation barrier with two-direction real contention, independent tenant and no-runtime-grant tests, no public close API duplication. Integrate guard in existing close_period only after explicit cutoff/module coverage policy and regression tests. No production access.


## TEST-060 / BUILD-026X — current
- [x] Verify 0051; author private 0052 barrier and bidirectional contention tests.
- [ ] Verify exact CI SHA (52 SQL + nine concurrency, 24 existing COGS races and new barrier assertions, four guard tests); fix first. Next 0053 guarded single close_period only after cutoff/module/no-inventory and lock upgrade/period lock order policy, admin paths and timestamp review. No production access.


## TEST-061 / BUILD-026Y — current
- [x] Verify 0052; author 0053 atomic close and actual contention tests; exact code SHA 36d261c1c1bb57a6e4bf012c52cc155325fea15f.
- [ ] Verify exact 0053 CI (53 SQL + nine concurrency; four guard tests; 24 COGS plus barrier and real close cases); repair before advancing. Check historical/as-of semantics, nonempty positive close fixture, disabled-module history, timestamp/backdating and privileged administrative boundaries, actual module decision race; assess lock overhead. Then partial/damaged/expired returns design and outstanding domains. No operational access.

## TEST-062 / TEST-063 — current
- [x] Verify 0053 at run 45601424659 / 36d261c1c1bb57a6e4bf012c52cc155325fea15f (62 suites); add targeted real module decision contention regression to existing harness.
- [ ] Verify exact new CI SHA, repair if needed; then prove positive nonempty historical close with explicitly synthetic historical fixtures, audit authoritative timestamps, module expiry and privileged/global identity changes. Historical as-of after later activity remains unsupported; partial/damaged/expired returns next only after period close limitations are documented and required decisions approved. Next unused migration 0054. No operational access.

## TEST-063 / TEST-064 — current
- [x] Verify TEST-063 exact CI; add synthetic positive nonempty historical close fixture to existing COGS harness.
- [ ] Verify new exact CI SHA and repair failures first. Then test/assess late cost capture relative to cutoff, time before row barrier, expiry and privileged administration boundaries; preserve conservative close until owner approves policy. Historical as-of with later activity remains unsupported. No new migration unless required; next unused ID 0054. Partial/damaged/expired return design afterward. No operational access.

## TEST-064 / TEST-065 — current
- [x] Verify exact TEST-064 CI; extend existing suite with rollback-only late capture and expiry observations, and targeted privileged role/grant assertions.
- [ ] Verify TEST-065 exact new CI SHA, repair failures first. Review timestamp-before-row-barrier risk with controlled synthetic test if necessary; document unresolved cutoff/as-of, late capture and expiry policy for owner rather than silently change accounting. Then design partial/damaged/expired returns from existing canonical sales/inventory/finance structures. Next unused migration ID 0054. No operational access.

## DESIGN-0054 — current
- [x] Review existing return/refund and cost sources; document staged partial/damaged/expired design, open policies, acceptance and no duplicate masters.
- [ ] Verify TEST-065 run 45606515589 at 7ad0480313c54bc7160f14786dccaa89e5859dbd; repair before executable changes.
- [ ] Audit full return/refund callers and constraints against latest migration tree, then first minimal 0054 read-only evidence or independently justified line fact; keep unapproved valuation/refund/disposition choices provisional and fail closed. Time-before-barrier risk remains unverified; as-of and temporal policy still open. Do not start financial activation or production access. Next unused migration 0054.

## TEST-065 / BUILD-026Z — current
- [x] Verify TEST-065; add 0054 read-only existing sale/return capacity evidence with ordinary and traced tests.
- [ ] Verify exact new CI SHA, fix before continuing. Then design minimal independent return-line relation only if needed and audit all full-return/refund callers and stock valuation/period gates; cap and disposition must fail closed until supported. Temporal observations documented, final policy unapproved. Next unused ID 0055 (after verifying 0054). No operational access.

## TEST-066 / BUILD-027A — current (owner priority)
- [x] Verify 0054; implement provisional 0055 guards and regressions for late cost and live close-time module expiry.
- [ ] Verify exact new CI SHA; fix any failure first. Review commit-time entitlement behavior, time-before-row-barrier boundary and lock/performance impact; final policy requires owner approval. After verified guard, return to DESIGN-0054 with independent line fact only if needed, cap/identity/non-sellable disposition; no financial activation. Next unused ID 0056; no operational access.

## REVIEW-027A — current
- [ ] Verify 0055 exact run 45610267991 / b321c2ddc975af47acf89337b234be4c48c0efdd; repair any failure first.
- [x] Specify deterministic commit-expiry and pre-barrier timestamp ordering tests in existing inventory valuation design; no runtime policy change.
- [ ] Implement observations in the existing synthetic concurrency fixture once 0055 is green, preserve all guards, verify actual CI. Then proceed with minimal physical return-line/cap design, no financial activation without approved policies. Next unused migration 0056. No operational access.

## TEST-067 / FIX-027A — current
- [x] Inspect exact 0055 failed CI, isolate role-grant and membership fixture namespace and tenant scope; preserve all guards.
- [ ] Verify exact new full CI SHA, especially independent committed late-cost close rejection. Repair further failure before any new migration. Then execute REVIEW-027A commit-expiry and pre-barrier timestamp observations and proceed with DESIGN-0054. No production or final financial policy changes. Next unused ID 0056.

## REVIEW-027B — current
- [x] Audit all 55 migration table declarations and return/refund dependencies; establish independent receipt/disposition line gap and compatibility matrix in inventory valuation design.
- [ ] Verify FIX-027A run 45618642657 at 0f0614a49dd5ce236e88528d43afddde42b62c59; repair any failure before advancing.
- [ ] Execute REVIEW-027A commit expiry and pre-barrier timing observations, then minimal 0056 only with exact composite FK/RLS/ACL/barrier and legacy compatibility. Keep existing unique order/payment constraints until cap and dependent paths are safe; no active partial valuation/refund or production access.

## TEST-069 / TEST-070 — current
- [x] Verify exact corrected 0055 CI (64 suites); add two remaining temporal observations in existing synthetic COGS harness.
- [ ] Verify exact new CI SHA and fix failures. Characterization only: if observed, document commit-expiry and pre-barrier ordering as limitations, not approved policy. Review mitigation for all relevant writers, then minimal 0056 according to REVIEW-027B, no new table unless necessary and no unapproved financial activation. Next unused migration 0056. No operational access.

## REVIEW-027C — current
- [x] Check exact canonical keys and reduce candidate return-line identity to reservation and original movement; document composite FK targets and negative tests.
- [ ] Verify TEST-070 run 45621026901 at df91393c97e5668b548975cdd21411eabb2458cb and fix any failure; record observed limitations. Then minimal 0056 structural implementation only with exact constraints, RLS/ACL/barrier, no runtime/executor DML before safe writer and cap. No policy activation or operational access.

## TEST-070 / BUILD-027B — current
- [x] Verify TEST-070 and record both unresolved temporal boundaries; add dormant 0056 structural relationship and rollback-only tests.
- [ ] Verify exact 0056 CI SHA, repair failures first. Next implement safe single canonical receipt writer/cap and legacy compatibility before enabling any partial/non-sellable receipt; review all writers for timing mitigation, retain no unapproved accounting/refund/disposition activation. Owner decisions: commit entitlement, effective cutoff and quarantine/financial policy. Next unused migration 0057; no operational access.

## TEST-071 / BUILD-027C — current
- [x] Verify 0056 and add locked aggregate receipt-line cap, append-only enforcement and actual privileged synthetic race with no write grants.
- [ ] Verify exact 0057 CI, fix failures. Next integrate existing receive_full_return_allocated only, preserve exact retry/old ledger fallback without counting lines twice, add minimal scoped writer privilege and actual runtime race. Evolve dormant-only tests explicitly without weakening negative assertions; no partial/non-sellable/refund/valuation activation until safe and approved. Next unused 0058. No operational access.

## REVIEW-027E — current
- [x] Audit exact writer grants and plan scoped evidence access and independent structural/runtime test fixtures, without removing old assertions.
- [ ] Verify 0057 exact CI run 45625448713 at aa1dd061853a028ce11d61bfc9a490130fefc4d6, fix failures first; then 0058 integrate same full-return writer and cap with actual runtime concurrency and legacy retry evidence. No partial/non-sellable/refund activation. No operational access.

## TEST-072 / BUILD-027D — current
- [x] Verify exact 0057 CI and integrate existing full-return writer with immutable lines and cap; extend SQL and concurrency tests.
- [ ] Verify exact 0058 CI SHA, repair failures without weakening checks. Then actual upgrade fixture pre-0058 legacy retry and read-only capacity exact line reconciliation; retain no partial/non-sellable/refund activation. Owner decisions for quarantine, valuation, late/commit expiry remain open. Next unused ID 0059. No operational access.

## FIX-028A — 2026-11-25
- TEST-073 / FIX-028A: exact 0058 run 45627260327 job 139250654541 at cad159104e2d70c7d01e568993ae9e279b373f36 failed only at pricing concurrency after all 58 migrations, SQL suites and identity/inventory/sales races passed. Logs show PASS canonical full-return writer, RETURN_WRITER_RACE, RETURN_CAP_RACE, both stale price checkouts rejected; pricing.sh final count still expected one order/reservation but preceding expanded sales fixture creates three. Fix only pricing test fixture expectation: assert exact three before and after, compare full ordered order and reservation snapshots after each race, retain actual lock wait, SQLSTATE 23514 and rejection checks. No migration, runtime, ACL, RLS or financial change; later concurrency suites skipped, overall CI not yet verified. Rerun full CI, then actual pre-0058 upgrade fixture and 0059. No operational access.

## TEST-074 / TEST-075 — current
- [x] Verify exact corrected 0058 full CI; add isolated actual 0057-to-0058 upgrade test job without altering existing migrations or foundation tests.
- [ ] Verify both jobs at exact TEST-075 SHA, fix any failure. Then 0059 read-only exact receipt line reconciliation in existing capacity API; keep zero-line legacy fallback and no double count. No partial/non-sellable/refund activation or final financial policy. Next unused migration 0059. No operational access.

## FIX-028B — 2026-11-25
- TEST-076 / FIX-028B: exact TEST-075 run 45630535075 at 5ff26ddc69c7db6821362136b1a9670cd17f3156: foundation job 139262191015 completed SUCCESS (58 contiguous pairs, 86 tables, 67 PASS, all nine concurrency suites, 24 COGS races); independent return-upgrade job 139262189394 failed after UPGRADE_BASELINE committed actual pre-0058 ordinary/traced returns and passed header/movement/empty-line assertions. Snapshot generated SQL referenced to_jsonb(t) without FROM alias; ERROR column t does not exist, before migration 0058. Fix exactly one line by adding AS t to generated SELECT FROM clause. Preserve full all-table comparison, legacy retries, negative tests and new-writer coexistence; no migration/runtime/ACL/policy change. Both jobs must pass before 0059. No production access.

## TEST-077 / REVIEW-027F — current
- [x] Verify actual pre-0058 committed history upgrade job and document read-only line reconciliation with zero-line legacy fallback limitation.
- [ ] Verify foundation job 139272048763 / full run 45633317796 at exact 42dd7ea102b417d4026f388dab5c45642cf3f9a9; then implement 0059 only on existing capacity function and matching tests, extend isolated upgrade test to prove actual legacy fallback and reject incomplete/non-sellable evidence. No new table, policy or operational access. Next unused ID 0059.

## TEST-078 / BUILD-027E — current
- [x] Verify both corrected 0058 jobs; implement 0059 exact read-only receipt reconciliation and extend actual upgrade evidence.
- [ ] Verify exact 0059 CI both jobs; fix any failures. Next review partial/damaged/expired physical receipt lifecycle, quarantine and independent facts without duplicates. Do not activate partial/non-sellable/valuation/refund without approved policy. Owner decisions for commit entitlement and temporal cutoff still open. Next unused ID 0060. No operational access.

## TEST-079 / REVIEW-028C — current
- [x] Verify 0059 actual upgrade job and inspect existing receipt/refund/warehouse/trace/valuation constraints. Record concrete gaps and preserve current controls.
- [ ] Verify foundation 139280341524 exact run 45635678490 before changing SQL; audit remaining latest callers and design safe partial receipt/custody lifecycle without duplicate tables; next unused 0060. No partial/non-sellable/refund/valuation activation before owner approval; unresolved temporal boundaries remain. No operational access.

## TEST-080 / REVIEW-028D — current
- [x] Verify both 0059 jobs and scan all 59 migrations for receipt/refund/availability dependencies; define read-only lifecycle contract and regression matrix.
- [ ] Next unused 0060: implement synthetic-only safety prerequisite if justified; verify live entrypoints fail closed for unsupported partial/non-sellable receipts and no effects, audit transitive dependencies. No partial/quarantine/financial policy activation before owner approval. No production access.

## BUILD-028E — current
- [x] Identify and close ignored disposition field on existing traced full-return entrypoint; add synthetic negative and exact replay tests.
- [ ] Verify both 0060 CI jobs at exact SHA, fix failures. Then evaluate partial receipt/custody and trusted history marker only with owner-approved business policy; preserve financial and temporal gates. Next unused ID 0061. No operational access.


## TEST-081 / REVIEW-029 — current (supersedes earlier next-action entries)
- [x] Verify exact 0060 baseline and both jobs; review strict return contract and test evidence.
- [x] Reconcile all 57 groups against 60 migration texts and update dictionary; 57 groups: 22 verified prototype, 12 partial, 23 not implemented. Counts classify groups, not percentage of database completion; some groups overlap (e.g. parties, distribution, tax submissions), and verified means relevant structures and baseline CI exist, not every field, policy or operation is validated. All 60 migration texts scanned for CREATE TABLE, ALTER move/rename, DROP, functions/views; selected definitions and 0060 acceptance/logs reviewed. No independent exhaustive column/ACL/call graph or load audit.
- [ ] Next: REVIEW-029A — core dependency design for tenant business locations and site/domain registry: compare core tenant addresses/settings, inventory warehouses, analytics sessions/events and platform applications, canonical relationship/uniqueness/RLS/ACL and tests; design one tenant child per genuinely distinct concept, no duplicate store/warehouse/site master. Only then allocate 0061 if justified. Parallel policy-gated backlog (not implement concurrently): counterparty roles and identity before bank/cheques/AR/settlement/installments; shipping and delivery; fiscal invoice/tax (owner approved legal/financial policy); CRM tags/queues/favorites/alerts, licensing/auth security (owner policy), analytics/notification/outbox/workflow/AI/ops backup/restore/load. No new table solely on dictionary label.
- [ ] Open gates: module entitlement expiry after function returns and before COMMIT; inventory recorded_at before period barrier acquisition (0055 and actual COGS observations, not fixed). Retain exact existing tests; resolve only with owner-approved temporal policy and deterministic transaction/lock tests. Partial/non-sellable physical custody, quarantine, refund/valuation policy remain blocked; full return path unchanged. No production, legacy access, or final policy activation.
- [ ] Verify checkpoint commit and associated CI if triggered; next unused migration 0061. No operational access.


## REVIEW-029A — current (supersedes previous next action)
- [x] Audit existing core addresses/settings, warehouse, app and analytics schema; identify existing website_host collision and audit target gap; draft minimal location design and test matrix in docs/BUSINESS_LOCATION_SITE_DESIGN_FA.md.
- [ ] Verify exact run 45641015000 both jobs at aaf1bf5e490e36b6412b513f1956d32b0f9a8612; if failed, fix root cause before development. If successful, implement minimal 0061 business locations and matched SQL acceptance plus actual competing-write test, run full CI and update coverage only after PASS. Keep site registry separate; complete all website_host caller/compatibility inventory and approved domain security policy before implementation. No new DDL until CI passes.
- [ ] Preserve all prior open temporal, custody, refund/valuation and production gates. Next unused migration 0061.


## TEST-082 / BUILD-029B — current
- [x] Verify exact run 45641015000 both jobs and author minimal 0061 business_locations + SQL/real concurrency tests.
- [ ] Verify new exact 0061 SHA and both CI jobs. Fix only actual failure if any; then update verified counts/dictionary. Next review website_host references in all migration/test files, informational vs routing semantics, migration compatibility and domain security policy; no duplicate host or operational activation. If security decision blocked, advance independent CRM/catalog requirements instead. Next unused 0062 only after verification. Temporal/financial/production gates remain.


## TEST-083 / BUILD-030A — current
- [x] Verify 0061 exact both jobs, update verified coverage; audit all migration/test host references; author dormant 0062 site identity and exact retry tests.
- [ ] Verify exact 0062 SHA and both CI jobs, repair actual failure only. Check explicit runtime base-table count; update verified coverage only after success. Next unused 0063; no domain claim/routing or host duplication. Advance independent CRM/catalog favorites/tag or counterparty design while owner domain policy remains open.
- [ ] Preserve temporal, custody, refund/valuation gates; location retry contract remains open. No production access.


## TEST-084 / FIX-030A — current (supersedes prior next action)
- [x] Verify failed exact 0062 CI run 45647070040; inspect actual log and fix missing aliases in both full JSON snapshots only; preserve all assertions.
- [ ] Verify new correction SHA and both CI jobs; if any actual failure, inspect and fix root cause before next migration. Check runtime base-table count diagnostic and actual site concurrency evidence. Last fully verified 0061; next unused 0063 after success. Then advance independent CRM/catalog favorites/tag or counterparty design. No domain routing/ownership activation or duplicated host; existing temporal/financial/custody gates unchanged. No production access.


## REVIEW-030B — current
- [x] Verify intermediate 0062 correction job steps and design CRM tag relationship/test matrix in docs/CRM_CUSTOMER_TAG_DESIGN_FA.md.
- [ ] Verify final exact run 45649134004 both jobs and logs (runtime base table count and actual site contention). If failed fix actual root cause. If PASS, update counts and sites_and_domains PARTIAL, then implement minimal 0063 tags/links per design, inspect module/ACL/locking and run exact SQL/concurrency CI. No tag-driven commercial/security/marketing rules or merge. No duplicate customer. Preserve existing gates; next unused 0063.


## TEST-085 / BUILD-030B — current
- [x] Verify exact 0062 CI; reuse prepared design commit; author 0063 and matched acceptance/concurrency tests.
- [ ] Confirm 0063 SHA reachable from main; verify exact CI both jobs. If failed fix actual cause only. If success update verified group CRM tags/merge to PARTIAL and runtime counts; next unused 0064. Independent favorites/queues or counterparty design; preserve owner-gated policies and no legacy/production access.


## TEST-086 / FIX-030B — current
- [x] Inspect exact failed 0063 run 45650762864, separate volatile state transitions from acceptance assertions and strengthen exact replay row checks.
- [ ] Verify correction branch ref and exact run, both jobs plus actual CRM create/attach contention and catalog count. If failed, diagnose precise new assertion. If PASS, promote exact branch changes to main preserving history (fast-forward or verified PR), verify resulting main SHA and required CI before next development. Last verified 0062. No 0064 until full success. All previous policy and production gates remain.


## TEST-087 / REVIEW-031B — current
- [x] Verify candidate 0063 exact full CI, count logs, prior upgrade and concurrency; record PR state and queue design.
- [ ] Verify PR #1 exact run 45652606889 and merge result; main must contain tested candidate tree/history. Verify main CI. Reconcile this documentation-only checkpoint into main (do not duplicate existing commits). If connector fails, report blocker and retain branch/commit. No 0064 DDL before main promotion. Then implement and test minimal queue identity/binding per docs/CRM_SERVICE_QUEUE_DESIGN_FA.md. All previous gates remain; no production/legacy access.


## TEST-088 / BUILD-031 — 2026-11-25
- TEST-088: PR #1 merged f583474cc72a42ece32c6ee0e039aaf5bda343dc, exact main run 45654059400 SUCCESS both jobs 139345880019/139345879319. Logs 63 contiguous pairs, 75 PASS suites, measured 90 base tables, actual tag contention and 24 COGS races. PR #2 documentation merged at 18ee2ad500b2713302440e8814dcde7dea7b947d with exact checkpoint tree. 23 verified/14 partial/20 not implemented; tag/merge partial. Main 0063 verified.
- BUILD-031: authored 0064 service_queues, nullable composite FK on existing support_tickets, 11-column legacy INSERT ACL preserved and protected queue_id, separate scoped nonlogin executor and shared audit. Exact state replay; ticket row lock for assignment, no routing or SLA/feedback policy. SQL test, real create/assign/opposing contention, separate committed pre-0064 upgrade job reusing 0013 fixture. No previous tests removed. Candidate expected 64 pairs, 77 foundation PASS suites, 91 base tables, separate upgrade proof; not yet verified. Preserve open ticket/customer-conversation consistency gap, privacy, queue access/closed-ticket lifecycle, temporal/financial/custody/domain gates. No production or legacy access.
- Next verify exact candidate SHA and all three CI jobs, inspect actual failure before any next migration. Main promotion only after PASS if candidate branch used. Next unused 0065 only after 0064 verification.

- [ ] Verify 0064 exact CI foundation, return-upgrade and queue-upgrade; actual lock waits and committed old row equivalence. Fix only actual errors; promote main and update verified counts. No 0065 until PASS.


## TEST-089 / REVIEW-032B — 2026-11-25
- TEST-089: exact candidate c9db3f637d447d579c17df2f230f762907fe79ac run 45659699146 SUCCESS, foundation 139365900387, queue-upgrade 139365900844, return-upgrade 139365901017 all SUCCESS. Foundation logs: 64 contiguous migration/test pairs, 77 PASS suites (64 SQL + 13 concurrency), runtime catalog 91 base tables, actual create and ticket lock waits, exact queue retry and serialized opposing assignments, exact audit, 24 COGS races. Committed pre-0064 ticket upgrade independently proves exact old row preservation, nullable queue/no backfill and old runtime writes. Actual return-history upgrade passed. Coverage 23 verified prototype/14 partial/20 not implemented unchanged; service queue/SLA/feedback group remains PARTIAL. Main still 0063 63/75/90, not promoted.
- PR #3 head c9db3f637d447d579c17df2f230f762907fe79ac, base 18ee2ad500b2713302440e8814dcde7dea7b947d, state open, draft true; exact PR run 45661080855 status in_progress, conclusion pending. PR comment REVIEW-032A 7169006681 already recorded design. Documentation-only checkpoint; do not alter tested PR head or allocate 0065 before main verification. No operational or legacy access.
- New docs/CATALOG_CATEGORY_HIERARCHY_DESIGN_FA.md expands prior design: existing table self FK, preserve tenant-wide uniqueness and original column ACL, tenant-wide advisory transaction lock before graph reads, recursive cycle/root check, exact replay and shared audit, actual committed upgrade and opposing-edge contention. No additional table, no duplicate product/category master, no attributes/barcodes, no business/security policy change. 64 migration texts previously scanned for literal category references (only 0004), not a full caller/semantic audit. Queue lifecycle/SLA/feedback, temporal/custody/financial/domain gates remain open.
- Next: verify PR #3 exact checks, mark ready if needed and merge preserving history, verify resulting main tree equals tested candidate and exact main CI. Reconcile this checkpoint once (do not duplicate existing design/implementation). Then allocate 0065. If failures, fix actual cause only; no bypass or weakening tests.

- [ ] Confirm exact PR #3 and main promotion/CI, reconcile documentation checkpoint, implement 0065 per category design. No new migration until prior gate.


## REVIEW-032D / CI-001 candidate — 2026-11-25
- 0064 main merge c12446cb405abd08ed1961ad9d2d5f8695d591f7, exact candidate tree; PR #3 run 45661080855 SUCCESS all three jobs. Main run 45663024472 still in progress at last check; queue/return upgrades PASS. PR #4 draft docs head 1484b1f0e9d332b8586753824e3fc2ec09e829fe.
- While main gate runs, independent CI-only experiment on checkpoint branch content: separate existing COGS concurrency step into fresh PostgreSQL16 job with same full migration sequence; factor identical ordered migration loop into db/ci/apply_migrations.sh plus disposable-DB guard. Foundation retains all 64 SQL and other 12 concurrency suites; COGS script/fixtures unchanged and exactly one execution; both upgrade jobs unchanged. Four jobs required for acceptance; no reduced assertion/timeout or migration/schema change. Previous candidate COGS wall time 253s; independence not yet proven and speedup not claimed until measured. Separate runner/setup may increase summed runner minutes. No production access.
- Next verify CI-only exact branch run all four jobs; prove 76 foundation PASS plus one COGS PASS (24 races and temporal observations), 91 measured tables, both upgrade passes. Compare actual timing against 45659699146. If failure investigate dependencies, retain existing main workflow. No merging before main 0064 gate and documentation reconciliation; incorporate successful workflow diff once, not duplicate scripts. 0065 remains unused pending main verification.


## TEST-090 / BUILD-032 — 2026-11-25
- TEST-090 / CI-001: exact main 0064 c12446cb405abd08ed1961ad9d2d5f8695d591f7 run 45663024472 SUCCESS all three jobs; foundation 139377631956 logs 64 contiguous pairs, 77 PASS, 91 measured tables, 24 COGS races. Parallel CI-only candidate 977b3f0507c22dcd4cd688a5b6aabadefa2b0826 run 45663490527 SUCCESS all four jobs: 76 foundation PASS and one COGS PASS, both upgrades, same 91 tables and 24 races plus temporal observations. All existing migration/test blobs unchanged. Observed span 273 vs 471 seconds, aggregate 569 vs 525 seconds. PR #5 exact checks still running; #4 superseded. Main gate satisfied; develop 0065 in separate descendant branch without changing PR #5 head. Merge PR #5 first after checks; then verify 0065 candidate ancestry and exact CI before promotion.
- BUILD-032: 0065 category hierarchy authored with nullable self-FK on existing categories, no new table or permission, preserved four original INSERT columns, protected graph mutation, tenant advisory lock and recursive cycle/root validation, audit exact changes only, SQL test plus real 2/3-edge contention and committed category upgrade. Existing active/name behavior, prices, product membership unchanged. Candidate expected 65 pairs, 78 foundation PASS + one COGS PASS =79 suites, 91 tables; separate three upgrade jobs. Counts pending actual CI. 23/14/20 verified groups unchanged until CI, then hierarchy group N→P only (attributes/barcodes absent). All policy gates remain. No legacy/production access.
- Next check PR #5, exact 0065 candidate all five jobs, verify logs/actual races and previous upgrade; fix actual failures, promote in ancestry order and verify exact main. No next migration until 0065 passes. No new table.


## TEST-092 / BUILD-033 — 2026-11-25
- TEST-092: exact main 0065 6bffe5297b6fa0a87223b775666e25384e8ae1f2 run 45666746489 all five jobs SUCCESS. Foundation 139390829241 78 PASS, 65 contiguous pairs, 91 catalog base tables, actual two/three-edge category cycle contention, exact replay and audit. COGS 139390829173 1 PASS/24 races; all three upgrades success. Verified coverage 23/15/19. Prior parallel CI main 45665762497 passed; span 273 vs 471 seconds observed, aggregate 569 vs 525. No production activity.
- BUILD-033 / REVIEW-033: authored 0066 one dependent catalog.variant_barcodes relation, tenant+variant FK, exact case-sensitive ASCII visible 1..128 code (prototype technical bound, not approved symbology), tenant+code unique, multiple aliases per variant, no SKU/serial/GTIN normalization, no auto backfill or label generation. Existing catalog.read/write and module gates, dedicated NOLOGIN executor, read-committed scoped advisory lock, exact replay, conflict, shared insert audit; no reassignment/delete. Synthetic acceptance, concurrency and committed pre-0066 upgrade. Expected 66 pairs, 80 foundation PASS + one COGS PASS, 92 tables, four upgrade jobs. Pending exact CI; group coverage stays 23/15/19 since attributes and labels absent. No activation or policy changes. Next verify all six jobs, fix failures only, promote after exact PR CI and verify main. No 0067 until complete.


## TEST-093 / REVIEW-034 — 2026-11-25
- Exact 0066 candidate e3c08d31d10e2c9fa062707a368ff29181ff48f5 run 45685697007 all six jobs SUCCESS. Foundation 139457610117 logs 66 contiguous pairs, 80 PASS, 92 base tables, actual advisory wait/replay/conflicting variant/one audit. COGS 139457610643 one PASS/24 races, both temporal observations unchanged. Actual committed pre-0066 barcode upgrade 139457610667 exact previous rows, prior category hierarchy, no backfill, existing variant registration; all four upgrade jobs pass. PR #7 created, exact PR run 45687821259 pending. Main remains 0065 6bffe5297b6fa0a87223b775666e25384e8ae1f2, run 45666746489 success 65/79/91. Candidate 66/81/92, group coverage 23 verified/15 partial/19 not implemented unchanged.
- REVIEW-034: read-only pinned legacy GitHub tree/source inspection (allowed D-016): ERPPlus ProductVariant fields Color, Size, AttributeName, AttributeValue, AttributesJson, SKU, Barcode, additional price and InitialStock. CommerceAI ProductVariant title/SKU/barcode/external ID; StoreProductVariant has per-store price/stock, not to copy. Prior scan all 65 migration texts found no named attribute structures; 0066 barcode reviewed and adds no attributes. Target requires normalized attributes. Proposed 0067 in docs/VARIANT_ATTRIBUTE_DESIGN_FA.md: only variant descriptive text definitions and values initially; use one tenant attribute definition per stable key, one assignment per variant+attribute, existing composite FKs, protected writes and exact replay, no price/stock/variant creation or combination-identity policy. Technical prototype decisions not final. Product-level fallback, typed options, variants generated from combinations, label lifecycle require later explicit design. No new 0067 DDL before exact main 0066 success.
- Documentation checkpoint only, separate descendant branch to avoid modifying tested PR #7. After PR #7 successful merge and main CI verification, use checkpoint design and reconcile docs once as part of 0067 (base current main; copy only checkpoint docs, no extra merge or repeated work). If PR CI fails fix actual cause. No legacy edits or operational access.


## TEST-094 / BUILD-034 — 2026-11-25
- Exact main 0066 922820c9feb4076879cb16b65de8b145405acfc7 run 45688931947 all six jobs SUCCESS; foundation 139468893410 66 contiguous pairs, 80 PASS, 92 base tables, actual barcode concurrency; COGS 139468895366 one PASS/24 races; four committed upgrades passed. PR #7 exact run 45687821259 SUCCESS; merge tree matched candidate. Coverage 23 verified/15 partial/19 not implemented. Reconciled checkpoint 9c57da8ef52913ebd02f121126a1da446492f114 once, no duplicate PR.
- BUILD-034: authored 0067 normalized tenant attribute definitions and one current descriptive textual assignment per variant+attribute. Stable key unique, display label NOT unique (translation/locale policy unresolved; no automatic merge). Explicit key bounds 1..80 and label/value nonblank/no controls 120/512 chars, exact text comparison, no normalization. Scoped executor, RLS, protected register/set, advisory locks, exact replay, serialized differing updates and shared entity/actor audit (not value-history). No new product/variant/price/stock master or permissions, no automatic variant creation, no typed/options/product-level fallback/delete/labels. Synthetic SQL, observed race tests and separate committed upgrade comparing prior rows even after writes; earlier tests unchanged. Expected 67 pairs, 82 foundation + 1 COGS PASS, 94 tables, five upgrades, seven jobs. Pending actual CI. Coverage unchanged pending CI and label lifecycle still absent. Next verify exact branch all jobs, fix actual failures, PR then main CI, no 0068 until complete. No legacy/production access.


## TEST-096 / BUILD-035 — current (supersedes 0067 handoff)
- [x] Verify all seven 0067 main CI jobs at exact merge SHA `69ca58b6d0862883aaad252c32bb0c733ef4b44a`; migrate REVIEW-035 dormant reorder design once into a new branch; author 0068 SQL, acceptance, real contention, committed upgrade, and workflow entries without duplicating warehouse/stock/purchase master.
- [ ] First: verify full exact run `45694773849` for branch `upc-0068-reorder-config`: all EIGHT jobs, check foundation 68 SQL acceptance, additional reorder concurrency and 24 COGS races; inspect catalog count 95 and upgrade full old-row equality. If FAILED, inspect exact logs and fix root cause only. Do not weaken assertions or overwrite old migrations.
- [ ] Once branch candidate fully PASS, open a PR into current main, check HEAD/ancestry and PR checks, merge normally without force, then verify all eight main CI jobs before allocating 0069. Update verified dictionary coverage only after main success. If no changes justified, next step must follow current 57-group deficit priorities.
- [ ] Keep reorder config dormant: NO automatic purchase, stock movement, suggestion engine, price/financial policy. All old temporal/return/domain/retention gates remain; no production/legacy access.


## Current first actions (supersedes prior pending 0068 steps)
- [x] Exact 0068 main CI and merged PR verified; 68/85/95, 8/8 SUCCESS.
- [ ] Verify documentation checkpoint branch/PR CI; merge only after both succeed; verify resulting main CI.
- [ ] Review shipping identity against all existing migrations and requirements; build 0069 only if no equivalent exists, with scoped ACL/RLS/audit, exact retry, concurrency and committed upgrade proof. Preserve all policy gates.


## TEST-097 / REVIEW-036 — verified main 0068 (2026-11-26)
- Exact main `4d30eab9c0fbb689b57618e5c600f78ee2798018` verified directly through GitHub branch, merged PR #9 and run 45696627212: completed SUCCESS, all eight jobs (foundation, cogs, queue/category/barcode/attribute/reorder/return-upgrade) SUCCESS. PR run 45695839631 completed SUCCESS at head 2bf4c59cabf584b8b194dd766ba183f58051c6da. No open PR at review time.
- Foundation job 139495607774: 68 unique contiguous migration/test pairs, 84 PASS markers, measured 95 base tables, actual reorder lock waits and serialized differing updates, exact audit, no stock/procurement effect. COGS job 139495607681: one PASS, 24 races; total 85 suites. Reorder upgrade 139495607634: exact committed pre-0068 stock/reservation/purchasing/permission/catalog facts preserved; no backfill or automatic procurement.
- Reconciled the 57 dictionary rows using prior 0060 comprehensive migration inventory, subsequent verified 0061–0068 deltas, exact current untruncated migration tree, and current CI evidence. Reorder group N→P; category/attributes/barcodes still P (label lifecycle missing). Counts: 23 verified prototype / 16 partial / 18 not implemented, not a completion percentage. This is incremental coverage reconciliation, not an independent exhaustive field/call-graph/ACL audit.
- Open temporal issues remain explicitly observed in main COGS logs: module expiry after function return before COMMIT; stock DEFAULT recorded_at preceding close despite later writer commit (no cutoff crossing proven). Partial/damaged/expired return, custody/refund/valuation, domain activation, CRM privacy, reorder basis/lead times/approval/automatic procurement remain gated. No operational or legacy change.
- Next priority selected for review: shipping/delivery group, dormant tenant shipping-method identity as a possible independent increment; inspect all existing migrations for equivalent relation and audit paths first. No rates, routing, dispatch, order state change, payment/tax effect or activation without policy. Allocate 0069 only after justified non-duplication review. Existing main is verified, checkpoint changes are documentation-only; promotion requires exact branch and PR CI before merge, then main CI. No 0069 SQL in this checkpoint.


## BUILD-036 — 0069 dormant shipping identity candidate (2026-11-26)
- REVIEW-036 scanned all 68 pinned migration texts for shipping/carrier/dispatch/delivery/fulfill/freight/courier; reviewed existing fulfillment, procurement receipt, legacy field evidence and canonical matrix. No shipping method master found. See docs/SHIPPING_METHOD_DESIGN_FA.md. Candidate adds exactly one tenant-scoped dormant identity, not a second order or fulfillment, no automatic operation, new permission unassigned. Site association, rates, zones, carrier/tracking and dispatch policy remain open.
- Added matching SQL test, concurrent exact-key replay/conflict test, committed pre-0069 sales-history upgrade, one foundation step and one separate shipping-upgrade job. Expected 69 pairs / 87 PASS suites / 96 tables / 9 jobs; NOT verified pending exact candidate CI. 57 group counts unchanged (23/16/18); shipping group remains PARTIAL. Existing migrations/tests unchanged.
- Documentation-only TEST-097 commit 1d777968473a0c0282c296c7ba7c7e7862516543 did not trigger CI because workflow path filter is db/** and workflow only; carry that checkpoint in the same candidate branch and promote once with exact 0069 branch and PR CI, no standalone doc PR needed. Main remains verified 0068 4d30eab9c0fbb689b57618e5c600f78ee2798018. Next inspect exact candidate all nine jobs and fix actual failures only; open PR after branch success, verify exact PR CI, merge then verify exact main. No 0070 or operational changes before gate.


## TEST-099 / REVIEW-037 / BUILD-037 — 2026-11-26
- Exact main 0069 `552fd8a7fc51dbe9ca8bba3ca0108adee395f6c2` verified SUCCESS run 45700468348 all nine jobs. Foundation 139508909837: 69 contiguous pairs, 86 PASS, measured 96 base tables, two observed advisory waiters and exact shipping retry/conflict/audit. COGS 139508909926 one PASS/24 races, both previous temporal observations unchanged. Shipping upgrade 139508909802 exact committed prior rows preserved. Branch 45698024671 and PR #10 run 45699020326 both 9/9 success; merge tree matched tested candidate. Earlier candidate fdeee4736704a5b12c90f7909354cb6a7eea792e run 45697987671 foundation failed FAIL invalid name due to double-escaped control characters in test, corrected in 624050e5ef6a62cf876aaeb0062cb63b54a48eca, no weakened assertion. 69/87/96 confirmed.
- Coverage remains 23 verified prototype/16 partial/18 absent for verified main; shipping group P, now includes dormant identity. Financial review: existing procurement.counterparties and finance.accounts/journals/supplier_settlements must be reused; bank identity protection, legal role/authority, bank-to-ledger mapping and financial posting/reconciliation rules remain policy gated. Do not allocate a parallel party/account master or assert financial policy.
- REVIEW-037: scanned all 69 pinned migration texts for incident/health/monitor/crash/alert/outage/telemetry; only shared app analytics/official distribution telemetry references found, no operational incident identity. Reviewed 0011 audit and 0016 analytics. Owner requirements specify per-tenant health/security status and incidents. One dormant tenant report relation ops.incidents; audit records the registration, not another incident master; no raw logs, telemetry or attack detection. Technical prototype category availability/security and opaque UUID report key, not proof of actual outage or attack, server report timestamp not occurrence time. No automatic correlation, status/severity, closure, retention, system-wide monitoring or notifications. Separate read/write permissions unassigned; cross-module scope like audit, not a new module or grant. No production access.
- BUILD-037: authored 0070 additive SQL, matching acceptance test, actual contention script, committed pre-0070 sales/shipping/audit upgrade and one CI step/job. Expected 70 pairs, 89 suites, 97 tables, 10 jobs, UNVERIFIED until CI. Group health/incident N→P only after exact main success. Next inspect candidate branch run for exact head; if failed fix real cause, then PR and exact PR/main CI before 0071. All previous open policy issues remain; no change to old SQL/tests.


## TEST-101 / REVIEW-038 / BUILD-038 — 2026-11-26
- Verified exact main 0070 `0f89fd4a55114b4c607fe8bf381cca1cb1bd6eea`, PR #11 merged, tree matched tested candidate 23090530130ee4175090bbe2f9b0954cbca349b5. Branch 45770566328 and PR 45771590235 all ten jobs SUCCESS; exact main 45772502903 all ten SUCCESS. Foundation 139748232202 logs 70 contiguous migration/test pairs, 88 PASS, measured 97 base tables, two observed incident advisory waiters, same-ID replay, conflict and one audit. COGS 139748232359 one PASS/24 races; both 0055 temporal observations remain unresolved. Incident upgrade 139748232496 exact committed prior orders, inventory, shipping metadata, audit and all prior table rows preserved. Total 89 suites. No open PR at review.
- Reconciled 57 group matrix incrementally: health/incident N→P (0070 report-only, not confirmed incident detection/lifecycle/metrics); 23 verified prototype / 17 partial / 17 absent. Not a completion percentage. No other classifications changed; old policy gates remain.
- REVIEW-038 scanned all 70 pinned migration texts for backup/restore/snapshot/archive/PITR/recovery, found only unrelated inventory/pricing snapshot, archived articles and cost restoration. Reviewed target ERD, master and requirements, 0002 platform staff/approver and 0011 shared audit. Owner requires per-tenant backup/restore separated from whole-platform and code backups. No previous tenant backup request registry. Design adopts one immutable request-only ops.tenant_backup_jobs; no success/status/worker/storage fields, no actual backup. Unique opaque global request UUID binds one tenant and actor; exact retry only, cross-tenant/actor conflict; timestamp is request not snapshot. Restrict prototype to active platform superadmin and no mapped tenant, existing upc_platform_approver entry role, no direct table access, narrow non-login executor and audit insert policy; list requires explicit tenant. No tenant/other staff grant or new role master, no restore authorization. No real server/legacy/production access.
- BUILD-038 candidate 0071 adds SQL, synthetic authority/ACL/replay/audit/rollback test, observed lock concurrency test and committed pre-0071 upgrade; one extra foundation step and separate upgrade job. Expected 71 pairs / 91 suites / 98 tables / 11 jobs; UNVERIFIED until CI. Existing migrations/tests unchanged. Backup group remains N until exact main success, then P only. Next inspect exact candidate CI, fix genuine failure, PR, exact PR CI, merge, exact main CI before 0072. Open design gates: encrypted external storage, artifact integrity, retention, RPO/RTO, capture consistency, tenant FK graph, restore isolated staging/reconciliation, explicit approval and rollback, separately authorized code/full DB backup. Never full-DB PITR for a single tenant, never publish backup contents. No operational activation.


## TEST-103 / REVIEW-039 / BUILD-039 — 2026-11-26
- Exact main 0071 `a46f37b60225b68ea3229f214d97cbf23a02fcaf`, merged PR #12, tree matched tested 957e235204f59c3337e9553d646ff0b8747e86c4. Branch run 45773697132, PR 45774872371, main 45775889991 all 11/11 SUCCESS. Foundation 139759325787: 71 contiguous pairs, 90 PASS, 98 measured tables, observed two backup-request advisory waiters, exact retry/cross-tenant 23505/one audit; COGS 139759325939 one PASS/24 races, previous two temporal observations remain. Backup upgrade 139759325818 exact prior rows preserved. 91 suites, no open PR. Backup group N→P, request-only; 23 verified prototype / 18 partial / 16 absent of 57, not completion percentage.
- REVIEW-039 scanned all 71 pinned migration texts for favorite/favourite/wishlist/stock_alert/bookmark, no equivalent relation. Reviewed 0015 product_reviews and 0063 tags, 0001/0004 canonical keys, legacy EF coverage and target requirements. CustomerFavorites is distinct from review/tag/cart; no duplicate customer/product. Selected product-level favorite relation rather than variant/site duplication; only internal synthetic tenant operator path with CRM/catalog read permissions, both active modules and separate unassigned favorite read/write gates. Not customer self-service/authentication, behavioral tracking, advertising, alerts, stock/price mutation, or proof of customer consent. Retention/erasure, verified customer authority and public application integration remain gated; inactive row is a prototype choice, not final retention policy.
- BUILD-039 candidate adds catalog.product_favorites and set_product_favorite, composite tenant FKs, one persistent customer/product pair, no absent false creation, same-state retry, reactivation, minimal executor column access, shared audit. SQL/observed contention/committed-history upgrade, one foundation step and extra upgrade job. Expected 72 pairs / 93 suites / 99 tables / 12 jobs, pending exact CI; catalog review/favorites/alerts group stays partial. Existing migrations/tests unchanged. Next check exact branch CI, fix genuine failures, PR, exact PR/main CI before 0073. All previous security, financial, privacy and backup policy gates remain; no production/legacy access.


## TEST-105 / REVIEW-040 / BUILD-040 — 2026-11-26
- Exact main 0072 `d2afd1c1f1cc0d6a8d280661e520bed2a0e794f6`, merged PR #13, tree matched candidate 9818718504ae90dfaeb00dd6e1597c1201406d3e. Branch run 45777406472, PR run 45778467411, main run 45779491004 all 12/12 SUCCESS. Foundation 139771225217: 72 contiguous pairs, 92 PASS, 99 measured base tables, favorites composite tenant keys, module/permission gates, exact retry/rollback/audit and two observed advisory waits. COGS 139771225107 one PASS/24 races, both prior temporal observations remain unresolved. Favorites upgrade 139771225060 exact committed prior rows preserved. 93 suites, no open PR. Coverage remains 23 verified prototype / 18 partial / 16 absent. Catalog reviews/favorites/alerts row remains P.
- REVIEW-040 relies on pinned 0071 full inventory scan (71 migrations, favorite/wishlist/stock_alert/bookmark) and reviewed sole 0072 delta: no existing restock request relation. Legacy coverage lists ProductStockAlerts separately from CustomerFavorites. Reviewed 0004 canonical variant keys, 0005 stock ledger and inventory permission/module, 0013 existing consent events, 0072 favorite relationship, 0068 reorder scope. Stock restock interest is not stock, reorder policy, favorite, notification or consent. Prototype variant-level because stock is variant-scoped; no product/warehouse/channel mirror or stored quantity. One request relation per tenant/customer/variant, is_requested only, no delivery status, recipient/contact, threshold or trigger, no consent inference. Conservative internal-only CRM/catalog/inventory read and active module gates plus separate unassigned stock alert read/write permissions; final scope and retention need owner approval. Existing consent evidence remains canonical and unmodified; no message dispatch, consent activation, stock allocation or subscription billing.
- BUILD-040 candidate adds catalog.stock_alert_subscriptions, set_stock_alert_request, composite tenant FK, stable ID/request-state idempotency, shared audit, limited executor columns, forced RLS. Synthetic tests include foreign variant/customer, separate inventory permission/module denial, unchanged consent/favorites/stock, observed actual locks, committed 0072 favorite and other prior rows upgrade. Adds one foundation step and extra upgrade job. Expected 73 pairs / 95 suites / 100 base tables / 13 jobs, UNVERIFIED until exact CI. Coverage remains 23/18/16 (group remains partial pending consent/notification lifecycle). No old migration/test changes. Next check exact branch CI, fix genuine failures, PR, exact PR and main CI before 0074. All earlier privacy, backup, financial and security gates remain. No production/legacy access.


## TEST-106 / FIX-040 — 2026-11-26
- Exact candidate 31cee87b583ef3e9c54470d6bdf61ebada2a4beb, push CI 45781793815: foundation 139778771298 FAILED at synthetic 0073 SQL `DO $ BEGIN`, SQL syntax error, exit 3. Eleven upgrade jobs SUCCESS including stock-alert-upgrade 139778771323; COGS in progress at review. Root cause: JavaScript replacement-string dollar escaping in generated test, three opening delimiters and two closing delimiters collapsed from double to single dollar. Fix ONLY these five test delimiters using literal callback replacement; no assertion removed, no permission or migration logic changed. Inspect exact corrected CI before PR. Main remains verified 0072 d2afd1c1f1cc0d6a8d280661e520bed2a0e794f6, 72/93/99, 12 jobs, coverage 23/18/16. Candidate 0073 still unverified. No production or legacy access.


## TEST-108 / REVIEW-041 / BUILD-041 — 2026-11-26
- Exact main 0073 `1493839024fef6623a6fec0d41a5652f0c2a98fd`, merged PR #14, tree matched corrected candidate 7875053376916dad7d6cab6c9b0a080b3b2c8d8d. Original failed run 45781793815 syntax-only test delimiter fix recorded TEST-106. Corrected branch 45782347480, PR 45783879811, main 45784843681 all 13/13 SUCCESS. Foundation 139788903169: 73 contiguous pairs, 94 PASS, 100 measured tables, two actual advisory waits and one request/three audits; COGS 139788903314 one PASS/24 races, prior two temporal observations remain open. Upgrade 139788903442 exact prior rows preserved. Total 95 suites, no open PR. Coverage remains 23 verified prototype /18 partial /16 absent. Stock alert requests verified dormant, group stays partial pending consent/delivery.
- REVIEW-041 scanned all 73 pinned migrations for article/editorial/revision; only 0013 canonical content.articles and unrelated 0017 analytics report revisions. Target dictionary explicitly lists article_revisions/editorial_workflows/seo_settings. Owner requires tenant articles; choose manual capture of distinct editorial text states only, not parallel article master. Snapshot of eight existing text fields including cover reference (not binary); excludes status/publication/author and timestamps. Per article/tenant SHA-256 of canonical JSONB text unique, compare exact payload on digest match; identical state returns same historical ID even after reversion, not full edit chronology. Captures consistent visible text at function SELECT, no lock on direct article edits, no automatic versioning or restore/publish/workflow/SEO automation. Hash serialization format version needs explicit migration review if PostgreSQL serialization changes. Prototype-only retention and size/quotas, restoration authorization and editorial lifecycle need owner policy. Dedicated unassigned read/capture permissions, existing content read/write and module gates; no source edit privilege for executor, append-only audit.
- BUILD-041 adds content.article_revisions and content.capture_article_revision, composite tenant article/actor FKs, content digest idempotency, scoped NOLOGIN executor, forced RLS and shared audit. SQL, observed actual advisory contention, committed upgrade including prior stock alert and current article. Expected 74 pairs /97 suites /101 tables /14 jobs; UNVERIFIED until exact CI. Article revision group N→P only after main CI; meanwhile 23/18/16. No old migrations/tests modified. Next exact branch CI, PR, PR CI, merge, exact main CI before 0075. No production or legacy access. Existing policy/temporal gates remain.


## TEST-110 / REVIEW-042 / BUILD-042 — 2026-11-26
- Exact main 0074 `77254fb6bc7067e9ab5e8bc5f0bb60a0675ffb16`, merged PR #15, tree matched candidate fdaf59e2fc4291e66c65f29237b5180a099ca78e. Branch 45786056251, PR 45787202686, main 45788672784 all 14/14 SUCCESS. Foundation 139801865278: 74 contiguous pairs, 96 PASS, 101 measured tables, article revision immutability, tenant gates, exact state retry and observed advisory wait. COGS 139801865349 one PASS/24 races, two earlier temporal observations remain. Upgrade 139801865381 exact previous rows preserved. 97 suites, no open PR. Article revisions/editorial/SEO group N→P; 23 verified prototype /19 partial /15 absent of 57.
- REVIEW-042 reuses prior pinned all-73 migration article/editorial/revision scan plus verified sole 0074 delta; no article-favorite relationship. Legacy inventory separately lists ArticleFavorites and CustomerFavorites. Owner requires tenant articles and canonical per-tenant customer. 0013 content.articles and 0001 crm.customers canonical composite keys. 0072 product favorite cannot represent an article without weakening FK or introducing fake catalog product. Distinct typed association, no duplicate master or cross-channel mirror; no polymorphic IDs. One tenant/customer/article, independent of article revisions and product favorites. Internal prototype only: no inference of consent, user ownership, public visibility, publication eligibility, analytics or notifications. Dedicated unassigned content.favorites.read/write plus crm.read/content.read and both active modules. Stable identity, absent false no row, exact state retry, inactive row retained only for prototype. Retention, privacy, public/customer authority and published-state rules remain gated.
- BUILD-042 candidate adds content.article_favorites, content.set_article_favorite, composite FKs, scoped NOLOGIN executor, forced RLS, shared audit. Synthetic SQL/observed contention/committed upgrade including prior article revision and stock alert request. Expected 75 pairs /99 suites /102 tables /15 jobs, UNVERIFIED until exact CI. No prior migration/test changes; 57-group matrix remains 23/19/15, article identity already implemented, article favorite child not separate group. Next exact branch CI, PR, PR CI, merge, exact main CI before 0076. All earlier privacy, financial, backup, temporal and security gates remain. No production or legacy access.


## TEST-111 / FIX-042 — 2026-11-26
- Exact candidate 981b3b30015977d3cc18a681bfd0d5666a338196, push CI 45789926229: 14/15 SUCCESS, foundation 139806078194 FAILED in new article-favorite concurrency fixture after synthetic SQL passed, with duplicate key tenants_tenant_key_key on `favorite-race`, already committed by existing product_favorites concurrency suite. Article-favorite upgrade 139806078827 and COGS 139806078255 SUCCESS. Root cause: new test reused old fixture namespace (tenant_key and identity_subject, also role_key labels) despite distinct UUIDs. Rename only new 0075 synthetic fixture keys/subjects/role labels to `article-favorite-*` consistently in new SQL and concurrency test. No assertion, security gate, migration, prior test or unique constraint changed. Exact corrected branch CI required before PR. Main remains verified 0074 77254fb6bc7067e9ab5e8bc5f0bb60a0675ffb16, 74 pairs/97 suites/101 tables, 14 jobs; 23/19/15 groups. Candidate 0075 remains unverified; no production or legacy access.


## TEST-113 / REVIEW-043 / BUILD-043 — 2026-11-26
- Exact main 0075 9f9dd38a6ace4e1de20746d4a9ae5cb60384caf4, merged PR #16, matching corrected candidate f172a841da26cf91fc72f4302e794cc26a168e89 tree 0725e04dd639e52ca3e3fde129e85748f2c7f34f. Initial failure 45789926229 fixed synthetic fixture namespace only (TEST-111). Corrected branch 45795877974, PR 45798532931, main 45800540862 all 15/15 SUCCESS. Foundation 139842302464: 75 contiguous pairs, 98 PASS, 102 measured tables, two actual advisory waits and one relationship/three audits. COGS 139842301747 one PASS/24 races, two earlier temporal observations remain open. Upgrade 139842302681 all previous rows preserved. 99 suites, no open PR. Coverage 23/19/15.
- REVIEW-043 scanned all 75 pinned migrations for merge/dedup/duplicate customer. 0001 verified identifier uniqueness and no auto-merge; 0003 rejects conflicting ownership; no existing merge review relation. Target dictionary lists customer_merge_reviews; ERP CrmMergeRecords evidence. Owner requires one customer dossier per tenant. Candidate records an immutable unordered pair of two existing same-tenant customers, canonical UUID order, one request per pair, exact reverse retry returns original first request and actor. Not a claim that people match; no score, PII copy, survivor selection, approval, status, identity change, FK reassignment, deletion, consolidation or automatic detection. Existing resolution/conflict gates remain intact. Dedicated unassigned crm.merge_reviews.read/write, base crm.read and active CRM. Internal prototype; owner must approve identity verification, authority, rejection/reopening, retention/erasure and transactional merge policy.
- BUILD-043 adds crm.customer_merge_reviews and crm.request_customer_merge_review, composite tenant customer/actor FKs, forced RLS, narrow NOLOGIN executor, shared audit. SQL, actual reversed pair advisory contention, upgrade including committed article favorites and both original customers. Expected 76 pairs /101 suites /103 tables /16 jobs UNVERIFIED until exact CI. No previous migration/test modifications. Group remains partial, 23/19/15. Next exact branch CI then PR CI then exact main CI before 0077. No production/legacy access; earlier financial, privacy, backup and temporal gates remain.


## TEST-115 / REVIEW-044 / BUILD-044 — 2026-11-26
- Exact main 0076 120f921c6ef1f21ffc511e9ba1e5da8400d3a118, merged PR #17, tree 77366c8e2b92ae6aa43122fb235612c8519ca30c matches candidate 4ab2af39a323aa0078bc0ba1fae24d1777e98ce3. Branch 45802368882, PR 45803938474, main 45805178341 all 16/16 SUCCESS. Foundation 139858407493 76 contiguous pairs, 100 PASS, 103 measured base tables, observed reverse pair advisory wait, one request and audit and both customers retained. COGS 139858408079 one PASS/24 races, two earlier temporal observations remain open. Upgrade 139858407853 previous rows preserved. 101 suites, no open PR. Coverage 23/19/15.
- REVIEW-044 scanned all 76 pinned migrations for SLA/sla_/response_minutes/resolution_minutes/support_feedback, zero matches. Dictionary explicitly lists sla_policies; legacy inventory CrmSlaPolicies. Existing 0013 support_tickets and 0064 service_queues remain canonical. Propose dormant tenant SLA definition keyed by explicit exact lower ASCII policy key, positive integer response/resolution minutes, resolution>=response as provisional prototype bound only. Stable UUID and immutable key/payload, exact retry, conflicting definition rejected. No assignment to ticket/queue, no default, no effective clock, calendar, priority, timezone, pause/resume, breach, escalation, notifications, workflow, customer contract, or enforcement. Business-time/calendar, lifecycle/version/approval and assignment policies need owner approval. Dedicated unassigned crm.sla.read/write and existing engagement read/write plus CRM module gates. No executor privileges on tickets/queues/customer masters.
- BUILD-044 candidate adds crm.sla_policies and crm.register_sla_policy, forced RLS, scoped NOLOGIN executor, shared audit, synthetic SQL, observed race and committed upgrade preserving prior merge review and all prior rows. Expected 77 pairs /103 suites /104 tables /17 jobs UNVERIFIED until exact CI. No previous migrations/tests changed. Coverage remains 23/19/15, support feedback and operational SLA absent. Next exact branch CI, PR, PR CI, merge, exact main CI before 0078. No production or legacy access.

## TEST-117 / REVIEW-045 / BUILD-045 — 2026-11-26
- Exact main 0077 `01c7d5ad97061d044e003fd5f38a1a1e08f45f5f`, PR #18 merged, tree d20ca715f3252127e666e2147a90fa53baccc693 matches candidate 607bdbe2bac7bca8b8af2c8711b547e24e66ff86. Branch run 45808688876, PR run 45809656080, main run 45811666920 all 17/17 SUCCESS. Foundation 139880801588: 77 contiguous pairs, 102 PASS, 104 measured base tables, two actual advisory waiters, exact SLA retry, conflict 23505, one definition and audit. COGS 139880801889 one PASS/24 races; both previous temporal observations remain open. Upgrade 139880802102 exact previous rows preserved. Total 103 suites. Coverage 23 verified prototype /19 partial /15 absent. No SLA execution or feedback. No production or legacy access.
- REVIEW-045: inspected all 77 pinned migration files for outbox/inbox, pg_notify/LISTEN, integration identifiers and event-table declarations; no outbox/inbox or external connection registry found. Existing audit/CRM/analytics events serve distinct purposes. Reviewed 0004, 0020, 0021 price source, guards and locking, roles and target ERD/master requirements for cache invalidation. Prioritize atomic price-change capture over dormant metadata: cross-module dependency, no monetary posting or private price data, independently testable. Financial bank/credit/tax/returns, actual customer merge, retention and auth/consumer policies remain owner-gated.
- BUILD-045 candidate 0078 adds one ops.outbox_events with tenant, event ID, kind, recording timestamp; one row per actual price_entries row mutation, no-op skipped, rollback/failure removes event, no backfill. Capture-only NOLOGIN, FORCE RLS and tenant check; postgres exception only disposable CI fixture owner. No consumer/runtime grants, payload amounts, private identifiers, delivery, external endpoints, retry/ack, retention or commit ordering claim. Price-list/tier/eligibility/product/stock invalidation still absent. Tests: exact counts, tenant denial, no-op, rollback, competing price insert visibility and committed-history upgrade. Expected 78 pairs /105 suites /105 tables /18 jobs, UNVERIFIED until exact branch/PR/main CI. Integration group remains absent until verified main, then PARTIAL only. No older migration/test edits. Next: exact branch CI, fix genuine failure, PR then exact PR/main CI. No operational activation.

## TEST-119 / REVIEW-046 / BUILD-046 — 2026-11-26
- Exact main 0078 `b1b615c2f91b02a4f833582132acf21416ae0031`, PR #19 merged; tree 505e6f722aaab6fa26467a69109878caff41d3e9 matches candidate dcd60b345423278b0a436415eae0ed491de4edf7. Branch 45813240612, PR 45814473622, main 45816010451 all 18/18 SUCCESS. Foundation 139895817744: 78 contiguous pairs, 105 PASS lines (104 distinct; 0078 SQL fixture repeated in concurrency), 105 measured base tables; observed blocking, invisible uncommitted price/event, failed competitor no event. COGS 139895817573 one PASS/24 races; earlier temporal observations remain open. Upgrade 139895817883 committed prior rows preserved. 105 distinct suites counting foundation unique PASS and COGS; no open PR. Coverage now 23 verified /20 partial /14 absent; integration group PARTIAL only. No delivery or production access.
- REVIEW-046: checked next migration allocation, 0079 unused; inspected 0005 canonical stock ledger, reservations and derived balances, 0078 shared capture function and existing tests; requirements and ERD explicitly require stock/price change events from same DB. Extend same outbox and capture-only role/function, no new table or duplicated stock/price masters. Use existing protected function name for prior migration test compatibility. Capture real row changes for stock_ledger/reservations, no-op skip, transactional rollback, exact retry no duplicate; expiration by elapsed time does not emit an event. No automatic stock-alert delivery, worker, cache invalidation consumer, retention, commit ordering or legacy synchronization. Still incomplete product/price-list/tier/eligibility/expiry and consumer lifecycle. Existing price concurrency SQL fixture has global price-only assertion, so its unchanged CI step moves before inventory-writing concurrency fixtures; prior SQL/scripts unchanged.
- BUILD-046 candidate 0079 widens existing outbox kind constraint, extends existing trigger function source whitelist, adds two triggers; retains forced RLS, protected capture role and no new runtime grants. SQL exact counts/denials/rollback, observed concurrent adjustment exact retry and invisible uncommitted event, committed pre-0079 snapshot with price events and inventory. Expected 79 pairs /107 distinct suites /105 tables /19 jobs UNVERIFIED pending exact branch, PR, main CI. Coverage remains 23/20/14. No production access or old migration/test edits. Next exact candidate CI and no PR until 19/19 success.

## FIX-046 — 2026-11-26
- Candidate 79c46804ba815081f712e9274e87f4acb6776315 run 45817482778: inventory-outbox-upgrade job 139900851771 failed with 23505 role_grants_pkey on committed pre-0079 inventory-editor role (inventory.read); new synthetic fixture reused historical role keys and unscoped grant selectors. Foundation still running at observation; 17/19 jobs successful. This is a fixture collision, not evidence of a schema or trigger defect. Correct only new 0079 SQL fixture: unique stockbox role keys and explicit new tenant scope for role grant/membership selectors. Preserve prior committed fixtures, all assertions, old migrations/tests, outbox DDL and all security constraints. Re-run full CI on corrected SHA; do not open PR or merge until 19/19 success. No production or legacy access.

## TEST-121 / REVIEW-047 / BUILD-047 — 2026-11-26
- Exact main 0079 `81b2a66b19be18b86689c0ad64fe0ac348e1a47a`, PR #20 merged, tree ee4bd575784ad68f0b8802f45f8f3d77bfef19c9 matches corrected candidate b52c315eee54fad19e3c9b840e76da53e028ea22. Branch 45818438393, PR 45819959708, main 45821087921 all 19/19 SUCCESS. Foundation 139913203749: 79 contiguous pairs, 108 PASS lines/106 distinct, 105 measured base tables; observed stock lock contention, uncommitted stock/event invisible, exact retry one movement/event. COGS 139913203907 one PASS/24 races; earlier temporal observations remain open. Upgrade 139913203708 all prior rows and price events preserved. 107 distinct foundation/COGS suites. Coverage 23 verified/20 partial/14 absent; no open PR.
- REVIEW-047: 0078 immutable tests assert global price-only events and exact per-tenant counts; 0079 tests assert exactly three triggers. Defer further outbox source extension until a separately reviewed version-aware test strategy preserves old assertions; do not weaken or edit historical tests. 0077 review found no feedback among first 76 migrations; checked 0077–0079 and CRM ticket/queue schema; support_feedback is an independent required child, not duplicate customer or ticket. Prototype staff-recorded 1–5 score, one immutable record per ticket per tenant, same actor/score retry returns same ID, conflicting record denied. No verified customer authorship, free text, customer ID duplicate, survey, SLA enforcement, feedback lifecycle, ticket-state policy or actual customer endpoint. Rating scale/cardinality, retention and consent subject to owner approval before production.
- BUILD-047 candidate 0080 adds crm.support_feedback, tenant-aware ticket and actor FKs, forced RLS, unassigned dedicated read/write plus CRM engagement/module gates, narrow NOLOGIN executor and shared audit. SQL permissions/rollback/conflict, observed concurrent exact retry and conflicting score, committed historical tickets and outbox upgrade; no earlier migration/test edits. Expected 80 pairs /109 distinct suites /106 base tables /20 jobs UNVERIFIED. Coverage remains 23/20/14. No production/legacy access. Next exact branch CI, PR CI, merge and exact main CI.

## TEST-123 / REVIEW-048 / BUILD-048 — 2026-11-26
- Exact main 0080 `e8a5aca810680991816377684583528e0511a427`, PR #21 merged, tree b228b6ef6e0caf439201cbe92c5d6468ed9d8243 matches candidate a5b49ee4fda61622f8e80cee48533c93c3beace9. Branch 45825794538, PR 45827018868, main 45828621935 all 20/20 SUCCESS. Foundation 139939195525: 80 contiguous pairs, 110 PASS lines/108 distinct, 106 base tables measured, two actual advisory waiters, exact feedback retry, conflict 23505, one feedback/audit. COGS 139939195005 one PASS/24 races; prior temporal observations remain open. Upgrade 139939196514 prior tickets, price/inventory events and all rows preserved. 109 distinct suites. Coverage 23 verified prototype /20 partial /14 absent. No open PR. Support feedback verified as staff-recorded prototype only.
- REVIEW-048: scanned all 80 exact pinned migrations for shipping_zone, delivery_zone, shipping_rate and delivery_rate; zero matches. Dictionary explicitly requires shipping zones distinct from 0069 shipping method identity. Introduce dormant tenant-scoped zone identity only, key/name with exact retry, immutable conflict; no duplicate address/customer/order/shipping method or geography list. Region membership, rates, method-zone relation, precedence, carrier routing, fulfillment, tracking and lifecycle require later reviewed design; no dispatch or order pricing. New dedicated unassigned sales.shipping_zones.write plus sales.read and module gate. Retain same audit source. First broad scan exceeded tool call limit, completed scan in batches with zero matches.
- BUILD-048 candidate 0081 adds sales.shipping_zones, FORCE RLS, narrow NOLOGIN executor with no method/order/stock privileges, exact retry/conflict and audit. New SQL/concurrency/committed upgrade suites preserve all old tests and data. Expected 81 pairs /111 distinct suites /107 base tables /21 jobs UNVERIFIED until exact branch/PR/main CI. Coverage stays 23/20/14. No production/legacy access. Next exact branch CI, PR, exact PR CI then merge and exact main CI.

## TEST-125 / REVIEW-049 / BUILD-049 — 2026-11-26
- Exact main 0081 `7262d992ee85ced7197e1c5c60928701af4b42b2`, PR #22 merged, tree 219c3566a78008c1c14fa8e05be0d636965efe55 matches candidate a07ff18cfe72eb4fcb7278308b1cb05544ade51d. Branch 45831396834, PR 45832609188, main 45834611767 all 21/21 SUCCESS. Foundation 139960064174: 81 contiguous pairs, 112 PASS lines/110 distinct, 107 measured tables; two advisory waiters, exact zone retry and conflict, one zone/audit. COGS 139960064410 one PASS/24 races; prior temporal observations open. Upgrade 139960065020 prior rows preserved. 111 distinct suites. Coverage 23 verified prototype/20 partial/14 absent. No open PR.
- REVIEW-049: reuse existing ops.outbox_events and protected capture function; price-list changes affect canonical resolver (active/currency/name metadata), no duplicate master. 0078/0079 original tests assume exact previous event set and trigger count, so run their unchanged SQL/concurrency assertions on a separate fresh 0081-prefix database, with latest schema regression covering all four kinds. Keep all other foundation/COGS and upgrade tests unmodified. This is version-aware testing, not deleting historical assertions. Latest test checks original price/stock/reservation capture and new price-list counts, no-op, rollback, duplicate failure, tenant isolation and direct denial; concurrent identical list update one event. No new writer/consumer, no delivery, no time-driven invalidation, no tier/eligibility/product/variant capture yet.
- BUILD-049 candidate 0082: add price-list kind and trigger using same role/function/OID; zero new tables; no old migration or test file changes. Add historical-outbox CI job and latest committed-history upgrade job. Expected 82 pairs /107 base tables /23 jobs. Foundation distinct PASS count will exclude four historical suites now run independently; total distinct suites across foundation, COGS, historical-outbox expected 114 including historical runner PASS, unverified. Coverage unchanged 23/20/14. No production access. Next exact branch CI, then PR and exact PR/main CI.

## TEST-127 / REVIEW-050 / BUILD-050 — 2026-11-26
- Exact main 0082 `7b5d0423e62fa73c0086be104d044195ed0d6dd2`, PR #23 merged, tree 8f1ade884c61e773a4457723e5bf6fa9d8143ccc matches candidate 242b2fad476759ae376f0ed73a9cafeb258579d4. Branch 45836992166, PR 45838932667, main 45840423303 all 23/23 SUCCESS. Foundation 139980302350: 82 contiguous pairs, 109 PASS lines/108 distinct, 107 measured tables; observed actual price-list blocking, invisible uncommitted list/event, identical update one event. COGS 139980302415 one PASS/24 races, previous temporal observations remain open. Historical 139980303211 five distinct PASS; upgrade 139980303265 all previous rows preserved. 114 distinct foundation/COGS/historical suites. Coverage 23/20/14; no open PR.
- REVIEW-050: canonical catalog.price_quantity_tiers from 0015, 0020/0021 guarded wholesale eligibility, minimum and non-overlap. Reuse existing ops.outbox_events and same protected function, add tier event kind only; preserve all existing permissions, range/amount rules and prior sources. No new price master, no payload/consumer, no time-driven invalidation. Historical 0078/0079 at 0081 unchanged; 0082 exact contract independently at 0082; latest five-kind regression and committed-history upgrade. No operational decision or app activation.
- BUILD-050 candidate 0083: zero new tables, no old migrations/test files edited, new SQL/concurrency/upgrade/historical CI runner. Expected 83 pairs /107 tables /25 jobs /117 distinct suites across foundation/COGS/historical jobs (UNVERIFIED). No production access. Next exact branch CI, PR CI, guarded merge and exact main CI.

## FIX-050 — 2026-11-26
- Candidate 92b9a49381331916537ec3b616678f5b374475b2 run 45842553754 failed foundation 139987737990 and price-tier-outbox-upgrade 139987738139 at `DO $` in the new 0083 acceptance test. JavaScript replacement-string dollar escaping collapsed the intended delimiter. Both failures have the same SQL syntax error, not a demonstrated migration defect. Correct only this new test delimiter to `DO $$`; verify two complete DO blocks and retain every assertion. No old migration/test change, no production access. Exact corrected branch CI required before PR.

## TEST-128 / REVIEW-051 / BUILD-051 — 2026-11-26
- Exact main 0083 `5d4947a9304bb5ff7d8959275205623ad976f24e`, PR #24 merged; tree f86b55d11c23325b915568bb00eb4f19d37db9b8 matches corrected candidate 907de76a486a23f3d02c7042805ac9e1ada5690d. Corrected branch 45843332795, PR 45844679025, main 45846694124 all 25/25 SUCCESS. Foundation 140002103882: 83 contiguous pairs, 109 PASS lines/108 distinct, 107 measured tables; actual contention and uncommitted tier/event invisible, one accepted tier/event, rejected overlap no event. COGS 140002103644 one PASS/24 races; previous temporal observations open. Historical 140002104289 five distinct, 140002104052 three distinct; upgrade 140002104360 previous rows preserved. 117 distinct foundation/COGS/historical suites. Coverage 23/20/14. No open PR. FIX-050 retained.
- REVIEW-051: existing catalog.customer_price_decisions (0020) affects verified private price resolver (0021). Reuse single ops.outbox_events and protected function; six kinds; tenant-only marker, no customer identity, reason, audience or price payload. Preserve existing append-only approval/revoke history and eligibility permission; two distinct accepted decisions intentionally produce two events, not a new deduplication policy. No automatic expiration event, consumer or operational activation. Historical tests at 0081/0082/0083 run unchanged on isolated DBs. Latest six-kind regression, actual pricing advisory lock and committed-history upgrade. Continuity protocol located at ai-handoff/CONTINUITY_PROTOCOL_FA.md.
- BUILD-051 candidate 0084: zero new tables, no old migrations/test files modified; expected 84 pairs /107 base tables /27 jobs /120 distinct foundation/COGS/historical suites (UNVERIFIED). No production access. Exact branch CI then exact PR CI, guarded merge and exact main CI.

## TEST-129 / REVIEW-052 / BUILD-052 — 2026-11-26
- Exact main 0084 `d697c623689571c1f7bdfd13552af375b8565c37`, PR #25 merged; tree b3493a5234054216bc47cf77643c113ad9210284 matches candidate 4042ec88adb225a0e8dc2d2e04e299275329106c. Branch 45849042808, PR 45850360224, main 45853887326 all 27/27 SUCCESS. Foundation 140027058969: 84 contiguous pairs, 109 PASS lines/108 distinct, 107 measured tables; actual pricing lock, invisible uncommitted approval/event, two ordered decisions/events. COGS 140027059140 one PASS/24 races; previous temporal observations open. Historical 140027058779 five distinct, 140027059270 and 140027058830 three each; upgrade 140027059132 previous rows preserved. 120 distinct foundation/COGS/historical suites. Coverage 23/20/14.
- REVIEW-052: existing catalog.products and catalog.variants (0004) are canonical and active flags affect price resolver (0021). Capture row changes using existing protected function and single tenant-only outbox; eight kinds, no new product/variant master, IDs or price payload, no new write grants or policy. Historical exact outbox tests at 0081/0082/0083/0084 remain unchanged on isolated DBs. Latest eight-kind test checks actual quote availability, no-op, failed duplicate SKU, rollback, tenant separation and real concurrent update. Committed-history upgrade preserves existing rows without backfill. No automatic time-driven events, media/category capture, consumer, delivery or operational activation.
- BUILD-052 candidate 0085: zero new tables; old migration/test files unchanged. Expected 85 pairs /107 base tables /29 jobs /123 distinct foundation/COGS/historical suites (UNVERIFIED). No production access. Next exact branch CI, exact PR CI, guarded merge, exact main CI.

## TEST-130 / REVIEW-053 / BUILD-053 — 2026-11-26
- Exact main 0085 `b6da9b159f67f009526ecdf63db0f9d1dd696f81`, PR #26 merged; tree 5976168b541b59e035a76d6db98c3494a718cf15 matches candidate a442fcc147feeab1d72d9910bbc4920fefb75e99. Branch 45855585238, PR 45857907049, main 45859890953 all 29/29 SUCCESS. Foundation 140047850452: 85 contiguous pairs, 109 PASS lines/108 distinct, 107 measured tables; actual row lock, invisible uncommitted product/variant changes and events, one event per source for identical concurrent updates. COGS 140047850410 one PASS/24 races. Historical 140047851019 five distinct, 140047851002, 140047851191 and 140047850970 three each; upgrade 140047850991 previous rows preserved. 123 distinct foundation/COGS/historical suites. Coverage 23/20/14. Initial evidence retrieval exceeded per-call limit after all seven logs; repeated document retrieval succeeded; no code affected.
- REVIEW-053: owner requirement canonical category associations and catalog change notification. Existing catalog.categories and catalog.product_categories (0004); hierarchy via protected catalog.set_category_parent (0065) and existing audit. Reuse single protected capture function and ops.outbox_events; ten tenant-only kinds, no new master, payload, grant, hierarchy rule, consumer or operational activation. Add tests for parent and association changes including detach/unlink, exact replay, cycle/duplicate/FK rejection, rollback, existing audit, cross-tenant isolation and actual concurrency. Historical exact contracts at 0081/0082/0083/0084/0085 remain unchanged on isolated databases. Committed upgrade preserves all old rows including hierarchy, links and audit without backfill.
- BUILD-053 candidate 0086: zero new tables; old migration/test files unchanged. Expected 86 pairs /107 base tables /31 jobs /126 distinct foundation/COGS/historical suites (UNVERIFIED). No production access. Next exact branch CI, exact PR CI, guarded merge, exact main CI.

## TEST-131 / REVIEW-054 / BUILD-054 — 2026-11-26
- Exact main 0086 `9afa9bdddba1794a5154ce72bda6bebbe130af8f`, PR #27 merged; tree a76eb9407d4e4a7c93451bf10de2d937f7e6c988 matches candidate d1daf48d5e07d0319b482667a00ddf7880fdb047. Branch 45861229394, PR 45862641979, main 45865568108 all 31/31 SUCCESS; use jobs?per_page=100 because default listing truncates at 30. Foundation 140067376727: 86 contiguous pairs, 109 PASS lines/108 distinct, 107 measured tables; actual hierarchy lock, invisible uncommitted detach/unlink, exact retry one event per source and one audit. COGS 140067377141 one PASS/24 races. Historical 140067377300 five distinct; 140067377629, 140067377124, 140067377716, 140067377304 three each. Upgrade 140067377841 previous rows preserved. 126 distinct foundation/COGS/historical suites. Coverage 23/20/14.
- REVIEW-054: consolidate four existing catalog detail sources from 0015 (brands, measure_units, product_media, product_warranties); reuse shared protected capture function and outbox, 14 tenant-only kinds, no new table, payload, source privilege, storage policy, deletion or warranty mutation right. Existing product references emit normal product event. No customer review, consumer, delivery, binary storage, or operational activation. Preserve historical exact contracts at 0081 through 0086. Test duplicate and FK rejection, no-op, rollback, existing ACL, actual same-row contention, committed history including media and warranty rows.
- BUILD-054 candidate 0087: zero new tables; old migration/test files unchanged. Expected 87 pairs /107 tables /33 jobs /129 distinct foundation/COGS/historical suites (UNVERIFIED). No production access. Next exact branch CI, exact PR CI, guarded merge, exact main CI. Prioritize remaining missing canonical domains after catalog detail coverage; no new financial or operational policy without owner approval.


## TEST-132 / REVIEW-055 — 2026-11-27
- Exact main 0087 `5a1c2b628b88331d8801323ef6efbc80216e5eb8`, PR #28 merged; tree `e6edca79b307ac283860751837d1486841233aaf` matches candidate `19ef1825aa0412fce1033dafc52b7672467315bb`. Branch 45867937142, PR 45869001564, main 45976527824 all 33/33 SUCCESS (all jobs retrieved with per_page=100). Main foundation 140429513218: 87 contiguous pairs, 108 distinct PASS, 107 measured base tables; actual row lock, invisible uncommitted changes, identical updates emit one event per source. COGS 140429513245 one PASS/24 races; prior temporal observations remain open. Historical 140429513394 five distinct; 140429513322/140429513369/140429513387/140429513497/140429513776 three each; total 129 distinct foundation/COGS/historical suites. Committed-history upgrade 140429513213 preserved all prior rows and no backfill. No production access or changes. No historical migration/test edits.
- REVIEW-055: re-counted all 57 canonical dictionary rows: 23 VERIFIED PROTOTYPE, 20 PARTIAL, 14 NOT IMPLEMENTED. No status promotion for delivery or authentication. 0087 adds catalog detail capture only. Prioritize authentication-session boundary review: existing core.users, iam.memberships, iam.db_principals (trusted session_user), iam.platform_staff_assignments and iam.has_permission remain authoritative. Analytics sessions are telemetry, not login sessions. No raw secrets, new principal, live authorization rule or session policy activated. See docs/AUTH_SESSION_BOUNDARY_REVIEW_FA.md.
- Next: inspect all 87 migrations for overlapping identity/session/device entities, define fail-closed session metadata and lifecycle contracts, distinguish tenant membership from platform scope, document policy gates before any 0088 SQL. Branch-only; main unchanged after verified merge. 0088 not authored or tested. Existing open issues, production and legacy gates retained.


## BUILD-055 — 0088 dormant authentication metadata candidate (2026-11-27)
- Preflight: fetched and scanned all 87 exact verified main migration files for auth/session/token/OAuth/device/credential/principal terminology; existing identity/principal/membership and analytics relations are distinct. 0088 free. No duplicate auth session table found. IAM lifecycle, trust, retention and platform session policy remain unresolved; no activation.
- Candidate adds only iam.user_auth_sessions (tenant-scoped opaque non-credential ID, composite existing membership FK, DB recorded time, membership index); default-deny FORCE RLS with zero policies, no runtime/approver grant, no role, writer, token, OAuth, expiry or authentication mechanism. Provisional ON DELETE CASCADE preserves current membership deletion in synthetic tests only, not approved retention. Existing functions, grants, triggers, migration/test files remain unchanged. No production access.
- Tests: synthetic cross-tenant FK, duplicate and rollback, role ACL and independent deny-all RLS even with synthetic grants, unmapped/platform denial, existing membership revocation; new isolated upgrade job compares all preexisting committed rows and IAM function definitions/ACLs before/after plus actual concurrent unique-key contention. Full existing CI retained. Expected 88 pairs, 108 tables, 34 jobs; UNVERIFIED until exact branch/PR/main CI. Coverage remains 23/20/14 verified on main; auth group prototype only if verified. Next: check exact candidate CI, fix only actual failures, then PR and exact main verification. No legacy access.


## TEST-133 / REVIEW-056 / BUILD-056 — 2026-11-27
- Exact main 0088 `0f05a147d297a4e959a3f83ebc0dcfd1a8536d27`, PR #29 merged, tree 5112e1e7cb30bc098bef6c6284c5b2f0905a6876 matches candidate e4b12bcb53679fcc49871ceb8f7d53359e93bb37. Branch 45978324269, PR 45980017412, main 45981661243 all 34/34 SUCCESS. Main foundation 140446809088: 88 contiguous pairs, 109 distinct PASS, 108 measured tables. COGS 140446808917 one PASS/24 races; earlier temporal observations open. Historical 140446809475 five distinct, 140446808972/140446808988/140446809025/140446809333/140446809613 three each. Total 130 distinct foundation/COGS/historical suites (previous counting convention), plus two dedicated 0088 upgrade-only checks in 140446809094: committed rows/IAM functions/ACLs preserved and actual unique-key lock, invisible uncommitted row, duplicate rejection. Auth metadata only; coverage 23 VERIFIED PROTOTYPE /21 PARTIAL /13 absent. No operational authentication, tokens or retention activation.
- REVIEW-056: previous REVIEW-045 scan of 77 migrations found no outbox/inbox/consumer structure; rechecked all subsequent 11 exact pinned migrations (0078–0088), confirmed only ops.outbox_events and existing trigger capture, no consumer/receipt relation. 0089 ID free, no branch conflict. Reuse canonical event IDs with tenant-aware FKs. Consumer identities and per-consumer/event receipts are different facts, not new event copies. No parallel queue, provider mapping or generic sync.
- BUILD-056 candidate 0089 adds dormant ops.outbox_consumers and ops.outbox_consumer_receipts with unique tenant consumer key and composite consumer/event PK, forced default-deny RLS, no runtime/approver/capture grants, no writer, secret, endpoint, delivery, auto receipt, lease, retry/ack authorization, commit ordering or retention policy. Provisional FK NO ACTION preserves references, not approval of event retention. Receipt timestamp is recording time, not proof of delivery. Tests real existing brand capture, multiple consumers, duplicate/cross-tenant rejection, rollback, deny-all RLS and isolated committed-history upgrade with preexisting 0088 metadata and actual duplicate receipt lock. Old migrations/tests unchanged; new job appended only. Expected 89 pairs, 110 tables, 35 jobs UNVERIFIED. No production or legacy access. Next exact branch CI, exact PR CI, guarded merge, exact main CI. Coverage unchanged until final verification; delivery remains partial.


## FIX-056 — 0089 acceptance test alias correction (2026-11-27)
- Exact initial candidate 1e57ad491068b8c4fe81b4d6ef6ef4e7bc4b06cc run 45983059694 completed FAILURE: 33/35 jobs passed; foundation 140451592968 and dormant-outbox-receipts-upgrade 140451592985 both failed on the same new SQL test error, column e does not exist. Existing migration application and previous SQL acceptance suites through 0088 passed; remaining new assertions and foundation concurrency not reached. No PR/merge.
- Correct only two missing aliases in new unverified db/tests/0089_dormant_outbox_receipts.sql snapshot expressions. No assertions removed or weakened; migration, upgrade script, workflow, historical migrations/tests and main unchanged. Next verify exact corrected branch CI (35 jobs), PR CI and main CI. No production access.


## TEST-134 / REVIEW-057 / BUILD-057 — 2026-11-27
- Exact main 0089 `4539b6c5eeeca4bf57ecb31847d6c014707abef7`, PR #30 merged; tree 2525791c1d1aa7e7b044a5e19f411a409a0633f6 matches corrected candidate 188b1787a185b4b9e1dba98e17f0366cf39532cc. Branch 45984100731, PR 45985547423, main 45987116802 all 35/35 SUCCESS. Main foundation 140465467352: 89 contiguous pairs, 110 distinct PASS, 110 measured base tables. COGS 140465467210 one PASS/24 races; previous temporal observations remain open. Historical 140465467762 five distinct, 140465467261/140465467280/140465467720/140465467870/140465468076 three each. 131 distinct foundation/COGS/historical suites, plus four dedicated 0088/0089 upgrade/concurrency checks (140465467491/140465467417). Previous initial failure FIX-056 corrected test aliases only. Committed rows, outbox/IAM functions and ACLs preserved. Coverage 23 VERIFIED PROTOTYPE /21 PARTIAL /13 absent. No production access.
- REVIEW-057: scanned all 89 exact main migration files in six batches for external/integration/connection/inbox/provider/mapping table declarations and target relation names; no equivalent relation found. First oversized tool batch exceeded call limit and was replaced by successful bounded batches (16+16+16+16+16+9). Existing sales.payments provider evidence is a distinct verified monetary fact, not a generic inbox; existing outbox consumers/receipts are distinct internal identities and receipt facts. Dictionary explicitly requires external adapters only, not ERPPlus/Commerce synchronization; 0090 free, separate branch. 
- BUILD-057 candidate adds dormant ops.integration_connections and ops.inbound_inbox (unique tenant connection key, tenant-scoped connection FK, synthetic opaque UUID deduplication scoped to connection, FORCE RLS with zero policies, no runtime/capture grants). No endpoint, credentials, raw payload, mapping/master mirroring, payment verification, worker, delivery, authorization, provider ID normalization or retention activation. FK NO ACTION is provisional integrity only. Tests use synthetic keys, duplicate rejection, separate tenant/connection identity, deny-all RLS even with temporary fixture grants, rollback and no automatic domain effect; committed history upgrade compares all prior rows including 0088/0089 facts and IAM/outbox functions/ACLs; actual duplicate key concurrency. No earlier migrations/tests modified. Expected 90 pairs, 112 tables, 36 jobs UNVERIFIED. Next exact branch CI, exact PR CI, guarded merge, exact main CI. Integration coverage remains partial; real external trust/delivery and provider identity/retention policies require approval.


## TEST-135 / REVIEW-058 / BUILD-058 — 2026-11-27
- Exact main 0090 `0e70dd9422aebb8bb8e51cd9245c4db052aa26a8`, PR #31 merged; tree 896690dcdeda30879c1a2c1febd3a0bd85ce403e matches candidate 53db84fb57fa6d320988a7fa53c2d5728e97c869. Branch 45988568827, PR 45990023517, main 45992409186 all 36/36 SUCCESS. Main foundation 140483287541: 90 contiguous pairs, 111 distinct PASS, 112 measured base tables. COGS 140483287715 one PASS/24 races; prior temporal observations remain open. Historical 140483288086 five distinct, 140483287516/140483287708/140483287795/140483287801/140483288127 three each. 132 distinct foundation/COGS/historical suites, plus six dedicated 0088–0090 upgrade/concurrency checks (140483287863/140483287805/140483287630). Committed prior data, functions and ACLs preserved. Coverage 23 VERIFIED PROTOTYPE /21 PARTIAL /13 absent. No production access.
- REVIEW-058: reused exact 89-file scan REVIEW-057 for external/mapping/provider relations; reviewed new immutable 0090 migration, canonical variant composite PK in 0004_catalog_pricing.sql, dictionary external adapter mapping requirement, no overlapping generic mapping relation identified. Corrected initial read-only wrong filename 0004_catalog.sql (404) by fetching actual 0004_catalog_pricing.sql. 0091 branch free. Narrow variant-only relation with real composite FKs instead of polymorphic unchecked entity pointer; no alternative product/customer/price/stock master. Many external aliases may point at same canonical variant; each synthetic external UUID scoped by connection has one target. This is provisional, not approved provider identifier normalization/cardinality/remapping policy.
- BUILD-058 candidate adds one dormant ops.external_variant_mappings with composite connection and variant FKs, unique scoped identity, index on canonical variant, FORCE RLS zero policies, no runtime/capture grants. No external transport, catalog mirroring, credential, payload, writer, actual provider mapping, inbound automation, ERPPlus/Commerce sync or lifecycle activation. Tests duplicate/conflicting target rejection, tenant separation, rollback, default-deny RLS, no domain/outbox effects; isolated committed upgrade snapshots prior rows including 0088–0090 and existing IAM/catalog/ops function definitions/ACLs; real competing different-target unique-key lock. No historical migration/test edits. Expected 91 pairs, 113 tables, 37 jobs UNVERIFIED; next exact branch CI then PR/main CI. Integration group remains PARTIAL; actual external trust, lifecycle, security and retention owner-gated.


## TEST-136 / REVIEW-059 / BUILD-059 — 2026-11-27
- Exact main 0091 `ebe818ba45773c1d926d0f24610f78ad20ed3932`, PR #32 merged; tree eaa0614c7d06ab6c49aa756def22890dd5968feb matches candidate b16574a595b91f38c15738ad36d5e186dc8ced29. Branch 45995399210, PR 45996401705, main 45998233647 all 37/37 SUCCESS. Main foundation 140502960848: 91 contiguous pairs, 112 distinct PASS, 113 measured base tables. COGS 140502960844 one PASS/24 races; previous temporal observations open. Historical 140502961183 five distinct, 140502960818/140502960907/140502960919/140502961080/140502961296 three each. 133 distinct foundation/COGS/historical suites, plus eight dedicated 0088–0091 upgrade/concurrency checks (140502960938/140502961130/140502960915/140502960853). Prior committed rows, IAM/catalog/ops functions and ACLs preserved. Coverage 23 VERIFIED PROTOTYPE /21 PARTIAL /13 absent. No production access.
- REVIEW-059: scanned all 91 exact main migration files for procurement/purchase/requisition/suggestion/replenishment/reorder request names; no equivalent relation found (15+16+16+16+16+12). Reviewed 0022 purchase commitments and goods receipts, 0005 warehouse/variant stock ledger, 0068 reorder config and canonical dictionary request/items gap. Initial incorrect read-only 0068 filename returned 404, corrected to 0068_reorder_policy_config.sql. Planning demand is distinct from purchase commitment or inventory reservation. 0092 free. Provisional whole-unit quantity consistent with current synthetic inventory prototype; no approval or purchasing policy implied.
- BUILD-059 candidate adds dormant procurement.procurement_requests and procurement.procurement_request_items, composite warehouse/header/variant FKs and unique request key/line, positive quantity, FORCE RLS zero policies, no existing runtime/executor grants. No writer, automatic reorder, actor attribution, approval, supplier, pricing, purchase creation, reservation, stock, finance posting, retention or operational activation. Tests duplicate/cross-tenant FKs, quantity bound, rollback, deny-all RLS and no procurement/stock/outbox effect; isolated committed upgrade includes 0088–0091 rows and actual competing quantity duplicate lock; compare prior rows/functions/ACLs. No historical migration/test changes. Expected 92 pairs, 115 tables, 38 jobs UNVERIFIED. Next exact branch CI then PR/main CI; procurement planning group remains PARTIAL. No production/legacy access.


## TEST-137 / REVIEW-060 / BUILD-060 — 2026-11-27
- Exact main 0092 `8fe23b151e66b90a760f96636e97a01c17e5b5d2`, PR #33 merged; tree 9abb5a69fbac55ce6f3dcbc9c3f8a9cc7f150857 matches candidate 4cc18bbdd76fa0ebdc8e86b50d5442e88b4c06a5. Branch 45999618231, PR 46008319948, main 46010909105 all 38/38 SUCCESS. Main foundation 140545858664: 92 contiguous pairs, 113 distinct PASS, 115 measured tables. COGS 140545858499 one PASS/24 races; previous temporal observations remain open. Historical 140545859067 five distinct, 140545858630/140545858674/140545858685/140545858836/140545859057 three each. 134 distinct foundation/COGS/historical suites plus ten dedicated 0088–0092 upgrade/concurrency checks (140545859223/140545858461/140545858806/140545858443/140545858821). Prior committed rows, existing functions and ACLs preserved. Coverage 23 VERIFIED PROTOTYPE /21 PARTIAL /13 absent. No production access.
- REVIEW-060: scanned all 92 exact main migration files in six batches (16+16+16+16+16+12) for backup/restore/snapshot table declarations and alterations. 0071 ops.tenant_backup_jobs exists; price_kind_snapshot is unrelated sale-line history. No duplicate backup snapshot or restore-intent relation found. Canonical dictionary and owner requirement for tenant-scoped backup/restore reviewed. 0093 free. Snapshot metadata must not imply actual backup or recoverability; global restore request key uniqueness is a provisional choice consistent with 0071. No final lifecycle or activation decision.
- BUILD-060 candidate adds dormant ops.backup_snapshots and ops.restore_requests, tenant-aware job and snapshot FKs, unique nonzero request key, FORCE RLS with zero policies, no runtime or platform executor grants. No storage pointer, file, checksum, backup-success assertion, trusted actor, authorized restore, worker, operational access or destructive effect. Acceptance verifies existing 0071 request/list path, cross-tenant FK rejection, rollback, unique keys, deny-all RLS and unchanged jobs/audit/outbox. Dedicated upgrade compares all prior committed rows (including 0088–0092 and synthetic historical backup request), functions/ACLs; actual conflicting restore-intent key lock and preserved original snapshot; no historical migration/test changes. Expected 93 pairs, 117 tables, 39 jobs UNVERIFIED. Next exact branch CI, PR CI, guarded merge, exact main CI. Backup coverage remains PARTIAL; actual backup integrity, isolation, storage/retention/authorization and restore verification require separate approval and isolated testing.


## TEST-138 / REVIEW-061 / BUILD-061 — 2026-11-27
- Exact main 0093 `a815153082e65b5f313a0c47a4960d569e35896d`, PR #34 merged; tree 16c30354528bb27f20ce3e61930919fa5503a589 matches candidate 11457056e82ba88ab6521b340f2d1077867b2c97. Branch 46014455864, PR 46015953356, main 46017070306 all 39/39 SUCCESS. Main foundation 140566809460: 93 contiguous pairs, 114 distinct PASS, 117 measured tables. COGS 140566809537 one PASS/24 races; previous temporal observations remain open. Historical 140566809841 five distinct, 140566809641/140566809721/140566809902/140566810059/140566810205 three each. 135 distinct foundation/COGS/historical suites plus twelve dedicated 0088–0093 upgrade/concurrency checks (140566809885/140566809865/140566809857/140566809984/140566810065/140566809844). Prior committed rows, existing functions and ACLs preserved. Coverage 23 VERIFIED PROTOTYPE /21 PARTIAL /13 absent. No production access.
- REVIEW-061: scanned all 93 exact main migrations for asset/depreciation table declarations/alterations/views (16+16+16+16+16+13); no fixed asset register found. 0039 transfer asset provenance is inventory valuation, not an internal fixed asset master; reviewed 0005 stock ledger, 0008 accounting and dictionary fixed asset register gap. 0094 free. Internal individual equipment identity distinct from sellable stock and financial account; tenant-local synthetic asset key and descriptive name are provisional identity metadata, no custody or financial policy approved.
- BUILD-061 candidate adds dormant inventory.stock_assets with tenant FK, unique tenant asset key, bounded display name, FORCE RLS zero policies, no runtime/executor grants. No duplicate catalog, quantity/balance, location/custody, conversion, acquisition, financial recognition, depreciation, disposal, movement, accounting or writer. Acceptance checks duplicate/conflicting identity, independent tenants, bounds, rollback, deny-all RLS and no catalog/stock/finance/audit/outbox effect; committed upgrade compares prior data including 0088–0093, functions/ACLs and actual competing duplicate key lock preserving original identity. No earlier migrations/tests modified. Expected 94 pairs, 118 tables, 40 jobs UNVERIFIED. Next exact branch/PR/main CI; fixed asset group becomes PARTIAL only after final verification (23/22/12). No production/legacy access.

## TEST-142 / REVIEW-062 / BUILD-062 — 2026-11-27
- Exact main 0094 `827314905dca1b36e6df261e9359564ad7f584db`, PR #35 merged; tree 17ec81bbbf1ac13d99d2b31cee8591b8c4155d43 matches candidate c833be058d3237da43061dbffe2a436f7db8fdbc. Branch 46020530005, PR 46023416100, main 46024457154 all 40/40 SUCCESS. Main foundation 140592125920: 94 contiguous pairs, 115 distinct PASS (116 lines), 118 measured tables. COGS 140592125892: 1 PASS/24 races; two temporal observations still open. Historical 140592125971 five distinct; 140592126136/140592126038/140592126219/140592126093/140592125859 three each. 136 distinct foundation/COGS/historical suites plus fourteen dedicated 0088–0094 upgrade/concurrency checks. 0094 upgrade 140592126671 confirmed prior rows/functions/ACLs preserved and actual duplicate lock. Coverage 23 VERIFIED PROTOTYPE /22 PARTIAL /12 absent. Checkpoints on PR #35 TEST-139/140/141 preserved.
- REVIEW-062: main migration listing 94, 0095 free; 0078–0087 canonical capture and 0089 consumer/receipt reviewed; 0090/0091 external metadata distinct. A recorded_at high-water cursor is unsafe for transactions committing out of order. Use existing composite receipt absence, stable bounded sort only; no cursor, no table, no delivery/lease/exactly-once promise. 
- BUILD-062 candidate 0095: SECURITY INVOKER read-only ops.pending_outbox_events(uuid,uuid,integer), explicit scope and 1–500 bounds, no runtime grants, no modifications to existing rows, policies, historical migration/test or function. No activation or credentials. SQL acceptance checks tenant/consumer scope, independent receipts, repeat batches, rollback and access denial. Dedicated upgrade preserves prior rows, functions, ACLs, RLS; real two-session late commit test. 95 pairs, 118 tables, 41 jobs expected UNVERIFIED. Next exact branch CI (including dedicated upgrade), PR CI, guarded merge and main CI. Existing integration coverage remains PARTIAL. Consumer authorization, claims, retry, backoff, retention and external delivery remain open. No legacy/production access.

## TEST-145 / REVIEW-063 / BUILD-063 — 2026-11-27
- Exact main 0095 `99386aabb7f5d5e4b9a23cf04edf74be6c6807cd`, PR #36 merged; tree 676cc6685abfc5b84d6886610d8bea1ec008c3cd matches candidate 1cda9fb22c6c9f18d4470f2e3ebb936737efa64b. Branch 46026492829, PR 46028515930, main 46030913273 all 41/41 SUCCESS. Foundation 140614159290: 95 contiguous pairs, 116 distinct PASS (117 lines), 118 tables. COGS 140614159539: PASS/24 races, two temporal observations still open. Dedicated 0095 job 140614159468 passed committed upgrade preservation and actual late commit enumeration. Coverage 23 VERIFIED PROTOTYPE /22 PARTIAL /12 absent; integration remains PARTIAL. TEST-143/144 on PR #36 preserved.
- REVIEW-063: 95 migrations and 40 branches inspected, 0096 free; reuse 0089 composite receipt PK and FKs, 0095 pending enumeration. No new table or parallel acknowledgement service. Provisional isolated bool result denotes inserted vs exact replay inside transaction, not durable commit or verified delivery. 
- BUILD-063 candidate 0096 adds SECURITY INVOKER ops.record_synthetic_outbox_receipt(uuid,uuid,uuid), existing unique-key conflict DO NOTHING preserves first timestamp, null input denial and tenant-aware FK rejection, no grants or policy change. SQL acceptance includes independent consumers, replay, rollback, previous event facts and ACL; committed upgrade compares prior rows, functions, ACLs, policies; two actual same-key races (first transaction rollback vs commit), checks blocker identity, exactly one receipt, repeat result and timestamp. No historical migration/test edits. Expected 96 pairs, 118 tables, 42 jobs UNVERIFIED. Next exact branch CI, PR CI, guarded merge and main CI. No external delivery, worker, lease, retry or final authorization, retention policy, production or legacy access.

## TEST-148 / REVIEW-064 / BUILD-064 — 2026-11-27
- Exact main 0096 `98526f6505334caa9d040700fdf5cbc456da4a60`, PR #37 merged; tree 8ec4436327c6db9711ff36846df3da01b10c27b6 matches candidate 44eebb2579a0b7863c2a18e8e01b500f2b2b5514. Branch 46032609062, PR 46033885182, main 46034864212 all 42/42 SUCCESS. Foundation 140627596185: 96 contiguous pairs, 117 distinct PASS (118 lines), 118 tables. COGS 140627590908: PASS/24 races, two temporal observations still open. Dedicated 0096 job 140627591280 passed upgrade preservation and observed blockers in both rollback and commit races; exact replay retained first timestamp. Coverage 23 VERIFIED PROTOTYPE /22 PARTIAL /12 absent. TEST-146/147 on PR #37 preserved.
- REVIEW-064: 96 migrations and 41 branches inspected, 0097 free; use existing 0090 inbound_inbox composite PK/FK, distinct inbound identity scope rather than outgoing receipt. No new table, provider identity contract, trust or external synchronization.
- BUILD-064 candidate 0097 adds SECURITY INVOKER ops.record_synthetic_inbound_identity(uuid,uuid,uuid), existing unique-key conflict DO NOTHING; null and foreign/unknown connection denial, exact replay, independent tenants/connections and rollback, no runtime grants or domain/outbox side effects. Committed upgrade compares existing rows/functions/ACLs/RLS policies; two actual competing same-key races (rollback vs commit), checks blocker identity, single committed identity and stable timestamp. No historical migration/test edits. Expected 97 pairs, 118 tables, 43 jobs UNVERIFIED. Next exact branch/PR/main CI. Provider trust, actual source ID mapping, payload, processing, retry and retention remain open. No production or legacy access.

## TEST-151 / REVIEW-065 / BUILD-065 — 2026-11-28
- Exact main 0097 `88d36fa9eab671ce6a5f84d10e3b9730119244df`, PR #38 merged; tree 9c1b9004689c23bd3852f08ea3a308bfcdc1538e matches candidate f88a0eef1aee111d596294509f3df0eac344291d. Branch 46036608834, PR 46038944265, main 46041871068 all 43/43 SUCCESS. Foundation 140651336560: 97 contiguous pairs, 118 distinct PASS (119 lines), 118 measured tables. COGS 140651336402: PASS/24 races; two temporal observations still open. Dedicated 0097 job 140651337039 verified exact replay, distinct connection and tenant scope, actual rollback and commit blockers and no domain/outbox effect. Coverage 23 VERIFIED PROTOTYPE /22 PARTIAL /12 absent. TEST-149/150 preserved on PR #38.
- REVIEW-065: 97 migrations and 42 branches checked; 0098 free. Existing 0091 composite mapping PK/FKs are sufficient for a synthetic registration contract. Do not copy product/price/stock; no silent remapping; existing many-to-one allowance unchanged and no provider cardinality/normalization approval. After this candidate review, reassess security, notification/workflow and other absent groups rather than indefinitely extending isolated integration primitives.
- BUILD-065 candidate 0098: SECURITY INVOKER ops.record_synthetic_external_variant_mapping(uuid,uuid,uuid,uuid), insert true, exact replay false, conflicting target SQLSTATE 23505, missing row after conflict 40001 (stricter isolation may require retry). No operational grants, new tables, policy change or domain mutation. Tests verify null/foreign/missing FK rejection, independent scope, exact replay and stable timestamp, conflict, rollback and no domain effects. Committed upgrade preserves prior rows/functions/ACLs/RLS; actual competing rollback, conflicting commit and replay races. No historical migrations/tests changed. Expected 98 pairs, 118 tables, 44 jobs UNVERIFIED. Next exact branch/PR/main CI. Provider trust, normalization, remapping, runtime and retention remain owner-gated. No production or legacy access.

## TEST-155 / REVIEW-066 / BUILD-066 — 2026-11-28
- Exact main 0098 `286855b2002b31fd264260ec765003c7923e6a8d`, PR #39 merged; tree 722c0ed288a28ef14b64f4fd1c7594cc89373304 matches candidate 118888d2555bd849bc5203c20b585e3ea1d453f0. Branch 46118647401, PR 46120391978, main 46121151526 all 44/44 SUCCESS. Foundation 140905724638: 98 contiguous pairs, 119 distinct PASS (120 lines), 118 measured tables. COGS 140905724732: PASS/24 races; two temporal observations remain open. Dedicated 0098 job 140905725012 verified three actual lock races and prior rows/functions/ACLs/RLS unchanged. Coverage 23 VERIFIED PROTOTYPE /22 PARTIAL /12 absent. TEST-152/153/154 on PR #39 preserved.
- REVIEW-066: 98 migrations and 43 branches checked, 0099 free. Existing 0001/0002 IAM, 0011 general tenant and membership settings/audit, 0088 auth sessions and 0090 connections do not store typed source restrictions. Dictionary security group absent. Candidate only a distinct normalized relation of dormant tenant-scoped source selectors, no second IAM, no secrets, no allow/deny or enforcement decision. Exact CIDR uniqueness (overlapping networks allowed provisionally, no precedence); country syntax only, not validated country or location. These are experimental shape decisions, not final policy.
- BUILD-066 candidate 0099 adds iam.security_policies (one row per candidate source selector; existing tenant FK, typed CIDR or two uppercase letters, exact uniqueness per tenant, forced deny-all RLS, no grants, writer, permission or active security policy). Tests cover IPv4/IPv6, duplicate and malformed inputs, independent tenants, unknown tenant, rollback, ACL/RLS even after temporary grants, existing IAM and no audit/outbox/session side effects. Committed upgrade snapshots all prior rows and selected function definitions/ACLs/RLS, real duplicate blockers in commit and rollback, independent tenant insert. No historical migration/test change. Expected 99 pairs, 119 tables, 45 jobs UNVERIFIED. Security group becomes PARTIAL only after final verification (23/23/11). No provider credentials, webhooks, IP/country evaluation, enforcement, production or legacy access. Next exact branch/PR/main CI.

## TEST-158 / REVIEW-067 / BUILD-067 — 2026-11-28
- Exact main 0099 `840965a1bb9490b16e338fe580a69742003a0922`, PR #40 merged; tree 70a7f163e9b5b392139d9717e14e975515eb4c6c matches candidate 999d8a0e38163fe5d6b19af53b061f95a7f716ca. Branch 46121881381, PR 46123249325, main 46123970076 all 45/45 SUCCESS. Foundation 140914318507: 99 contiguous pairs, 120 distinct PASS (121 lines), 119 measured tables. COGS 140914318771: PASS/24 races; two temporal observations remain open. Dedicated 140914318774 verified actual duplicate blockers, tenant isolation, prior rows/functions/ACLs/RLS unchanged. Coverage now 23 VERIFIED PROTOTYPE /23 PARTIAL /11 absent of 57. TEST-156/157 preserved on PR #40.
- REVIEW-067: 99 migrations and 44 branches checked, 0100 free. Reuse 0090 integration_connections composite tenant FK, not a second client, connection, user or secret store; distinct from 0088 user session metadata and 0099 source selectors. Provisional synthetic one-row-per-credential identity; multiple credential identities per existing connection allowed, one globally unique opaque reference UUID not shared across tenants or connections. No actual Vault locator/resolver or authority; actual credential ownership/cardinality, rotation, lifecycle, OAuth, scope, authorization and vault policy remain open. Never accept arbitrary caller reference as trusted in operational design; no operational exposure of uniqueness conflicts.
- BUILD-067 candidate 0100 adds iam.api_credentials_metadata, composite FK, scoped credential PK, unique opaque UUID reference, connection index, forced deny-all RLS, no grants, secret column, authentication or verification. Tests cover duplicate identity/reference, cross-tenant/missing connection denial, null, rollback, unchanged connections/IAM and deny-all even with temporary table grants. Committed upgrade compares all previous rows, selected functions, ACLs/RLS; actual cross-tenant same-reference blockers under rollback and commit plus independent reference insert. No historical migrations/tests changed. Expected 100 pairs, 120 tables, 46 jobs UNVERIFIED. Coverage remains 23/23/11; webhook and operational security remain open. Next exact branch/PR/main CI. No production or legacy access.

## TEST-161 / REVIEW-068 / BUILD-068 — 2026-11-28
- Exact main 0100 `b578390391745805999414a65edc181759edd4c4`, PR #41 merged; tree af2be59749ad3b17f8f90e2979d6c0cfe6c6220d matches candidate 8b0630d64b6af81166b13d7b261359380dc3fdae. Branch 46125384416, PR 46126962466, main 46127687143 all 46/46 SUCCESS. Foundation 140925812454: 100 contiguous pairs, 121 distinct PASS (122 lines), 120 measured tables. COGS 140925812380: PASS/24 races; two temporal observations remain open. Dedicated 140925812491 verified actual duplicate reference blockers and preservation of prior rows/functions/ACLs/RLS. Coverage 23 VERIFIED PROTOTYPE /23 PARTIAL /11 absent. TEST-159/160 on PR #41 preserved.
- REVIEW-068: 100 migrations and 45 branches checked, 0101 free. 0090 connections/inbound inbox, 0089 outbox consumers/receipts, 0100 credential metadata are distinct and reused; no new event store, credential store or connection master. Provisional inbound registration identity scoped to existing connection (tenant,connection,registration UUID), not provider identity, credential or URL. Outbound registration, provider signing, verified routing, ownership, lifecycle and replay policy remain open. After 0101 consider absent capability groups (notifications, workflow, AI and finance) rather than adding dormant integration metadata indefinitely.
- BUILD-068 candidate 0101 adds ops.webhook_registrations with composite PK/FK, FORCE RLS and zero policies/runtime grants, no endpoints, routing, secret, payload, verification, worker or delivery. Tests cover scoped duplicate rejection, multiple registrations, independent tenants/connections, cross-tenant/missing FK, null, rollback, unchanged IAM/connections, no inbox/outbox/credential/audit effects and deny-all despite temporary grants. Committed upgrade compares previous rows/selected functions/ACLs/RLS and actual duplicate blockers under commit and rollback plus independent inserts. No historical migrations/tests changed. Expected 101 pairs, 121 tables, 47 jobs UNVERIFIED. Coverage remains 23/23/11. Next exact branch/PR/main CI. No production or legacy access.

## TEST-165 / REVIEW-069 / BUILD-069 — 2026-11-28
- Exact main 0101 `2b0f682310ed1e2a8a02f2ae34632cdce89c779b`, PR #42 merged; tree 8e2ad38e492afc92bfcc702d210a093b9c40a697 matches candidate e0ff99b32d0263e529e106d5c485095ea09acb1f. Branch 46128369090, PR 46128942845, main 46131058921 all 47/47 SUCCESS. Foundation 140936067834: 101 contiguous pairs, 122 distinct PASS (123 lines), 121 measured tables. COGS 140936067893: PASS/24 races; two temporal observations remain open. Dedicated 140936068143 confirmed duplicate blockers and preservation of prior rows/functions/ACLs/RLS. Coverage 23 VERIFIED PROTOTYPE /23 PARTIAL /11 absent. TEST-162/163/164 preserved on PR #42.
- REVIEW-069: 101 migrations and 46 branches checked, 0102 free. Reuse 0001 iam.memberships, 0013 canonical CRM messages, 0073 stock alert requests (not consent), 0078–0087 existing outbox and 0089 consumers/receipts. Notification recipient intent is distinct from conversation content and consumer receipt; no duplicate event/customer/user/message/payload/queue. Provisional internal member/event relation only; no customer-facing notification, consent, module/permission audience, channel, delivery or lifecycle authorization. Membership deletion cascade preserves existing removal, outbox NO ACTION provisional retention guard. No operational recipient selection inferred from an event.
- BUILD-069 candidate 0102 adds ops.notifications with composite PK/FKs, member index, FORCE RLS zero policies/runtime grants. Tests cover duplicate intent, independent tenant/recipient, cross-tenant/missing event/member, null, rollback, membership cascade rollback, unchanged sources/IAM and deny-all despite temporary grants. Committed upgrade compares previous rows/selected functions/ACLs/RLS, actual duplicate blockers under commit/rollback and independent member/tenant inserts; snapshots before/after races ensure no domain effects. No historical migration/test changes. Expected 102 pairs, 122 tables, 48 jobs UNVERIFIED. Notifications group stays absent until exact main success (then 23/24/10), still partial; no delivery, read state, channel or customer-facing policy. Next branch/PR/main CI; then consider workflow or other absent groups. No production or legacy access.

## TEST-168 / REVIEW-070 / BUILD-070 — 2026-11-28
- Exact main 0102 `063be23d9452d29ac9e9fac542e1bc2b76082004`, PR #43 merged; tree 786f283ee2cf03b550edb53f52409dd39252a0ad matches candidate c6c28ebcddb15fedc95fc8621e8d2bfa444273a5. Branch 46132658151, PR 46133278144, main 46134740418 all 48/48 SUCCESS. Foundation 140947398221: 102 contiguous pairs, 123 distinct PASS (124 lines), 122 measured tables. COGS 140947398211: PASS/24 races; two temporal observations remain open. Dedicated 140947398339 confirmed duplicate blockers, independent recipients/tenants, membership cascade rollback and preservation of prior rows/functions/ACLs/RLS. Coverage 23 VERIFIED PROTOTYPE /24 PARTIAL /10 absent; notifications partial. TEST-166/167 preserved on PR #43.
- REVIEW-070: 102 migrations and 47 branches checked, 0103 free. Existing CRM queues, platform module decisions, procurement planning, article revisions, outbox and notification intent are separate canonical facts; no replacement, approval engine, job queue or duplicated domain data. Provisional single logical definition identity per tenant/key, with independent tenant reuse, no executable configuration or authority. Version/publication model, step/transition semantics, approved domain references, authorization, execution, rollback and retention unresolved. Read-only review of initially mistyped 0002_iam_platform.sql returned 404; corrected to 0002_iam_modules.sql, no mutation.
- BUILD-070 candidate 0103 adds ops.workflow_definitions with tenant FK, scoped PK and unique logical key, syntax guard, FORCE RLS zero policies/runtime grants. Tests cover key and ID duplication, independent tenants, missing tenant, invalid/null/long/empty key, rollback, unchanged prior domains and deny-all despite temporary grants. Committed upgrade compares previous rows/selected functions/ACLs/RLS and actual duplicate key blockers under commit/rollback, independent key/tenant inserts, snapshots before/after races. No historical migration/test changes. Expected 103 pairs, 123 tables, 49 jobs UNVERIFIED. Workflow group remains absent until exact main success (then 23/25/9), still partial. Next branch/PR/main CI; then consider AI domain or further missing groups. No production or legacy access.

## TEST-171 / TEST-172 / REVIEW-071 — 2026-11-28
- Greenfield isolated PostgreSQL / GitHub only. 0103 candidate c3d77f0d07dc7f94a75be3861ccef398666ffb74 branch run 46135385349 and PR run 46137375942 both 49/49 SUCCESS; PR foundation 140955593772 103 contiguous pairs, 125 PASS lines/124 distinct, 123 measured base tables; COGS 140955593627 PASS/24 races; dedicated upgrade 140955593697 PASS for prior rows/functions/ACL/RLS preservation and observed duplicate blocking in commit/rollback. PR #44 merged normally with expected head; main f0d4d1299a1dd24f95febb547bd3494096673e33, identical tree 9266ef43ca17f0fa37a5aa0e2cd7f05c6bc9d0cf. See https://github.com/mohamadhajabbasi-dev/unified-platform-core/pull/44#issuecomment-7238283702.
- Independent main run 46137931739, exact merged SHA, all 49 jobs retrieved with per_page=100. Latest observed 42 SUCCESS, 7 IN_PROGRESS, zero failed. Last fully verified main remains 0102 (063be23d9452d29ac9e9fac542e1bc2b76082004); coverage remains 23/24/10 until independent main success, then 23/25/9. Two COGS temporal observations remain OPEN: entitlement expiration after function return before COMMIT; stock DEFAULT timestamp before close although writer committed afterward (no cutoff crossing proven).
- Reviewed current complete tree, workflow and canonical outbox/receipt/inbox contracts, and checked 48 branches before creating upc-0104-outbox-claim-lease at exact merged main. This commit is documentation only; no database migration, historical test change, deployment, legacy access, operational credentials or worker. Independent main CI SHA unchanged. Workflow paths do not trigger DB CI for these documentation-only changes.
- Provisional next design in docs/OUTBOX_DESIGN_FA.md: one scoped current lease per existing event/consumer, not a second event master; transactional claim and fenced synthetic completion, existing receipts remain the unique completion fact. No actual delivery or exactly-once claim. Rollback of this documentation change via ordinary revert if required. Next exact action: check 46137931739 all 49 jobs and logs on exact main SHA; only after success update verification and coverage on the existing 0104 branch, then implement and test 0104. Do not recreate this branch or redo 0103. No production access.

## TEST-173 / BUILD-071 — 2026-11-28
- Exact main 0103 f0d4d1299a1dd24f95febb547bd3494096673e33, PR #44 merged; branch 46135385349, PR 46137375942, main 46137931739 all 49/49 SUCCESS. Main foundation 140957300322: 103 contiguous pairs, 125 PASS lines /124 distinct, 123 measured tables. COGS 140957300251 PASS/24 races; two temporal observations remain OPEN. Upgrade 140957300388 preserves prior rows/functions/ACL/RLS and observed duplicate blockers. Coverage 23 VERIFIED PROTOTYPE /25 PARTIAL /9 absent; workflow definition partial only.
- BUILD-071 candidate 0104 extends existing canonical outbox/consumer/receipt with one transient current claim per composite tuple, new SECURITY INVOKER claim and fenced synthetic completion, FORCE RLS default deny and no operational grants. Test-only lease duration 1–300 seconds; active lease refused, expiry replaces token, atomic receipt and claim removal, rollback, stale/expired token refused, replay returns false, legacy synthetic receipt conflict no duplicate. No delivery, worker, retry scheduler/backoff/dead-letter, retention, or external effect guarantee. Expiration checked after lease row lock, not at COMMIT; old privileged 0096 can race outside fenced contract, and completion can wait on receipt insert after expiry check; no runtime use authorized. Test claim/complete observed competing locks, commit/rollback, independent scope, real elapsed expiry and prior row/function/ACL/RLS preservation. No previous migration/test changed; expected 104 pairs /124 tables /50 jobs UNVERIFIED. Integration remains PARTIAL. Next exact branch CI, PR after all jobs success, exact PR CI, merge, independent main CI. No legacy/production access.

## TEST-179 / BUILD-072 — 2026-11-28
- Exact main 0104 5ec2555a8fdd44144222be2e461ce42c62aaacc5, PR #45 merged; identical tree 00cad75ad1c1d25e3e96a315958fa7fece2be061. Branch 46138682042, PR 46139490503, main 46140045132 all 50/50 SUCCESS. Main foundation 140963760683: 104 contiguous pairs, 126 PASS lines /125 distinct, 124 measured tables. COGS 140963760690 PASS/24 races; two temporal observations remain open. Upgrade 140963761202 confirms prior rows/functions/ACLs/RLS unchanged, actual claim/completion blockers, independent scope and one receipt per tuple. TEST-174–178 evidence in PR #45. Coverage remains 23/25/9; integration partial.
- BUILD-072 candidate 0105, separate branch upc-0105-outbox-retry-backoff from exact verified main. Extend existing ops.outbox_claims only: attempt_count (outstanding successful acquisitions, lower-bound 1 for existing rows), retry_not_before (finite explicit cooldown). Replace two reviewed functions via additive migration preserving signatures, owner and ACLs; new synthetic fail function locks same tuple, checks exact current token, expiry and receipt, rotates token, expires lease, sets bounded delay 1–300s. Duplicate/stale failure returns false, no extra count/cooldown; rollback restores state; no receipt on failure. No new table, queue, event or historical migration/test modifications. Existing 0104 tests run unchanged; committed upgrade compares original claim columns, all prior facts and ACL/RLS, plus actual failure/completion races and cooldown across commits. Expected 105 pairs, 124 tables, 51 jobs UNVERIFIED until exact branch/PR/main CI. No operational worker, policy for max attempts, dead-letter, error payload, delivery or exactly-once business effect; temporal check at lock not COMMIT; legacy 0096 privileged path outside fenced contract. No production or legacy access. Next: full exact branch CI, fix genuine failures, PR, exact PR CI, guarded merge, independent main CI.

## TEST-183 / REVIEW-073 — 2026-11-28
- 0105 merged via PR #46, exact main bb71cebbb358deec699da4fd617251a412c8339a, identical candidate tree 9a73028ee72357efa19e8b462d423de5b309e096. Branch 46140880416 and PR 46141611298 both 51/51 SUCCESS. PR foundation 140968568401 measured 105 contiguous pairs, 124 tables, 126 distinct PASS (127 lines); dedicated 140968568948 verified committed upgrade, prior rows/ACL/RLS and competing failure/completion. Independent main 46142867376: 50/51 success at check, remaining outbox-retry-backoff-upgrade. Main COGS 140972472083 PASS/24 races; both temporal observations remain OPEN. Last fully verified 0104; coverage 23/25/9. TEST-180–182 evidence on PR #46.
- Documentation-only branch upc-0106-outbox-worker-recovery created from merged main to persist checkpoint without mutating main or the exact CI SHA; this ref creation is a refinement of the earlier plan to defer all branch work. No 0106 SQL, worker or CI job added until independent main success. No legacy/production access. Next check exact main all 51 jobs and logs, then implement on this existing branch, do not recreate it.
## TEST-184 / BUILD-073 — 2026-11-28
- Exact main 0105 bb71cebbb358deec699da4fd617251a412c8339a, PR #46 merged, identical tree 9a73028ee72357efa19e8b462d423de5b309e096. Branch 46140880416, PR 46141611298, main 46142867376 all 51/51 SUCCESS. Main foundation 140972471784: 105 contiguous pairs, 127 PASS lines/126 distinct, 124 measured tables; dedicated 140972472194: previous claim columns/rows, ownership/ACL, other definitions and RLS preserved, observed failure/completion blockers, cooldown and reclaim count; COGS 140972472083 PASS/24 races, two temporal observations OPEN. Coverage 23/25/9 unchanged.
- BUILD-073 candidate 0106 on existing documentation branch upc-0106-outbox-worker-recovery: new read-only advisory ready selector excludes active lease and cooldown before LIMIT, preserves 0095 and all earlier functions; no new tables/queues, no runtime grants. Disposable fixture worker restricted to GitHub Actions, test service container ID, exact test database and synthetic namespace; committed claim separate from simulated no-op completion/failure. New SQL test and dedicated upgrade job compare prior rows/ACL/RLS/functions and exercise actual process kill/restart, elapsed expiry and cooldown, independent tenant/consumer, two workers on same remaining event, stale token, one receipt. No actual external delivery/effect idempotency, operational authorization, max attempt/dead-letter policy or commit-time lease guarantee; AC-09 not complete. Expected 106 pairs /124 tables /52 jobs UNVERIFIED. All older migrations/tests and jobs unchanged. No legacy/production access. Next exact branch CI, fix genuine failures, PR, exact PR CI, guarded merge, independent main CI.

## TEST-189 / BUILD-074 — 2026-11-28
- Exact main 0106 b05750a31dac541f5d163cde7cdfc2b0cf504b7a, PR #47 merged; identical tree 39d3307da64648fac245882f202b02fddbcb12fd. Branch 46143614387 attempt 1: COGS exit 1 unexplained, 51/52; attempt 2 all 52/52 SUCCESS unchanged SHA; fresh PR 46145117201 and main 46147963063 all 52/52 SUCCESS. Main foundation 140988060112: 106 contiguous pairs, 128 PASS lines/127 distinct, 124 measured tables; dedicated 140988060235 five PASS, actual process kill/restart, fresh fence, cooldown, one receipt, preserved canonical facts. COGS 140988060073 PASS/24 races; first failure not root-caused, both temporal observations OPEN. Coverage 23/25/9 unchanged. TEST-185–188 evidence retained on PRs #46/#47.
- BUILD-074 candidate 0107 on upc-0107-atomic-notification-effect from verified main. New privileged SECURITY INVOKER synthetic-only function uses existing scoped claim, receipt and notification intent; reserved fixture consumer key synthetic-notification-intent, one explicitly supplied member per consumer/event (no automatic audience). Receipt reservation precedes intent insertion; FK failure rolls both back; existing intent not duplicated; prior receipt does not generate effect; token/expiry/cooldown checked under lock and expiry rechecked after writes. Claim removal in same transaction. No new table, queue, external delivery, message rendering, runtime grant, provider idempotency or operational audience policy. Previous synthetic completion and receipt paths remain outside effect contract; membership cascade may remove intent later; no commit-time fence guarantee. Dedicated test verifies committed upgrade rows/functions/ACL/RLS, actual backend termination before commit, same-token retry, observed competing lock, one intent and receipt, independent tenant. Historical tests/migrations unchanged; expected 107 pairs, 124 tables, 53 jobs UNVERIFIED. No legacy/production access. Next exact branch CI, PR CI, merge and independent main gate.

## TEST-190 / FIX-074 — 2026-11-28
- 0107 branch run 46149217364 attempt 1 on ac9946552b62f749cf5f32e5558622d101c4b3d3: 52/53 SUCCESS. Foundation 140991866975: 107 contiguous migration/test pairs, 129 PASS lines/128 distinct, 124 tables. COGS 140991867196 PASS/24 races; both temporal observations OPEN. Dedicated 140991867073 failed with SQLSTATE 23505 users_pkey on b1070000-0000-0000-0000-000000000003 when committed upgrade fixture and standalone 0107 SQL acceptance overlapped in globally unique core.users.user_id. This is an isolated synthetic fixture collision, not evidence of a production regression; the database correctly rejected it.
- FIX-074: only the new unmerged 0107 upgrade script fixture user UUIDs 003/004/005 changed to 103/104/105 consistently; static check confirms disjoint user UUID sets with SQL acceptance and exact reversible substitution, unchanged assertions and intended same event IDs across tenant scopes. No migration, old test, production schema, permissions or workflow changes. Failed run retained. Updated handoff on same development branch, new full CI required before PR; no legacy/production access. 0106 remains last fully verified; 0107 candidate UNVERIFIED.

## TEST-195 / BUILD-075 — 2026-11-28
- Exact main 0107 9250adaac40bc1f536b0e53637531b26903bd3c5, PR #48 merged; tree 3f46cd0f2270f5ad538b6948ca941ac24ceb8008 identical to corrected candidate. Corrected branch 46149988562, fresh PR 46150907596 and main 46151659369 all 53/53 SUCCESS. Main foundation 140999404918: 107 contiguous pairs, 129 PASS lines/128 distinct, 124 tables. Dedicated 140999405253 five PASS including actual backend termination, rollback both intent and receipt, actual blocker and one committed effect/receipt, independent tenant and prior facts preserved. Retry upgrade 140999405363 38 PASS lines/37 distinct. COGS 140999404869 PASS/24 races, two temporal observations OPEN; historic initial 0106 COGS failure not root-caused. FIX-074 evidence retained, TEST-191–194 in PR #48. Coverage 23/25/9 unchanged.
- BUILD-075 candidate 0108 on upc-0108-atomic-inbound-mapping from verified main. New SECURITY INVOKER test-only function combines existing 0097 identity and 0098 mapping registration in one transaction, explicit reserved fixture adapter; duplicate identity returns false without effect, mapping FK/conflict raises and rolls back new identity, existing mapping unchanged. Earlier identity-only path not proof of effect; no payload equivalence, provider authentication or operational authorization. SQL acceptance and dedicated committed upgrade test use disjoint synthetic fixture namespaces, actual same-event blockers in rollback/replay, different-event same-mapping conflict, independent tenant/connection, prior rows/functions/ACL/RLS preserved and all other domain rows unchanged. No table, catalog mirror, product/price/stock mutation, real sync or external delivery. No historical migration/test edits. Expected 108 pairs /124 tables /54 jobs UNVERIFIED. Next exact branch CI, PR CI, guarded merge, independent main. No legacy/production access.

## TEST-200 / BUILD-076 — 2026-11-28
- Exact main 0108 9cdee1ab4bfe8b42ee5e039c95affe6bdacdef39, PR #49 merged, tree e1502ae0afe9ba3450c8b287e65dd77a111d6bf8 identical to tested candidate. Branch 46152338187, PR 46153082717, main 46154063187 all 54/54 SUCCESS. Foundation 141006713895: 108 contiguous pairs, 130 PASS lines/129 distinct, 124 measured tables. Dedicated 141006714206 seven PASS including actual rollback/replay/conflict blockers, independent tenant/connection and prior rows/functions/ACL/RLS and other canonical facts unchanged. COGS 141006713587 PASS/24 races, both temporal observations OPEN; 0106 initial failure not root-caused. TEST-196–199 evidence in PR #49. Coverage 23/25/9 unchanged.
- BUILD-076 candidate 0109 on upc-0109-security-selector-matching from verified main. New STABLE SECURITY INVOKER read-only test-only matcher reuses iam.security_policies. Host-only IPv4/IPv6, inclusive CIDR containment, all overlapping matches, supplied two ASCII uppercase letter country (not verified), null dimension omitted, both absent/unknown tenant/no match return zero rows, no policy precedence or permit/deny. No normalization of IPv4-mapped IPv6, no trusted source derivation, enforcement, runtime grant, authentication change, new table or secret. Acceptance includes scoped matches, boundaries, invalid inputs, unchanged rows, actual denial and forced RLS even after fixture grants. Dedicated committed upgrade snapshot and real concurrent uncommitted selector edits with independent readers, commit/rollback outcomes and restored fixture comparison. Disjoint fixture IDs. No historical migration/test changes. Expected 109 pairs /124 tables /55 jobs UNVERIFIED. Next exact branch CI, PR CI, guarded merge, independent main. No legacy/production access.


## TEST-201 / FIX-075 — 2026-11-28 15:05 UTC (18:35 +03:30)
- Disposable GitHub PostgreSQL prototype only. Main remains 0108 VERIFIED PROTOTYPE `9cdee1ab4bfe8b42ee5e039c95affe6bdacdef39`; candidate 0109 branch `upc-0109-security-selector-matching` old head `d82e09e34ef486e451fe518e1814c0992e772b04`. Final branch run 46157371518: 52/55 SUCCESS, 3 FAIL, all completed; no open PR. Full jobs fetched with per_page=100. Foundation 141016895652, COGS 141016895753, dedicated upgrade 141016895960 logs independently show syntax error at end of input, LINE 7 at the unparenthesized CASE in iam.match_synthetic_source_selectors (character 535). No accounting regression established by this failure.
- Minimal fix only in db/migrations/0109_security_selector_matching.sql: enclose CASE family(p_source_ip) WHEN 4 THEN 32 ELSE 128 END in parentheses to disambiguate the PL/pgSQL IF condition. Host-only check, exceptions, CIDR/country semantics, SECURITY INVOKER, ACL, FORCE RLS, existing schema/data and tests unchanged. No new table, no migration 0110, no changes to 0001–0108, no operational authorization, no legacy or production access. No new architecture or financial policy decision. Rollback: revert this unmerged candidate fix if necessary; no production changes. All prior risks including 0106 COGS initial failure, temporal observations, AC-09, IPv4-mapped normalization remain OPEN.
- Fixed candidate CI UNVERIFIED; expected 109 pairs, 124 tables, 55 jobs, coverage 23/25/9 (unchanged; measured 124 on 0108). First exact next action: check branch HEAD and full fresh push CI, all 55 jobs and foundation/COGS/dedicated logs; only then PR CI, guarded merge, independent main CI. No PR or merge before gates. Review was scoped to this syntax correction; full gap review and historical documentation reread remain pending before new capabilities.


## TEST-206 / REVIEW-077 / BUILD-077 — 2026-11-29
- TEST-206: exact main 0109 `2ab3eff8894c845d5754d060b96fbd108f24ea38`, PR #50 merged, tree `b503fcf842ca3345022839d1260cb518c3316704` identical to tested head `18ef0d60bd24b466d6bb7b6e6f97fb752b643a31`. Corrected branch 46158114966, PR 46158933910, independent main 46159930112 all 55/55 SUCCESS (full jobs per_page=100). Foundation 141024770331: 109 contiguous pairs, 131 PASS lines/130 distinct, 124 measured tables. Dedicated 141024770539: six PASS, including 0108 regression, host-only IPv4/IPv6/CIDR, default-deny RLS, committed upgrade preservation and independent reader commit/rollback. COGS 141024770372 PASS/24 races; both temporal observations OPEN, historic initial 0106 failure not root-caused. Retry upgrade 141024770671: 38 PASS/37 distinct. Earlier failed run 46157371518 retained; FIX-075 and TEST-202–205 evidence in PR #50. 0109 VERIFIED PROTOTYPE only. Coverage 23 VERIFIED PROTOTYPE /25 PARTIAL /9 NOT IMPLEMENTED, unchanged; AC-09, runtime authorization and mapped IPv6 normalization remain open.
- REVIEW-077: previous pinned REVIEW-055 scanned 0001–0087; rechecked 0088 and 0089–0109 for explicit auth session/revocation/OAuth/device references (no duplicate lifecycle). Current 57-row matrix recounted 23/25/9, and master PDF text all 14 pages reviewed; visual pages 1–9 and 11–14 reviewed, page 10 image unavailable but text read. Priority security gap: 0088 existing `iam.user_auth_sessions` tenant/member-scoped opaque metadata, composite membership FK, deny-all FORCE RLS. Existing `iam.db_principals`, `session_user`, membership roles and authorization remain separate; analytics sessions are not login sessions. 0110 absent from main and branch search before creating independent `upc-0110-synthetic-session-revocation`. No second session/user/tenant table, no credential or secret, no policy activation.
- BUILD-077: candidate 0110 adds only nullable `revocation_recorded_at` on existing `iam.user_auth_sessions`, no backfill/default, plus test-only SECURITY INVOKER function `iam.record_synthetic_session_revocation(uuid,uuid,uuid)` using conditional UPDATE on tenant/member/session and NULL marker. First transition true; absent/mismatched/already marked false; null inputs rejected. PostgreSQL row locking and recheck intended to serialize duplicates at READ COMMITTED; retry of rolled-back transition can succeed. Marker recording time is not commit time, token invalidation or valid-session proof. No grants, authentication/authorization changes, raw tokens, audit policy, expiry/issuer/device/platform session or retention approval. Privileged direct edits and existing membership cascade remain outside marker contract; no guarantee of operational revocation. Acceptance: synthetic null/mismatch/rollback/retry/deny-all ACL/RLS and membership cascade; committed upgrade snapshot of prior columns/rows, functions/ACL/RLS, real two-session blocker and commit/rollback outcomes, independent tenant and exact stable retry. Existing migrations/tests untouched; one additional CI job. Expected 110 contiguous pairs /124 tables /56 jobs, UNVERIFIED until branch, PR, independent main gates. Rollback before merge: discard/revert candidate branch only; no operational access. Next exact action: check pushed candidate SHA and all 56 CI jobs, fix any actual failures without weakening tests; only then PR, guarded merge and independent main. No legacy/production access.


## TEST-209 / REVIEW-078 / BUILD-078 — 2026-11-29
- TEST-209: exact main 0110 `a6a8b74323b5498411b647fcdfc3aa093c70294a`, PR #51 merged, tree `547f4bebfdd57af6fcff5ce3f94e19f0dd661a12` identical to tested head `47f83afae2278b549eb2796ed8ec56ec6a9027ba`. Branch 46238270675, PR 46238920171 and independent main 46240409524 all 56/56 SUCCESS (full jobs per_page=100). Main foundation 141275717877: 110 contiguous pairs, 132 PASS lines/131 distinct, 124 measured tables. COGS 141275718125 PASS/24 races; both temporal observations OPEN, 0106 initial failure not root-caused. Dedicated 141275718312 six PASS including 0109 regression, scoped first transition, rollback, deny-all ACL/RLS, membership cascade, actual competing blockers and independent tenant, stable marker, preserved prior facts/functions/ACL/RLS. TEST-207/208 evidence in PR #51. 0110 VERIFIED PROTOTYPE, not real login/token revocation. Coverage 23 VERIFIED PROTOTYPE /25 PARTIAL /9 NOT IMPLEMENTED, unchanged. AC-09, operational IAM, mapped IPv6 normalization and full restore remain OPEN.
- REVIEW-078: pinned 57-row matrix, backup design and 0071/0093 migrations/tests/upgrade scripts reviewed. Existing `ops.tenant_backup_jobs`, `ops.backup_snapshots`, `ops.restore_requests` are request/identity facts, not proof of recoverability; existing 0093 upgrade proves metadata only. Pinned tree scan found no actual tenant restore rehearsal script, no 0111 branch. Prior reviewed backup inventory and later tree filenames distinguish outbox recovery from tenant restore. Prioritize a real, narrowly scoped, disposable data-only rehearsal before proposing operational restore. No new schema/migration/table, second operational database, generic restore API, or backup metadata success flag. Branch `upc-0111-tenant-restore-rehearsal` uses 0111 only as work-stage label; migration 0111 remains unallocated.
- BUILD-078: adds `db/tests/recovery/tenant_restore_rehearsal.sh` and appends one separate CI job. Only GitHub Actions disposable PostgreSQL, fixed two synthetic tenants, fixed dormant `iam.security_policies` relation, explicit column list and temporary local CSV/checksum. Seed canonical request/snapshot/restore identities as synthetic fixtures; not production artifact binding. Export A and B separately; SHA-256 corruption check; committed post-snapshot divergence in both; reject wrong-tenant staged artifact before target mutation; explicit rollback preserves divergence; committed restore replaces only A rows using temporary staging and byte-for-byte export comparison; B retains newer state; compare all other table rows and prior functions, ACL/RLS, and test independent normal-role deny-all after synthetic grants. Temporary files removed; no upload or secrets. Checksum is corruption check, not signature or trusted manifest. No general tenant graph, live/concurrent writer protection, production authorization, platform approval, secure storage, recovery time/point guarantee, scheduling, backup retention, financial restore, runtime implementation, or shared-database PITR. These remain open. Test-only scope selected as technical rehearsal, not owner policy. Historical migrations/tests unchanged; expected 110 pairs /124 tables /57 CI jobs, UNVERIFIED until exact branch, PR and main CI. Rollback: discard unmerged candidate branch; no operational access. Next: verify pushed SHA and full branch CI, review dedicated/foundation/COGS logs, fix failures if needed, then PR CI, guarded merge and independent main. No new migration number consumed.


## TEST-212 / REVIEW-079 / BUILD-079 — 2026-11-29
- TEST-212: exact main `8b2e66a1fcf3b27ff679dbaf94e74b4498176493`, PR #52 merged, tree `1406c78600ace106a787ef7b91a52344f91a2604` identical to tested head `2d62ddfc7119cbda01eff98b0f372653224580c2`. Branch 46247296934, PR 46249661816, main 46250902373 all 57/57 SUCCESS (full jobs per_page=100). Foundation 141308679839: 110 contiguous pairs, 132 PASS lines/131 distinct, 124 measured tables. Dedicated 141308680143 five distinct PASS: scoped real CSV/checksum, corruption rejection, wrong-tenant artifact rejection before mutation, rollback, exact target recovery preserving other tenant changes and other facts/functions/ACL/RLS. COGS 141308679842 PASS/24 races; both temporal observations and 0106 initial failure remain open. Retry upgrade 141308680400 38 PASS/37 distinct. TEST-210/211 in PR #52. BUILD-078 VERIFIED PROTOTYPE, one dormant relation only. Coverage 23/25/9 unchanged; full tenant restore, AC-09, runtime authorization and mapped IPv6 normalization open.
- REVIEW-079: exact pinned 0099 selector schema, BUILD-078 script, backup design, workflow and recovery path inventory reviewed. No existing same-tenant restore/writer rehearsal found in pinned recovery directory. Scope deliberately cooperative advisory transaction lock only, no new runtime protocol or production policy. Existing BUILD-078 script asserts exactly 110 migrations while looping all files; before adding any later migration, preserve this historical test and explicitly review pinning its historical fixture migration prefix via CI isolation rather than silently rewriting/weakening assertions. Migration 0111 still free. Branch `upc-restore-writer-contention` separate, not a numbered migration.
- BUILD-079 adds only `db/tests/recovery/tenant_restore_writer_contention.sh` and a separate CI job. Fixed synthetic A/B tenants and existing dormant iam.security_policies; real CSV backup with checksum and temporary staging. Shared fixture-specific tenant-keyed transaction advisory lock for cooperating restore and insert. Observe actual blocker via pg_blocking_pids, independent reader sees prior committed state, other tenant commits before barrier release, same-tenant insert survives both restore COMMIT and ROLLBACK. Compare exact original/diverged row bytes and all other relation rows/functions/ACL/RLS. Explicit negative boundary test proves a privileged writer that does not acquire advisory lock can bypass it; no claim of comprehensive fencing. No table, schema change, migration, runtime grant, production restore or generic lock policy. Full tenant graph, real writers and enforced barrier, RPO/RTO, artifact trust/storage/retention and owner policy decisions remain open. Expected 110 pairs /124 tables /58 jobs, UNVERIFIED until exact branch, PR and independent main. Rollback discard unmerged candidate. Next verify pushed SHA, full CI and dedicated/foundation/COGS logs; fix actual failures only; then guarded PR/merge/main. No legacy/production access.


## TEST-216 / REVIEW-080 / BUILD-080 — 2026-11-29
- TEST-216: exact main `cd70148a70ab9528b6d977b06b47db04f62a1696`, PR #53 merged, tree `1126fc4d233627906c969ab18194afb597e832e2` identical to tested head `e00061f20e9157764f2af75279d925df2d8d8c74`. Branch 46251968438, PR 46258083688, independent main 46265939704 all 58/58 SUCCESS (full jobs per_page=100). Main foundation 141355803255: 110 contiguous pairs, 132 PASS lines/131 distinct, 124 measured tables. Dedicated contention 141355803072 three distinct PASS: actual same-tenant cooperative blocker, other tenant commits before release, post-barrier insert preserved, invisible uncommitted restore on COMMIT/ROLLBACK, explicit direct privileged writer bypass. Prior restore 141355803225 five distinct PASS. COGS 141355803046 PASS/24 races; both temporal observations OPEN; historic 0106 initial failure not root-caused. Retry 141355803215 38 PASS/37 distinct. TEST-213–215 in PR #53. BUILD-079 VERIFIED PROTOTYPE, not mandatory operational writer protection. Coverage 23/25/9 unchanged; AC-09, full tenant graph, runtime auth and operational restore open.
- REVIEW-080: exact pinned workflow, migration guard and both restore scripts inspected; BUILD-078 historical script applies all visible migrations and asserts exactly 110. check_migrations.py resolves directories relative to its own location and validates paired contiguous IDs. BUILD-079 current-schema script applies every migration without hard-coded count. Existing historical inputs must not be edited. AGENTS, target requirements/ERD and recent handoff consulted (long document outputs partly truncated); no legacy inspection. Technical CI isolation only, not a production design decision.
- BUILD-080 candidate on independent `upc-historical-restore-fixture`: new db/ci/run_historical_restore_rehearsal.sh; modifies only execution wiring of tenant-restore-rehearsal job, adding full history checkout and wrapper invocation. Wrapper verifies pinned verified main ancestry, executes current-tree migration guard, selects exact 110 paired SQL files plus original script and guard from pinned commit, rejects changes/deletions in those historical inputs with git diff, extracts exact files to temporary directory with git archive, asserts counts and runs original unchanged test and its checks, cleans temporary files. No permanent source copies or separate operational DB. Original BUILD-078 test and all historical SQL unchanged; current-schema BUILD-079 job and every other CI job retained. Historical job no longer tests new schema additions after 0110; the current-schema writer job remains but covers a narrower scenario, so future migration-specific restore regressions must be tested explicitly. No future suffix has been exercised yet; 0111 remains unallocated. Expected 110 pairs/124 tables/58 jobs, wrapper CI UNVERIFIED. Rollback discard unmerged branch. Next exact full branch CI, check historical wrapper success plus original five PASS and current-schema three PASS, Foundation/COGS and other jobs; then PR, guarded merge and independent main. After verification resume actual migration development, preserving historical fixture. No production/legacy access.
