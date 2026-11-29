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
      AND u.unit_code=NEW.unit_code AND u.active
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
