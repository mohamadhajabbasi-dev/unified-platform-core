-- 0112: dormant OAuth application registration identity, not an OAuth server.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE TABLE iam.oauth_clients (
 tenant_id uuid NOT NULL,
 client_registration_id uuid NOT NULL DEFAULT gen_random_uuid(),
 application_id uuid NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,client_registration_id),
 FOREIGN KEY(tenant_id,application_id) REFERENCES platform.applications(tenant_id,application_id)
);
CREATE INDEX oauth_clients_application_idx ON iam.oauth_clients(tenant_id,application_id);
ALTER TABLE iam.oauth_clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE iam.oauth_clients FORCE ROW LEVEL SECURITY;
REVOKE ALL ON iam.oauth_clients FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture;
ALTER TABLE iam.user_auth_sessions ADD COLUMN oauth_client_registration_id uuid;
ALTER TABLE iam.user_auth_sessions ADD CONSTRAINT user_auth_sessions_oauth_client_fk
 FOREIGN KEY(tenant_id,oauth_client_registration_id) REFERENCES iam.oauth_clients(tenant_id,client_registration_id);
CREATE INDEX user_auth_sessions_oauth_client_idx ON iam.user_auth_sessions(tenant_id,oauth_client_registration_id) WHERE oauth_client_registration_id IS NOT NULL;
COMMENT ON TABLE iam.oauth_clients IS 'Dormant synthetic registration subordinate to an existing tenant application; not a second application master or external OAuth client_id, issuer, credential, redirect, scope or trust decision. No runtime grants or authorization. Tenant identity scope and cardinality are provisional.';
COMMENT ON COLUMN iam.user_auth_sessions.oauth_client_registration_id IS 'Optional same-tenant synthetic provenance reference only, not proof of authenticated client or authorized session; no backfill or enforcement.';
COMMIT;
