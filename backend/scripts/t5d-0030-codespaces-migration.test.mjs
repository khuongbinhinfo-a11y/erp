import {readFileSync} from "node:fs";
import test from "node:test";
import assert from "node:assert/strict";
import {BASE,RELEASE,BUCKET_S3_NAME,checkVersions,assertExactOperatorMigrationFiles,
 assertT5dSchemaState,preservedRowJsonExpression,checkPrimaryMainSha,
 checkOperator,canonicalRemote,verifyOverrideGrants} from "./t5d-0030-codespaces-migration.mjs";

test("T5-D operator pins exactly 29 migrations before 0030",()=>{
 assert.equal(BASE.length,29);
 assert.equal(BASE.at(-1),"0029_iaa_employee_access.sql");
 assert.deepEqual(RELEASE,["0030_t5d_trip_execution.sql"]);
 assert.doesNotThrow(()=>checkVersions(BASE,"before"));
 assert.doesNotThrow(()=>checkVersions([...BASE,...RELEASE],"after"));
 assert.throws(()=>checkVersions(BASE,"after"),/DRIFT/);
 assert.doesNotThrow(()=>assertExactOperatorMigrationFiles([...BASE,...RELEASE]));
 assert.throws(()=>assertExactOperatorMigrationFiles([...BASE,...RELEASE,
  "0031_unapproved.sql"]),/MISMATCH/);
 assert.ok(BUCKET_S3_NAME.startsWith("user-"));
});
test("T5-D checks eight tables, 18 enabled triggers and TRIP mode",()=>{
 const valid={tables:"8",guards:"18",trip_mode:"1",new_rows:"0"};
 assert.doesNotThrow(()=>assertT5dSchemaState(valid,true));
 for(const name of ["tables","guards","trip_mode"])
  assert.throws(()=>assertT5dSchemaState({...valid,[name]:"0"},true),/RECONCILIATION/);
 assert.throws(()=>assertT5dSchemaState({...valid,new_rows:"1"},true),/RECONCILIATION/);
 assert.doesNotThrow(()=>assertT5dSchemaState({...valid,new_rows:"2"},false));
 assert.equal(preservedRowJsonExpression("org_employee"),"to_jsonb(x)");
 assert.equal(preservedRowJsonExpression("sales_fulfillment"),"to_jsonb(x)");
 assert.equal(preservedRowJsonExpression("payment_receipt"),"to_jsonb(x)");
});
test("T5-D only permits authenticated primary main and separate 0030 owner approval",()=>{
 const sha="a".repeat(40),e={
  CODESPACES:"true",CODESPACE_NAME:"example-branch",
  GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:"app.github.dev",
  GITHUB_TOKEN:"ghu_"+"x".repeat(30),GITHUB_REPOSITORY:"gustavjung24-ops/ERP",
  GITHUB_USER:"gustavjung24-ops",ERP_APPROVED_SHA:sha,
  ERP_TARGET_PROJECT_ID:"proj_ud3b1s5yn03vh0zp9cbs2upa",
  ERP_TARGET_DATABASE_ID:"db_jg2bl98hzi1jm06lwo0i4rqx",
 };
 const remote="https://github.com/gustavjung24-ops/ERP.git";
 assert.ok(canonicalRemote(remote));
 assert.doesNotThrow(()=>checkOperator(e,"main",sha,remote,[],false));
 assert.throws(()=>checkOperator(e,"main",sha,remote,[],true),/OWNER_T5D/);
 assert.throws(()=>checkOperator(e,"other",sha,remote,[],false),/ONLY_AUTHENTICATED/);
 assert.throws(()=>checkOperator(e,"main",sha,remote,["backend/src/server.ts"],false),/WORKTREE/);
 const approved={...e,ERP_T5D_MIGRATION_APPROVAL:"OWNER_APPROVED_T5D_0030_ERP_DB"};
 assert.doesNotThrow(()=>checkOperator(approved,"main",sha,remote,[],true));
 assert.throws(()=>checkPrimaryMainSha("b".repeat(40),sha),/MOVED/);
});
test("T5-D post-migration check also verifies owner permissions",async()=>{
 const script=readFileSync(new URL("./t5d-0030-codespaces-migration.mjs",import.meta.url),"utf8");
 assert.match(script,/if\(v\.length===30\)[\s\S]{0,200}verifyOverrideGrants\(pool,"after"\)/);
 let queries=0;
 const okay={query:async(sql,args)=>{
   queries++;assert.match(sql,/role_permission/);
   assert.deepEqual(args,[["delivery.execute","delivery.cod.handover"]]);
   return {rows:[{missing:"0"}]};
 }};
 await verifyOverrideGrants(okay,"before");
 assert.equal(queries,0);
 await verifyOverrideGrants(okay,"after");
 assert.equal(queries,1);
 const missing={query:async()=>({rows:[{missing:"1"}]})};
 await assert.rejects(()=>verifyOverrideGrants(missing,"after"),/T5D_OWNER_PERMISSION/);
});

test("0030 ledger schema is append-only and adds no alternate payment ledger",()=>{
 const sql=readFileSync(new URL("../db/migrations/0030_t5d_trip_execution.sql",import.meta.url),"utf8");
 const tables=[...sql.matchAll(/CREATE TABLE\s+(\w+)/g)].map(x=>x[1]);
 assert.equal(tables.length,8);
 assert.equal([...sql.matchAll(/CREATE (?:CONSTRAINT )?TRIGGER\s+t5d_\w+/g)].length,18);
 assert.match(sql,/CREATE TABLE delivery_cod_collection/);
 assert.match(sql,/CREATE TABLE delivery_cod_handover_line/);
 assert.match(sql,/CREATE OR REPLACE VIEW inventory_scope_balance/);
 assert.doesNotMatch(sql,/DROP TABLE|TRUNCATE TABLE|DELETE FROM delivery_trip/i);
});
