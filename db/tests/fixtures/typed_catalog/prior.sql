\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE upc_typed_upgrade_admin LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_typed_upgrade_a LOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE upc_typed_upgrade_b LOGIN NOSUPERUSER NOBYPASSRLS;
GRANT upc_platform_approver,upc_billing_recorder TO upc_typed_upgrade_admin;
GRANT upc_runtime TO upc_typed_upgrade_a,upc_typed_upgrade_b;
INSERT INTO core.tenants(tenant_id,tenant_key,display_name) VALUES('d1340000-0000-4000-8000-000000000001','typed-upgrade-a','Synthetic A'),('d1340000-0000-4000-8000-000000000002','typed-upgrade-b','Synthetic B');
INSERT INTO core.users(user_id,identity_issuer,identity_subject) VALUES('d1340000-0000-4000-8000-000000000011','test','typed-upgrade-a'),('d1340000-0000-4000-8000-000000000012','test','typed-upgrade-b'),('d1340000-0000-4000-8000-000000000013','test','typed-upgrade-admin');
INSERT INTO iam.platform_staff_assignments(login_role,user_id,is_superadmin) VALUES('upc_typed_upgrade_admin','d1340000-0000-4000-8000-000000000013',true);
INSERT INTO iam.memberships(tenant_id,user_id) VALUES('d1340000-0000-4000-8000-000000000001','d1340000-0000-4000-8000-000000000011'),('d1340000-0000-4000-8000-000000000002','d1340000-0000-4000-8000-000000000012');
INSERT INTO iam.db_principals VALUES('upc_typed_upgrade_a','d1340000-0000-4000-8000-000000000001','d1340000-0000-4000-8000-000000000011'),('upc_typed_upgrade_b','d1340000-0000-4000-8000-000000000002','d1340000-0000-4000-8000-000000000012');
INSERT INTO iam.roles(tenant_id,role_key) VALUES('d1340000-0000-4000-8000-000000000001','typed-upgrader'),('d1340000-0000-4000-8000-000000000002','typed-upgrader');
INSERT INTO iam.role_grants SELECT tenant_id,role_id,p FROM iam.roles CROSS JOIN unnest(ARRAY['catalog.read','catalog.write','inventory.read','inventory.warehouse.write','content.read','content.write','platform.billing.read']) p WHERE role_key='typed-upgrader';
INSERT INTO iam.membership_roles SELECT m.tenant_id,m.user_id,r.role_id FROM iam.memberships m JOIN iam.roles r USING(tenant_id) WHERE r.role_key='typed-upgrader';
SET SESSION AUTHORIZATION upc_typed_upgrade_admin;
DO $seed$
DECLARE t uuid; m text; s uuid; i uuid; d date:=(statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
 FOREACH t IN ARRAY ARRAY['d1340000-0000-4000-8000-000000000001'::uuid,'d1340000-0000-4000-8000-000000000002'::uuid] LOOP
  s:=platform.create_subscription(t,'typed-upgrade-initial',CASE WHEN t='d1340000-0000-4000-8000-000000000001' THEN d-30 ELSE d END,CASE WHEN t='d1340000-0000-4000-8000-000000000001' THEN d ELSE d+30 END,'Synthetic initial',1000,'IRR');
  FOREACH m IN ARRAY ARRAY['catalog','inventory','content'] LOOP
   PERFORM platform.specify_purchased_module(t,s,m);
   PERFORM platform.record_module_decision(t,m,true,NULL,'Synthetic approval');
  END LOOP;
  i:=platform.issue_subscription_invoice(t,s,d+7);
  PERFORM platform.record_billing_payment(t,i,'synthetic','platform','typed-upgrade-initial-paid-'||t::text,1000,'IRR',clock_timestamp());
 END LOOP;
END $seed$;
RESET SESSION AUTHORIZATION;
INSERT INTO catalog.products(tenant_id,name,kind) VALUES('d1340000-0000-4000-8000-000000000001','Historical product','physical'),('d1340000-0000-4000-8000-000000000002','Historical product','physical');
INSERT INTO inventory.warehouses(tenant_id,warehouse_key,name) VALUES('d1340000-0000-4000-8000-000000000001','master-history','Historical warehouse'),('d1340000-0000-4000-8000-000000000002','master-history','Historical warehouse');
INSERT INTO content.articles(tenant_id,slug,title,body) VALUES('d1340000-0000-4000-8000-000000000001','master-history','Historical article','Synthetic'),('d1340000-0000-4000-8000-000000000002','master-history','Historical article','Synthetic');

INSERT INTO catalog.variants(tenant_id,variant_id,product_id,sku,name)
 SELECT tenant_id,CASE WHEN tenant_id='d1340000-0000-4000-8000-000000000001' THEN 'd1350000-0000-4000-8000-000000000001'::uuid ELSE 'd1350000-0000-4000-8000-000000000002'::uuid END,product_id,'label-test','Variant'
 FROM catalog.products WHERE tenant_id IN ('d1340000-0000-4000-8000-000000000001','d1340000-0000-4000-8000-000000000002');

SET SESSION AUTHORIZATION upc_typed_upgrade_b;
SELECT catalog.register_attribute_definition('old-color','Historical color') AS old_attribute \gset
SELECT catalog.set_variant_attribute_value('d1350000-0000-4000-8000-000000000002',:'old_attribute','Legacy free text');
SELECT catalog.register_variant_barcode('d1350000-0000-4000-8000-000000000002','000741');
RESET SESSION AUTHORIZATION;
COMMIT;
