-- T5-D execution facts on the existing immutable trip plan and canonical ledgers.
-- Existing departures stay historical facts; never fabricate driver acceptance.
CREATE TABLE delivery_trip_acceptance (
 installation_id uuid NOT NULL, branch_id uuid NOT NULL, trip_id uuid NOT NULL,
 driver_id uuid NOT NULL, actor_id uuid NOT NULL,
 request_id text NOT NULL CHECK(length(request_id) BETWEEN 1 AND 80),
 accepted_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(installation_id,branch_id,trip_id),
 FOREIGN KEY(installation_id,branch_id,trip_id) REFERENCES delivery_trip(installation_id,branch_id,id),
 FOREIGN KEY(installation_id,branch_id,driver_id) REFERENCES delivery_driver(installation_id,branch_id,id),
 FOREIGN KEY(installation_id,actor_id) REFERENCES app_user(installation_id,id)
);
CREATE TABLE delivery_trip_completion (
 installation_id uuid NOT NULL, branch_id uuid NOT NULL, trip_id uuid NOT NULL,
 actor_id uuid NOT NULL,
 request_id text NOT NULL CHECK(length(request_id) BETWEEN 1 AND 80),
 reconciliation jsonb NOT NULL CHECK(jsonb_typeof(reconciliation)='object'),
 completed_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(installation_id,branch_id,trip_id),
 FOREIGN KEY(installation_id,branch_id,trip_id) REFERENCES delivery_trip_departure(installation_id,branch_id,trip_id),
 FOREIGN KEY(installation_id,actor_id) REFERENCES app_user(installation_id,id)
);
CREATE TRIGGER t5d_acceptance_immutable BEFORE UPDATE OR DELETE ON delivery_trip_acceptance
 FOR EACH ROW EXECUTE FUNCTION erp_t3b_immutable();
CREATE TRIGGER t5d_completion_immutable BEFORE UPDATE OR DELETE ON delivery_trip_completion
 FOR EACH ROW EXECUTE FUNCTION erp_t3b_immutable();

