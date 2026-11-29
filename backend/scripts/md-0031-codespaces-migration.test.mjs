import {readFileSync} from "node:fs";
import test from "node:test";
import assert from "node:assert/strict";
import {BASE,RELEASE,BUCKET_S3_NAME,checkVersions,assertExactOperatorMigrationFiles,
 assertMdSchemaState,preservedRowJsonExpression,checkPrimaryMainSha,checkOperator,
 canonicalRemote,assertT5dInventoryView,assertDeliveryGrantsPreserved,
 assertNotInterrupted,restoreContainerCleanupArgs,safeOperatorSqlstate,
 mdSignatureSqlForTable} from "./md-0031-codespaces-migration.mjs";

test("MD 0031 operator pins exactly 30 prerequisites and no future migrations",()=>{
 assert.equal(BASE.length,30);
 assert.equal(BASE.at(-1),"0030_t5d_trip_execution.sql");
 assert.deepEqual(RELEASE,["0031_master_data_lifecycle.sql"]);
 assert.doesNotThrow(()=>checkVersions(BASE,"before"));
 assert.doesNotThrow(()=>checkVersions([...BASE,...RELEASE],"after"));
 assert.throws(()=>checkVersions(BASE,"after"),/DRIFT/);
 assert.doesNotThrow(()=>assertExactOperatorMigrationFiles([...BASE,...RELEASE]));
 assert.throws(()=>assertExactOperatorMigrationFiles([...BASE,...RELEASE,"0032_unknown.sql"]),/MISMATCH/);
 assert.ok(BUCKET_S3_NAME.startsWith("user-"));
});
test("MD 0031 schema verifies 11 columns, 4 enabled guards and one immutable journal",()=>{
 const valid={tables:"1",guards:"4",columns:"11",new_rows:"0"};
 assert.doesNotThrow(()=>assertMdSchemaState(valid,true));
 for(const k of ["tables","guards","columns"])
  assert.throws(()=>assertMdSchemaState({...valid,[k]:"0"},true),/RECONCILIATION/);
 assert.throws(()=>assertMdSchemaState({...valid,new_rows:"1"},true),/RECONCILIATION/);
 assert.doesNotThrow(()=>assertMdSchemaState({...valid,new_rows:"5"},false));
 const sql=readFileSync(new URL("../db/migrations/0031_master_data_lifecycle.sql",import.meta.url),"utf8");
 for(const name of ["inventory_lot_metadata_correction_immutable","catalog_sku_active_unit_guard",
  "catalog_unit_retirement_guard","inventory_lot_correction_required"])
  assert.ok(sql.includes(name),name);
});
test("MD row reconciliation excludes only newly additive directory columns",()=>{
 assert.equal(preservedRowJsonExpression("inventory_ledger"),"to_jsonb(x)");
 assert.equal(preservedRowJsonExpression("sales_order"),"to_jsonb(x)");
 for(const [table,fields] of Object.entries({
  installation:["revision"],branch:["active","revision"],warehouse:["active","revision"],
  inventory_storage_location:["revision"],delivery_vehicle:["revision"],
  catalog_unit:["id","active","revision"],inventory_product_lot:["revision"]
 })){
  const expr=preservedRowJsonExpression(table);
  for(const field of fields)assert.ok(expr.includes("'"+field+"'"),table+"."+field);
 }
});
test("MD 0031 is main-Codespaces-only and cannot apply without separate owner target approval",()=>{
 const sha="a".repeat(40), remote="https://github.com/gustavjung24-ops/ERP.git";
 const e={
  CODESPACES:"true",CODESPACE_NAME:"test-codespace",
  GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:"app.github.dev",
  GITHUB_TOKEN:"ghu_"+"x".repeat(30),
  GITHUB_REPOSITORY:"gustavjung24-ops/ERP",GITHUB_USER:"gustavjung24-ops",
  ERP_APPROVED_SHA:sha,
  ERP_TARGET_PROJECT_ID:"proj_ud3b1s5yn03vh0zp9cbs2upa",
  ERP_TARGET_DATABASE_ID:"db_jg2bl98hzi1jm06lwo0i4rqx"
 };
 assert.ok(canonicalRemote(remote));
 assert.doesNotThrow(()=>checkOperator(e,"main",sha,remote,[],false));
 assert.throws(()=>checkOperator(e,"main",sha,remote,[],true),/OWNER_MD/);
 const approved={...e,ERP_MD_MIGRATION_APPROVAL:"OWNER_APPROVED_MD_0031_ERP_DB"};
 assert.doesNotThrow(()=>checkOperator(approved,"main",sha,remote,[],true));
 assert.throws(()=>checkOperator(approved,"other",sha,remote,[],true),/ONLY_AUTHENTICATED/);
 assert.throws(()=>checkOperator(approved,"main",sha,remote,["backend/src/server.ts"],true),/WORKTREE/);
 assert.throws(()=>checkPrimaryMainSha("b".repeat(40),sha),/MOVED/);
 assert.throws(()=>assertNotInterrupted("SIGINT"),/INTERRUPTED/);
 assert.deepEqual(restoreContainerCleanupArgs("erp-md-pg-abcdef012345"),
  ["rm","--force","--volumes","erp-md-pg-abcdef012345"]);
});
test("MD 0031 cannot change existing driver grants and checks immutable stock view",()=>{
 const before=[{installation_id:"demo",role_id:"role",permission_code:"delivery.execute"}];
 assert.doesNotThrow(()=>assertDeliveryGrantsPreserved(before,[...before]));
 assert.throws(()=>assertDeliveryGrantsPreserved(before,[]),/GRANT_RECONCILIATION/);
 const script=readFileSync(new URL("./md-0031-codespaces-migration.mjs",import.meta.url),"utf8");
 for(const term of ["ERP_MD_BASE_0030_CHECKSUM_AND_DATA_PREFLIGHT_PASS",
   "DURABLE_BACKUP_AND_READBACK_PASS","ISOLATED_RESTORE_AND_0031_REHEARSAL_PASS",
   "ERP_MD_0031_MIGRATION_PASS_AND_RECONCILED","checkPreserved(initial",
   "assertMdSchemaState(result.rows[0],empty)","await verifyT5dInventoryView(pool)"])
  assert.ok(script.includes(term),term);
 assert.match(script,/const mode=|mode==="--apply"|mode==="--apply"/);
});

