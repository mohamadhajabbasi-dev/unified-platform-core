-- 0119: dormant structural version/step metadata of the existing workflow.
-- Layout ordinals are NOT executable sequencing, publication or authorization.
BEGIN;
DO $$ BEGIN IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF; END $$;
CREATE TABLE ops.workflow_versions (
 tenant_id uuid NOT NULL,
 workflow_id uuid NOT NULL,
 version_no integer NOT NULL CHECK(version_no>0),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,workflow_id,version_no),
 FOREIGN KEY(tenant_id,workflow_id) REFERENCES ops.workflow_definitions(tenant_id,workflow_id)
);
CREATE TABLE ops.workflow_steps (
 tenant_id uuid NOT NULL,
 workflow_id uuid NOT NULL,
 version_no integer NOT NULL,
 step_key text NOT NULL CHECK(step_key ~ '^[a-z][a-z0-9_.-]{0,79}$'),
 layout_ordinal integer NOT NULL CHECK(layout_ordinal>0),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,workflow_id,version_no,step_key),
 UNIQUE(tenant_id,workflow_id,version_no,layout_ordinal),
 FOREIGN KEY(tenant_id,workflow_id,version_no) REFERENCES ops.workflow_versions(tenant_id,workflow_id,version_no)
);
ALTER TABLE ops.workflow_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE ops.workflow_versions FORCE ROW LEVEL SECURITY;
ALTER TABLE ops.workflow_steps ENABLE ROW LEVEL SECURITY;
ALTER TABLE ops.workflow_steps FORCE ROW LEVEL SECURITY;
REVOKE ALL ON ops.workflow_versions,ops.workflow_steps FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture;
COMMENT ON TABLE ops.workflow_versions IS 'Dormant synthetic version anchor for the existing tenant workflow identity and version-scoped structural steps. No current/published pointer, executable definition, lifecycle or runtime access. Explicit positive number is provisional, not gapless allocation.';
COMMENT ON TABLE ops.workflow_steps IS 'Dormant synthetic structural step keys and distinct positive layout ordinals within a version; not a transition graph, execution order, business action, permission, scheduling or run queue.';
COMMIT;