-- Rebuildable read model, not a second posting engine. Every quantity and amount
-- comes from canonical immutable documents. Money/quantity JSON values are strings.
CREATE FUNCTION erp_t5d_trip_reconciliation(i uuid,b uuid,t uuid) RETURNS jsonb
 LANGUAGE sql VOLATILE AS $$
 WITH stops AS (
  SELECT s.order_id,s.order_version,o.revision,dt.warehouse_id
  FROM delivery_trip_stop s JOIN delivery_trip dt
   ON dt.installation_id=s.installation_id AND dt.branch_id=s.branch_id AND dt.id=s.trip_id
  JOIN sales_order o ON o.installation_id=s.installation_id
   AND o.branch_id=s.branch_id AND o.id=s.order_id
  WHERE s.installation_id=i AND s.branch_id=b AND s.trip_id=t
 ), sources AS (
  SELECT s.order_id,d.id AS dispatch_id,l.source_line,l.quantity_base AS issued,
   coalesce((SELECT sum(al.quantity_base) FROM delivery_trip_attempt_line al
    JOIN delivery_trip_attempt a ON a.installation_id=al.installation_id
     AND a.branch_id=al.branch_id AND a.id=al.attempt_id
    WHERE a.installation_id=i AND a.branch_id=b AND a.trip_id=t
     AND a.order_id=s.order_id AND al.dispatch_id=d.id AND al.source_line=l.source_line),0) AS delivered,
   coalesce((SELECT sum(rl.quantity_base) FROM delivery_trip_return_line rl
    JOIN delivery_trip_return r ON r.installation_id=rl.installation_id
     AND r.branch_id=rl.branch_id AND r.id=rl.return_id
    WHERE r.installation_id=i AND r.branch_id=b AND r.trip_id=t
     AND r.order_id=s.order_id AND rl.dispatch_id=d.id AND rl.dispatch_source_line=l.source_line),0) AS returned,
   EXISTS(SELECT 1 FROM inventory_ledger m WHERE m.installation_id=i AND m.branch_id=b
    AND m.warehouse_id=s.warehouse_id AND m.source_type='FULFILLMENT' AND m.kind='ISSUE'
    AND m.source_id=d.id AND m.source_line=l.source_line AND m.product_id=l.product_id
    AND m.delta_base=-l.quantity_base) AS issue_posted
  FROM stops s JOIN sales_trip_dispatch d ON d.installation_id=i AND d.branch_id=b
   AND d.order_id=s.order_id AND d.version_no=s.order_version AND d.warehouse_id=s.warehouse_id
  JOIN sales_trip_dispatch_line l ON l.installation_id=d.installation_id
   AND l.branch_id=d.branch_id AND l.dispatch_id=d.id
 ), orders AS (
  SELECT s.order_id,s.revision,
   coalesce((SELECT sum(amount) FROM customer_receivable_ledger
    WHERE installation_id=i AND branch_id=b AND order_id=s.order_id AND kind='SALE'),0) AS due,
   coalesce((SELECT -sum(amount) FROM customer_receivable_ledger
    WHERE installation_id=i AND branch_id=b AND order_id=s.order_id AND kind='PAYMENT'),0) AS paid,
   coalesce((SELECT sum(amount) FROM delivery_trip_attempt
    WHERE installation_id=i AND branch_id=b AND trip_id=t AND order_id=s.order_id),0) AS delivered_value,
   coalesce((SELECT sum(amount) FROM payment_receipt
    WHERE installation_id=i AND branch_id=b AND order_id=s.order_id),0) AS receipts,
   coalesce((SELECT sum(a.allocated) FROM payment_allocation a JOIN payment_receipt p
    ON p.installation_id=a.installation_id AND p.branch_id=a.branch_id AND p.id=a.receipt_id
    WHERE p.installation_id=i AND p.branch_id=b AND p.order_id=s.order_id),0) AS allocated
  FROM stops s
 ), cash AS (
  SELECT c.id,c.amount,
   coalesce((SELECT sum(l.amount) FROM delivery_cod_handover_line l
    WHERE l.installation_id=i AND l.branch_id=b AND l.collection_id=c.id),0) AS handed,
   EXISTS(SELECT 1 FROM payment_receipt p WHERE p.installation_id=i AND p.branch_id=b
    AND p.id=c.receipt_id AND p.order_id=c.order_id AND p.amount=c.amount AND p.method='CASH') AS receipt_posted
  FROM delivery_cod_collection c WHERE c.installation_id=i AND c.branch_id=b AND c.trip_id=t
 ), checks AS (
  SELECT EXISTS(SELECT 1 FROM delivery_trip_departure
    WHERE installation_id=i AND branch_id=b AND trip_id=t) AS departed,
   EXISTS(SELECT 1 FROM stops) AND NOT EXISTS(SELECT 1 FROM stops s
     WHERE NOT EXISTS(SELECT 1 FROM sources x WHERE x.order_id=s.order_id))
    AND NOT EXISTS(SELECT 1 FROM sources WHERE NOT issue_posted OR issued<>delivered+returned)
    AND NOT EXISTS(SELECT 1 FROM delivery_trip_return_line l JOIN delivery_trip_return r
     ON r.installation_id=l.installation_id AND r.branch_id=l.branch_id AND r.id=l.return_id
     JOIN delivery_trip dt ON dt.installation_id=r.installation_id
      AND dt.branch_id=r.branch_id AND dt.id=r.trip_id
     WHERE r.installation_id=i AND r.branch_id=b AND r.trip_id=t AND NOT EXISTS(
      SELECT 1 FROM inventory_ledger m WHERE m.installation_id=i AND m.branch_id=b
       AND m.warehouse_id=dt.warehouse_id AND m.kind='RETURN' AND m.source_type='FULFILLMENT'
       AND m.source_id=r.id AND m.source_line=l.source_line
       AND m.product_id=l.product_id AND m.delta_base=l.quantity_base)) AS stock_ok,
   NOT EXISTS(SELECT 1 FROM orders WHERE due<>delivered_value OR paid<0 OR paid>due
     OR receipts<>paid OR allocated<>paid) AS ar_ok,
   NOT EXISTS(SELECT 1 FROM cash WHERE NOT receipt_posted OR amount<>handed) AS cash_ok
 )
 SELECT jsonb_build_object(
  'canComplete',departed AND stock_ok AND ar_ok AND cash_ok,
  'departed',departed,'stockReconciled',stock_ok,'receivablesReconciled',ar_ok,'cashReconciled',cash_ok,
  'stopCount',(SELECT count(*) FROM stops),
  'remainingSourceCount',(SELECT count(*) FROM sources WHERE issued<>delivered+returned),
  'outstandingReceivable',(SELECT coalesce(sum(due-paid),0)::text FROM orders),
  'collectedCash',(SELECT coalesce(sum(amount),0)::text FROM cash),
  'handedCash',(SELECT coalesce(sum(handed),0)::text FROM cash),
  'cashOnHand',(SELECT coalesce(sum(amount-handed),0)::text FROM cash),
  'sources',coalesce((SELECT jsonb_agg(jsonb_build_object('orderId',order_id,'dispatchId',dispatch_id,
    'sourceLine',source_line,'issued',issued::text,'delivered',delivered::text,'returned',returned::text)
    ORDER BY dispatch_id,source_line) FROM sources),'[]'::jsonb),
  'orders',coalesce((SELECT jsonb_agg(jsonb_build_object('orderId',order_id,'revision',revision,
    'due',due::text,'paid',paid::text,'remaining',(due-paid)::text) ORDER BY order_id) FROM orders),'[]'::jsonb)
 ) FROM checks;
