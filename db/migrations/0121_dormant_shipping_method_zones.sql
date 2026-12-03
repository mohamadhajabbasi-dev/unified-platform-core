-- 0121: dormant structural method-zone relation; no shipping eligibility or rate policy.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'upc_greenfield_test' THEN RAISE EXCEPTION 'Test database required'; END IF;
 IF EXISTS (
  SELECT conrelid FROM pg_constraint WHERE contype='f'
  AND confrelid IN ('sales.shipping_methods'::regclass,'sales.shipping_zones'::regclass)
  GROUP BY conrelid HAVING count(DISTINCT confrelid)=2
 ) THEN RAISE EXCEPTION 'Existing method-zone relation; review before adding another'; END IF;
END $$;
CREATE TABLE sales.shipping_method_zones (
 tenant_id uuid NOT NULL,
 method_id uuid NOT NULL,
 zone_id uuid NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,method_id,zone_id),
 FOREIGN KEY(tenant_id,method_id) REFERENCES sales.shipping_methods(tenant_id,method_id),
 FOREIGN KEY(tenant_id,zone_id) REFERENCES sales.shipping_zones(tenant_id,zone_id)
);
CREATE INDEX shipping_method_zones_by_zone ON sales.shipping_method_zones(tenant_id,zone_id,method_id);
ALTER TABLE sales.shipping_method_zones ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.shipping_method_zones FORCE ROW LEVEL SECURITY;
REVOKE ALL ON sales.shipping_method_zones FROM PUBLIC,upc_runtime,upc_identity_writer,upc_platform_approver,upc_outbox_capture,upc_shipping_executor,upc_shipzone_executor,upc_sales_executor;
COMMENT ON TABLE sales.shipping_method_zones IS 'Dormant structural tenant-owned association of existing method and zone, not an enabled service, geographical membership, rate, checkout eligibility, shipment or executable delivery rule. No runtime access; future rate design may reuse this unique pair rather than create a parallel applicability master.';
COMMIT;
