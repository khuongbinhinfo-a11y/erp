import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

// Compare the entire version/checksum ledger against the approved checkout.
// Never apply migrations as part of a Compute release.
export function readMigrationManifest(directory = fileURLToPath(new URL("../db/migrations/", import.meta.url))) {
 const names = readdirSync(directory).filter(name => /^\d{4}_[a-z0-9_]+\.sql$/.test(name)).sort();
 if (!names.length || names.some((name, index) => Number(name.slice(0, 4)) !== index + 1))
  throw Error("ERP_RELEASE_MIGRATION_MANIFEST_INVALID");
 return names.map(version => ({
  version,
  checksum: createHash("sha256").update(readFileSync(join(directory, version), "utf8")).digest("hex"),
 }));
}

export function assertExactMigrationHistory(rows, expected) {
 if (!Array.isArray(expected) || !expected.length || !Array.isArray(rows) ||
     rows.length !== expected.length ||
     rows.some((row, i) => !row || row.version !== expected[i].version ||
       row.checksum !== expected[i].checksum))
  throw Error("ERP_DB_MIGRATION_HISTORY_MISMATCH_NO_DEPLOY");
}