test("MD 0031 diagnostics expose only safe phase and SQLSTATE",()=>{
 assert.equal(safeOperatorSqlstate({code:"28P01",message:"password=secret"}),"28P01");
 assert.equal(safeOperatorSqlstate({code:"42703",detail:"customer data"}),"42703");
 assert.equal(safeOperatorSqlstate({code:"08006",connectionString:"postgres://secret"}),"08006");
 assert.equal(safeOperatorSqlstate({code:"0A000",detail:"unsupported statement"}),"0A000");
 assert.equal(safeOperatorSqlstate({code:"2F003"}),"2F003");
 assert.equal(safeOperatorSqlstate({code:"9Z999"}),"UNCLASSIFIED");
 assert.equal(safeOperatorSqlstate({code:"PASSWORD=private"}),"UNCLASSIFIED");
 assert.equal(safeOperatorSqlstate(new Error("raw postgres://secret")),"UNCLASSIFIED");
 assert.equal(safeOperatorSqlstate(null),"UNCLASSIFIED");
 const script=readFileSync(new URL("./md-0031-codespaces-migration.mjs",import.meta.url),"utf8");
 for(const stage of ["MINT_DB_CREDENTIAL","READ_DB_MIGRATION_HISTORY",
  "VERIFY_BASE_SCHEMA_AND_CHECKSUMS","READ_ONLY_BUSINESS_SIGNATURE",
  "READ_ONLY_DELIVERY_GRANTS","READ_ONLY_PREFLIGHT_PASS"])
  assert.ok(script.includes('markPhase("'+stage+'")'),stage);
 assert.ok(script.includes("ERP_MD_ERROR_MODE "));
 for(const stage of ["VERIFY_BACKUP_PREREQUISITES","CREATE_DURABLE_BACKUP",
  "REHEARSE_ISOLATED_RESTORE","APPLY_PRODUCTION_0031","RECONCILE_PRODUCTION_0031"])
  assert.ok(script.includes('markPhase("'+stage+'")'),stage);
 assert.ok(script.includes('operatorMode=mode==="--apply"?"APPLY":"CHECK"'));
});

test("MD 0031: entire JSONB-minus expression must cast to text before hashtextextended (42883 regression)",()=>{
 const renamed={
  installation:["revision"],branch:["active","revision"],
  warehouse:["active","revision"],inventory_storage_location:["revision"],
  delivery_vehicle:["revision"],catalog_unit:["id","active","revision"],
  inventory_product_lot:["revision"],
 };
 for(const [table,columns] of Object.entries(renamed)){
  const sql=mdSignatureSqlForTable(table);
  const value="(to_jsonb(x) - ARRAY["+columns.map(x=>"'"+x+"'").join(",")+"])::text";
  assert.ok(sql.includes("hashtextextended("+value+",0)"),table+" xor");
  assert.ok(sql.includes("hashtextextended("+value+",1)"),table+" sum");
  assert.ok(!sql.includes("ARRAY["+columns.map(x=>"'"+x+"'").join(",")+"]::text"),table+" invalid precedence");
 }
 const ledger=mdSignatureSqlForTable("inventory_ledger");
 assert.ok(ledger.includes("hashtextextended((to_jsonb(x))::text,0)"));
 const grants=mdSignatureSqlForTable("role_permission");
 assert.ok(grants.includes("WHERE NOT (permission_code=ANY($1::text[]))"));
});
