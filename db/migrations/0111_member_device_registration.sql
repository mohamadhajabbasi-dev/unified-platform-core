-- 0111: dormant member/device association and optional synthetic session binding.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE TABLE iam.member_device_registrations (
 tenant_id uuid NOT NULL,
 user_id uuid NOT NULL,
 registration_id uuid NOT NULL DEFAULT gen_random_uuid(),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,user_id,registration_id),
 FOREIGN KEY(tenant_id,user_id) REFERENCES iam.memberships(tenant_id,user_id) ON DELETE CASCADE
);
ALTER TABLE iam.member_device_registrations ENABLE ROW LEVEL SECURITY;
ALTER TABLE iam.member_device_registrations FORCE ROW LEVEL SECURITY;
REVOKE ALL ON iam.member_device_registrations FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture;
ALTER TABLE iam.user_auth_sessions ADD COLUMN device_registration_id uuid;
ALTER TABLE iam.user_auth_sessions ADD CONSTRAINT user_auth_sessions_member_device_fk
 FOREIGN KEY(tenant_id,user_id,device_registration_id) REFERENCES iam.member_device_registrations(tenant_id,user_id,registration_id);
CREATE INDEX user_auth_sessions_device_registration_idx ON iam.user_auth_sessions(tenant_id,user_id,device_registration_id) WHERE device_registration_id IS NOT NULL;
COMMENT ON TABLE iam.member_device_registrations IS 'Dormant synthetic association identity scoped to an existing member, not a physical device master, licensed device, analytics installation, credential, attestation or approved device. No hardware identifiers, secrets, runtime grants or authorization. Provisional membership cascade only.';
COMMENT ON COLUMN iam.user_auth_sessions.device_registration_id IS 'Optional same-member synthetic association; NULL means not linked, non-NULL does not establish device trust or session validity. No automatic backfill or enforcement.';
COMMIT;