$$;

-- Serialize each execution header against completion BEFORE locking any order.
-- No posted fact is editable and no action can silently reopen a completed trip.
CREATE FUNCTION erp_t5d_lifecycle_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE tr delivery_trip%ROWTYPE; expected_actor uuid; snapshot jsonb;
BEGIN
 SELECT * INTO tr FROM delivery_trip WHERE installation_id=NEW.installation_id
  AND branch_id=NEW.branch_id AND id=NEW.trip_id FOR UPDATE;
 IF tr.id IS NULL OR tr.status<>'LOCKED' THEN RAISE EXCEPTION 'Trip must be locked'; END IF;
 IF EXISTS(SELECT 1 FROM delivery_trip_completion WHERE installation_id=NEW.installation_id
  AND branch_id=NEW.branch_id AND trip_id=NEW.trip_id)
 THEN RAISE EXCEPTION 'Completed trip is immutable'; END IF;
 IF TG_TABLE_NAME IN ('delivery_trip_acceptance','delivery_trip_departure') THEN
  SELECT e.account_user_id INTO expected_actor FROM delivery_driver d JOIN org_employee e
   ON e.installation_id=d.installation_id AND e.branch_id=d.branch_id AND e.id=d.employee_id
   JOIN app_user u ON u.installation_id=e.installation_id AND u.id=e.account_user_id
   WHERE d.installation_id=NEW.installation_id AND d.branch_id=NEW.branch_id
    AND d.id=tr.driver_id AND d.active AND e.active AND NOT u.disabled FOR SHARE OF d,e,u;
  IF expected_actor IS NULL OR expected_actor<>NEW.actor_id
  THEN RAISE EXCEPTION 'Only assigned active driver may accept or depart'; END IF;
  IF TG_TABLE_NAME='delivery_trip_acceptance' THEN
   IF NEW.driver_id<>tr.driver_id OR EXISTS(SELECT 1 FROM delivery_trip_departure
    WHERE installation_id=NEW.installation_id AND branch_id=NEW.branch_id AND trip_id=NEW.trip_id)
   THEN RAISE EXCEPTION 'Cannot backfill or change driver acceptance'; END IF;
  ELSIF NOT EXISTS(SELECT 1 FROM delivery_trip_acceptance
   WHERE installation_id=NEW.installation_id AND branch_id=NEW.branch_id
    AND trip_id=NEW.trip_id AND actor_id=NEW.actor_id AND driver_id=tr.driver_id)
  THEN RAISE EXCEPTION 'Driver acceptance required before departure'; END IF;
 END IF;
 IF TG_TABLE_NAME='delivery_trip_completion' THEN
  PERFORM o.id FROM sales_order o JOIN delivery_trip_stop s
   ON s.installation_id=o.installation_id AND s.branch_id=o.branch_id AND s.order_id=o.id
   WHERE s.installation_id=NEW.installation_id AND s.branch_id=NEW.branch_id
    AND s.trip_id=NEW.trip_id ORDER BY o.id FOR UPDATE OF o;
  snapshot:=erp_t5d_trip_reconciliation(NEW.installation_id,NEW.branch_id,NEW.trip_id);
  IF NOT (snapshot->>'canComplete')::boolean OR NEW.reconciliation IS DISTINCT FROM snapshot
  THEN RAISE EXCEPTION 'Trip stock, COD and AR must reconcile before completion'; END IF;
 END IF;
 RETURN NEW;
