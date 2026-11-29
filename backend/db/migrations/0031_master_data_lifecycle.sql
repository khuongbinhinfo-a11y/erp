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
