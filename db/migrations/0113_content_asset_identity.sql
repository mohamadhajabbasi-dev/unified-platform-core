-- 0113: test-only canonical content asset identity and optional existing media association.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE TABLE content.assets (
 tenant_id uuid NOT NULL REFERENCES core.tenants(tenant_id),
 asset_id uuid NOT NULL CHECK(asset_id<>'00000000-0000-0000-0000-000000000000'::uuid),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,asset_id)
);
ALTER TABLE content.assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE content.assets FORCE ROW LEVEL SECURITY;
REVOKE ALL ON content.assets FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture;
ALTER TABLE catalog.product_media ADD COLUMN asset_id uuid;
ALTER TABLE catalog.product_media ADD CONSTRAINT product_media_asset_fk
 FOREIGN KEY(tenant_id,asset_id) REFERENCES content.assets(tenant_id,asset_id);
CREATE INDEX product_media_asset_idx ON catalog.product_media(tenant_id,asset_id) WHERE asset_id IS NOT NULL;
CREATE UNIQUE INDEX product_media_product_asset_uq ON catalog.product_media(tenant_id,product_id,asset_id) WHERE asset_id IS NOT NULL;
-- Existing table-level INSERT covers new columns. Preserve old NULL inserts
-- and old grants, but prevent this role from registering a synthetic binding.
CREATE POLICY media_asset_binding_dormant ON catalog.product_media AS RESTRICTIVE FOR INSERT TO upc_runtime
 WITH CHECK(asset_id IS NULL);
COMMENT ON TABLE content.assets IS 'Dormant opaque synthetic asset registration scoped to tenant. Not a real object locator, file existence proof, content hash deduplication, storage service, sharing or retention policy. No runtime grant.';
COMMENT ON COLUMN catalog.product_media.asset_id IS 'Optional same-tenant synthetic association on existing media row. Old storage_ref unchanged and unverified against registration. Runtime INSERT with nonnull binding prohibited; existing UPDATE grants omit asset_id. Existing scoped SELECT may see opaque association; no storage or registry access granted. No automatic backfill.';
COMMIT;