END $$;
DO $$ DECLARE n text; BEGIN
 FOREACH n IN ARRAY ARRAY['delivery_trip_acceptance','delivery_trip_departure','delivery_trip_attempt',
  'delivery_trip_return','delivery_cod_collection','delivery_cod_handover','delivery_trip_completion'] LOOP
  EXECUTE format('CREATE TRIGGER t5d_lifecycle_guard BEFORE INSERT ON %I FOR EACH ROW EXECUTE FUNCTION erp_t5d_lifecycle_guard()',n);
 END LOOP;
END $$;

-- Header guards alone are not enough: reject appending lines to a historical
-- document (including after completion). Only its constructing transaction may
-- add lines. xid comparison explicitly handles PostgreSQL transaction-id epochs.
CREATE FUNCTION erp_t5d_execution_line_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE trip_ref uuid; header_xid text; header_table text; header_id uuid;
BEGIN
 IF TG_TABLE_NAME='delivery_trip_attempt_line' THEN
  header_table:='delivery_trip_attempt';header_id:=NEW.attempt_id;
 ELSIF TG_TABLE_NAME='delivery_trip_return_line' THEN
  header_table:='delivery_trip_return';header_id:=NEW.return_id;
 ELSE header_table:='delivery_cod_handover';header_id:=NEW.handover_id;
 END IF;
 EXECUTE format('SELECT trip_id,xmin::text FROM %I WHERE installation_id=$1 AND branch_id=$2 AND id=$3',header_table)
  INTO trip_ref,header_xid USING NEW.installation_id,NEW.branch_id,header_id;
 IF trip_ref IS NULL OR header_xid IS DISTINCT FROM (txid_current()%4294967296)::text
 THEN RAISE EXCEPTION 'Posted execution document cannot receive additional lines'; END IF;
 PERFORM id FROM delivery_trip WHERE installation_id=NEW.installation_id
  AND branch_id=NEW.branch_id AND id=trip_ref FOR UPDATE;
 IF EXISTS(SELECT 1 FROM delivery_trip_completion WHERE installation_id=NEW.installation_id
  AND branch_id=NEW.branch_id AND trip_id=trip_ref)
 THEN RAISE EXCEPTION 'Completed trip is immutable'; END IF;
 RETURN NEW;
