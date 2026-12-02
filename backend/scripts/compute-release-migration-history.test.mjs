import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createHash } from "node:crypto";
import { readMigrationManifest, assertExactMigrationHistory } from "./compute-release-migration-history.mjs";

test("approved checkout includes 0032 and verifies the complete history, not the retired R1 ten-row gate", () => {
 const expected = readMigrationManifest();
 assert.ok(expected.length >= 32);
 assert.equal(expected[31].version, "0032_t5d_execution_lifecycle.sql");
 assert.doesNotThrow(() => assertExactMigrationHistory(expected.map(row => ({ ...row })), expected));
 const wrongChecksum = expected.map(row => ({ ...row }));
 wrongChecksum[9].checksum = "0".repeat(64);
 for (const rows of [
  [], expected.slice(0,10), expected.slice(0,-1), [...expected,expected.at(-1)],
  [expected[1],expected[0],...expected.slice(2)], wrongChecksum,
  [...expected.slice(0,-1),{...expected.at(-1),version:"9999_unknown.sql"}],
 ]) assert.throws(() => assertExactMigrationHistory(rows, expected), /ERP_DB_MIGRATION_HISTORY_MISMATCH_NO_DEPLOY/);
});

test("manifest hashes exact UTF-8 files and rejects missing or duplicate sequence numbers", () => {
 const dir = mkdtempSync(join(tmpdir(), "erp-release-history-"));
 try {
  assert.throws(() => readMigrationManifest(dir), /ERP_RELEASE_MIGRATION_MANIFEST_INVALID/);
  const sql = "SELECT 1;\n";
  writeFileSync(join(dir,"0001_first.sql"),sql);
  writeFileSync(join(dir,"0003_third.sql"),sql);
  assert.throws(() => readMigrationManifest(dir), /ERP_RELEASE_MIGRATION_MANIFEST_INVALID/);
  writeFileSync(join(dir,"0002_second.sql"),sql);
  const expected = readMigrationManifest(dir);
  assert.equal(expected[0].checksum,createHash("sha256").update(sql).digest("hex"));
  assert.equal(expected.length,3);
  writeFileSync(join(dir,"0002_duplicate.sql"),sql);
  assert.throws(() => readMigrationManifest(dir), /ERP_RELEASE_MIGRATION_MANIFEST_INVALID/);
 } finally { rmSync(dir,{recursive:true,force:true}); }
});
