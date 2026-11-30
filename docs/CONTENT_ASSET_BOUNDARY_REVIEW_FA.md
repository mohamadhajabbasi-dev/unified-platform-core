# REVIEW-086 — مرز مرجع فایل و دارایی محتوا

Status: technical review, not approved final architecture. Baseline main 41d12d2189f06b32939f7254aaaa52389f38a6dc.

## شواهد
- TARGET_ERD_V0_FA lists content.assets with tenant scope. Dictionary content_assets/theme_packages/theme_assignments group NOT IMPLEMENTED.
- 0013 content.articles has nullable cover_asset_ref text; 0074 captures it in historical revision JSON. Do not silently rewrite revision snapshots.
- 0015 catalog.product_media is product-specific media association with kind, storage_ref, alt_text and display_order. Do not create another product media association or copy product master. Existing uniqueness is tenant/product/storage_ref, not global object identity.
- Review of filenames and selected storage reference names is preliminary, not exhaustive. Full 112-migration reference inventory and actual constraints required before DDL.

## محدوده پیشنهادی بررسی بعدی
1. Inventory all storage references, opaque keys, URLs, attachments, release references and historical JSON across the current exact migration tree and approved ERD. Separate actual object identity from usage/presentation and backup metadata.
2. If no canonical object registry exists, propose a single tenant-scoped opaque object identity; existing article/media relationships remain canonical. Do not store file bodies, raw URLs containing credentials, actual paths, real metadata or secrets in GitHub.
3. Evaluate optional composite tenant FK additions rather than backfilling arbitrary historical text references. Reject cross-tenant association; no global deduplication by filename/hash; no deletion cascade assumption or activation policy. Preserve old reference readers, revisions, catalog outbox triggers and all historical migration/test files.
4. Identify owner decisions: storage provider/trust, object key semantics, sharing, permissions, retention/deletion, theme package provenance and version/assignment lifecycle. No production authorization. No new table until non-duplication and compatibility review complete.
5. Candidate acceptance if justified: synthetic tenant isolation, immutable canonical identity, exact duplicate/key conflict behavior, ACL/FORCE RLS, rollback, committed prior data and schema/ACL regression, actual concurrency. Scope may be narrowed after evidence. Migration 0113 is free, not allocated.

No storage service or legacy access, no operational changes, no final policy decision.