END $$;
DO $$ DECLARE n text; BEGIN
 FOREACH n IN ARRAY ARRAY['delivery_trip_attempt_line','delivery_trip_return_line','delivery_cod_handover_line'] LOOP
  EXECUTE format('CREATE TRIGGER t5d_00_execution_line_guard BEFORE INSERT ON %I FOR EACH ROW EXECUTE FUNCTION erp_t5d_execution_line_guard()',n);
 END LOOP;
END $$;
INSERT INTO role_permission(installation_id,role_id,permission_code)
 SELECT installation_id,id,'delivery.reconcile' FROM app_role
 WHERE code='PRIMARY_OWNER_MAIN' OR code LIKE 'OWNER_BRANCH_%' ON CONFLICT DO NOTHING;

-- A closed execution cannot acquire new stock sources through warehouse APIs.
CREATE FUNCTION erp_t5d_dispatch_completion_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE order_ref uuid; trip_ref uuid;
BEGIN
 IF TG_TABLE_NAME='sales_trip_dispatch' THEN order_ref:=NEW.order_id;
 ELSE
  SELECT order_id INTO order_ref FROM sales_trip_dispatch
   WHERE installation_id=NEW.installation_id AND branch_id=NEW.branch_id AND id=NEW.dispatch_id;
 END IF;
 SELECT t.id INTO trip_ref FROM delivery_trip t JOIN delivery_trip_stop s
  ON s.installation_id=t.installation_id AND s.branch_id=t.branch_id AND s.trip_id=t.id
  WHERE s.installation_id=NEW.installation_id AND s.branch_id=NEW.branch_id
   AND s.order_id=order_ref FOR UPDATE OF t;
 IF trip_ref IS NOT NULL AND EXISTS(SELECT 1 FROM delivery_trip_completion
  WHERE installation_id=NEW.installation_id AND branch_id=NEW.branch_id AND trip_id=trip_ref)
 THEN RAISE EXCEPTION 'Completed trip cannot receive new dispatch sources'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER t5d_dispatch_completion_guard BEFORE INSERT ON sales_trip_dispatch
 FOR EACH ROW EXECUTE FUNCTION erp_t5d_dispatch_completion_guard();
CREATE TRIGGER t5d_dispatch_line_completion_guard BEFORE INSERT ON sales_trip_dispatch_line
 FOR EACH ROW EXECUTE FUNCTION erp_t5d_dispatch_completion_guard();

-- Completed execution releases resources without mutating the historical plan.
CREATE OR REPLACE FUNCTION erp_employee_immutable_identity() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Employee history cannot be deleted'; END IF;
 IF (NEW.installation_id,NEW.branch_id,NEW.id,NEW.code,NEW.created_by,NEW.created_at)
   IS DISTINCT FROM
    (OLD.installation_id,OLD.branch_id,OLD.id,OLD.code,OLD.created_by,OLD.created_at)
 THEN RAISE EXCEPTION 'Employee identity is immutable'; END IF;
 IF NEW.revision<>OLD.revision+1 THEN RAISE EXCEPTION 'Employee revision required'; END IF;
 -- Direct SQL writers must not deactivate a canonical driver while an
 -- assigned trip is planned or locked. Application also locks this row.
 IF OLD.active AND NOT NEW.active AND EXISTS(
  SELECT 1 FROM delivery_driver d JOIN delivery_trip t
    ON t.installation_id=d.installation_id AND t.branch_id=d.branch_id
    AND t.warehouse_id=d.warehouse_id AND t.driver_id=d.id
  WHERE d.installation_id=OLD.installation_id
    AND d.branch_id=OLD.branch_id AND d.employee_id=OLD.id
    AND t.status IN ('PLANNED','LOCKED')
    AND NOT EXISTS(SELECT 1 FROM delivery_trip_completion c
     WHERE c.installation_id=t.installation_id AND c.branch_id=t.branch_id AND c.trip_id=t.id)
 ) THEN RAISE EXCEPTION 'Employee has an outstanding trip'; END IF;
 RETURN NEW;
END;
$$;
