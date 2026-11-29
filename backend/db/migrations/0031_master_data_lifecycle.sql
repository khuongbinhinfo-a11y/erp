-- 0031 Master Data Lifecycle: additive metadata only, no historical rewrites.
-- Owner approval, durable backup, isolated restore and reconciliation required before Production.
ALTER TABLE installation
 ADD COLUMN revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0);
ALTER TABLE branch
 ADD COLUMN active boolean NOT NULL DEFAULT true,
 ADD COLUMN revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0);
ALTER TABLE warehouse
 ADD COLUMN active boolean NOT NULL DEFAULT true,
 ADD COLUMN revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0);
ALTER TABLE inventory_storage_location
 ADD COLUMN revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0);
ALTER TABLE delivery_vehicle
 ADD COLUMN revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0);
CREATE INDEX branch_active_lookup ON branch(installation_id,active,id);
CREATE INDEX warehouse_active_lookup ON warehouse(installation_id,branch_id,active,id);

-- Canonical unit conversion IDs are added without changing the historic composite key.
ALTER TABLE catalog_unit
 ADD COLUMN id uuid NOT NULL DEFAULT gen_random_uuid(),
 ADD COLUMN active boolean NOT NULL DEFAULT true,
 ADD COLUMN revision bigint NOT NULL DEFAULT 0 CHECK (revision>=0);
CREATE UNIQUE INDEX catalog_unit_scoped_id
 ON catalog_unit(installation_id,branch_id,id);
-- Metadata corrections preserve the lot identity and append their own audit fact.
ALTER TABLE inventory_product_lot
 ADD COLUMN revision bigint NOT NULL DEFAULT 0 CHECK (revision>=0);
CREATE TABLE inventory_lot_metadata_correction (
 installation_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 id uuid NOT NULL DEFAULT gen_random_uuid(),
 lot_id uuid NOT NULL,
 product_id uuid NOT NULL,
 before_expiry_date date,
 after_expiry_date date,
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 3 AND 500),
 actor_id uuid NOT NULL,
 request_id text NOT NULL CHECK(length(request_id) BETWEEN 1 AND 80),
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(installation_id,branch_id,id),
 FOREIGN KEY(installation_id,branch_id,product_id,lot_id)
   REFERENCES inventory_product_lot(installation_id,branch_id,product_id,id),
 FOREIGN KEY(installation_id,actor_id) REFERENCES app_user(installation_id,id)
);
CREATE INDEX inventory_lot_metadata_correction_lot
 ON inventory_lot_metadata_correction(installation_id,branch_id,lot_id,created_at,id);
CREATE TRIGGER inventory_lot_metadata_correction_immutable
 BEFORE UPDATE OR DELETE ON inventory_lot_metadata_correction
 FOR EACH ROW EXECUTE FUNCTION erp_t3b_immutable();

-- The same rule must protect import/CSV and non-HTTP writes, not just the form.
CREATE FUNCTION erp_active_unit_for_sku() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.active AND NOT EXISTS(
    SELECT 1 FROM catalog_unit u WHERE u.installation_id=NEW.installation_id
      AND u.branch_id=NEW.branch_id AND u.product_id=NEW.product_id
      AND u.unit_code=NEW.unit_code AND u.active FOR SHARE
 ) THEN
   RAISE EXCEPTION 'ACTIVE_SKU_REQUIRES_ACTIVE_UNIT' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END;
$$;
CREATE TRIGGER catalog_sku_active_unit_guard
 BEFORE INSERT OR UPDATE OF active,unit_code,product_id ON catalog_sell_sku
 FOR EACH ROW EXECUTE FUNCTION erp_active_unit_for_sku();
CREATE FUNCTION erp_unit_retirement_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF OLD.active AND NOT NEW.active AND EXISTS(
   SELECT 1 FROM catalog_sell_sku s
   WHERE s.installation_id=OLD.installation_id AND s.branch_id=OLD.branch_id
    AND s.product_id=OLD.product_id AND s.unit_code=OLD.unit_code AND s.active
 ) THEN
  RAISE EXCEPTION 'ACTIVE_SKU_STILL_USES_UNIT' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END;
$$;
CREATE TRIGGER catalog_unit_retirement_guard
 BEFORE UPDATE OF active ON catalog_unit
 FOR EACH ROW EXECUTE FUNCTION erp_unit_retirement_guard();

-- Older T3-B lock-all triggers remain strict for ledger/facts. Replace ONLY
-- metadata-directory triggers, never alter posted scope/issue immutability.
-- All PK/FK/lot codes, base quantities and identity attributes stay immutable.
DROP TRIGGER inventory_storage_location_immutable ON inventory_storage_location;
DROP TRIGGER inventory_product_lot_immutable ON inventory_product_lot;
CREATE FUNCTION erp_t3b_directory_metadata_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  RAISE EXCEPTION 'Inventory master records cannot be deleted' USING ERRCODE='23514';
 END IF;
 IF TG_TABLE_NAME='inventory_storage_location' THEN
  IF to_jsonb(NEW) - ARRAY['name','active','revision'] IS DISTINCT FROM
     to_jsonb(OLD) - ARRAY['name','active','revision']
     OR NEW.revision<>OLD.revision+1 THEN
   RAISE EXCEPTION 'Storage-location identity is immutable' USING ERRCODE='23514';
  END IF;
 ELSIF TG_TABLE_NAME='inventory_product_lot' THEN
  IF to_jsonb(NEW) - ARRAY['expiry_date','revision'] IS DISTINCT FROM
     to_jsonb(OLD) - ARRAY['expiry_date','revision']
     OR NEW.revision<>OLD.revision+1 THEN
   RAISE EXCEPTION 'Lot identity is immutable' USING ERRCODE='23514';
  END IF;
 END IF;
 RETURN NEW;
END;
$$;
CREATE TRIGGER inventory_storage_location_immutable
 BEFORE UPDATE OR DELETE ON inventory_storage_location
 FOR EACH ROW EXECUTE FUNCTION erp_t3b_directory_metadata_only();
CREATE TRIGGER inventory_product_lot_immutable
 BEFORE UPDATE OR DELETE ON inventory_product_lot
 FOR EACH ROW EXECUTE FUNCTION erp_t3b_directory_metadata_only();

-- Lot HSD can change only with a matching append-only correction receipt,
-- even when a privileged connection bypasses the HTTP API.
ALTER TABLE inventory_lot_metadata_correction
 ADD COLUMN revision bigint NOT NULL CHECK(revision > 0);
CREATE UNIQUE INDEX inventory_lot_correction_unique_revision
 ON inventory_lot_metadata_correction(installation_id,branch_id,product_id,lot_id,revision);
CREATE FUNCTION erp_t3b_lot_correction_required() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NOT EXISTS (
  SELECT 1 FROM inventory_lot_metadata_correction c
  WHERE c.installation_id=NEW.installation_id AND c.branch_id=NEW.branch_id
   AND c.product_id=NEW.product_id AND c.lot_id=NEW.id
   AND c.revision=NEW.revision
   AND c.before_expiry_date IS NOT DISTINCT FROM OLD.expiry_date
   AND c.after_expiry_date IS NOT DISTINCT FROM NEW.expiry_date
 ) THEN
  RAISE EXCEPTION 'LOT_EXPIRY_CORRECTION_RECEIPT_REQUIRED' USING ERRCODE='23514';
 END IF;
 RETURN NULL;
END;
$$;
CREATE CONSTRAINT TRIGGER inventory_lot_correction_required
 AFTER UPDATE ON inventory_product_lot
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
 WHEN (OLD.expiry_date IS DISTINCT FROM NEW.expiry_date)
 EXECUTE FUNCTION erp_t3b_lot_correction_required();
-- Old R1 trigger blocked every UPDATE once any historical SKU referenced a
-- conversion. Allow lifecycle columns only; keep identity and numeric factor
-- permanently immutable, including when no active SKU remains.
DROP TRIGGER catalog_unit_sku_immutability ON catalog_unit;
CREATE FUNCTION erp_r1_canonical_unit_lifecycle_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  RAISE EXCEPTION 'Unit conversions cannot be deleted' USING ERRCODE='23514';
 END IF;
 IF (NEW.installation_id,NEW.branch_id,NEW.product_id,NEW.unit_code,NEW.to_base)
    IS DISTINCT FROM
    (OLD.installation_id,OLD.branch_id,OLD.product_id,OLD.unit_code,OLD.to_base) THEN
  RAISE EXCEPTION 'Canonical unit identity/factor immutable' USING ERRCODE='23514';
 END IF;
 IF NEW.revision<>OLD.revision+1 THEN
  RAISE EXCEPTION 'Canonical unit revision must increase by one' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END;
$$;
CREATE TRIGGER catalog_unit_sku_immutability
 BEFORE UPDATE OR DELETE ON catalog_unit
 FOR EACH ROW EXECUTE FUNCTION erp_r1_canonical_unit_lifecycle_guard();

-- Serialize all T3-B stock scope writes against a metadata correction on the
-- same canonical lot, including writes originating in ANOTHER warehouse.
-- Row lock is rechecked after a concurrent expiry update under READ COMMITTED.
-- Do not weaken existing location, tracking or warehouse invariants.
CREATE OR REPLACE FUNCTION erp_t3b_validate_scope(
 p_t uuid,p_b uuid,p_w uuid,p_product uuid,p_location uuid,p_lot uuid
) RETURNS void LANGUAGE plpgsql AS $$
DECLARE req_location boolean;req_lot boolean;
BEGIN
 SELECT require_location,require_lot INTO req_location,req_lot
 FROM inventory_product_tracking WHERE installation_id=p_t AND branch_id=p_b
   AND warehouse_id=p_w AND product_id=p_product;
 IF coalesce(req_location,false) AND p_location IS NULL THEN
  RAISE EXCEPTION 'Required stock location missing'; END IF;
 IF coalesce(req_lot,false) AND p_lot IS NULL THEN
  RAISE EXCEPTION 'Required stock lot missing'; END IF;
 IF p_location IS NOT NULL AND NOT EXISTS(
  SELECT 1 FROM inventory_storage_location
  WHERE installation_id=p_t AND branch_id=p_b AND warehouse_id=p_w
   AND id=p_location AND active) THEN
  RAISE EXCEPTION 'Stock location unavailable'; END IF;
 IF p_lot IS NOT NULL THEN
  -- A mere EXISTS without row lock allowed a late cross-warehouse assignment
  -- to commit after its lot became expired.
  PERFORM 1 FROM inventory_product_lot
  WHERE installation_id=p_t AND branch_id=p_b AND product_id=p_product
   AND id=p_lot AND (expiry_date IS NULL OR expiry_date>=CURRENT_DATE)
  FOR SHARE;
  IF NOT FOUND THEN
   RAISE EXCEPTION 'Stock lot unavailable or expired';
  END IF;
 END IF;
END; $$;
