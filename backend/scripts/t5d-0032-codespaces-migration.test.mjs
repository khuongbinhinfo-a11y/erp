import {readFileSync} from "node:fs";
import test from "node:test";
import assert from "node:assert/strict";
import {BASE,RELEASE,assertExactOperatorMigrationFiles,checkVersions,checkOperator,
 assertT5dCloseSchemaState,preservedRowJsonExpression,assertDeliveryGrantsPreserved,
 checkPrimaryMainSha,restoreContainerCleanupArgs} from "./t5d-0032-codespaces-migration.mjs";
test("T5-D close operator pins 31 prerequisites and exactly 0032",()=>{
 assert.equal(BASE.length,31);assert.equal(BASE.at(-1),"0031_master_data_lifecycle.sql");
 assert.deepEqual(RELEASE,["0032_t5d_execution_lifecycle.sql"]);
 assert.doesNotThrow(()=>checkVersions(BASE,"before"));
 assert.doesNotThrow(()=>checkVersions([...BASE,...RELEASE],"after"));
 assert.doesNotThrow(()=>assertExactOperatorMigrationFiles([...BASE,...RELEASE]));
 assert.throws(()=>assertExactOperatorMigrationFiles([...BASE,...RELEASE,"0033_future.sql"]),/MISMATCH/);
 assert.throws(()=>checkVersions(BASE,"after"),/DRIFT/);
});
test("T5-D completion schema and row preservation fail closed",()=>{
 const valid={tables:"2",guards:"14",functions:"4",new_rows:"0"};
 assert.doesNotThrow(()=>assertT5dCloseSchemaState(valid,true));
 for(const k of ['tables','guards','functions'])
  assert.throws(()=>assertT5dCloseSchemaState({...valid,[k]:'0'},true),/RECONCILIATION/);
 assert.throws(()=>assertT5dCloseSchemaState({...valid,new_rows:'1'},true),/RECONCILIATION/);
 for(const table of ['branch','warehouse','sales_order','payment_receipt','inventory_ledger'])
  assert.equal(preservedRowJsonExpression(table),'to_jsonb(x)');
 const baseline=[{installation_id:'i',role_id:'driver',permission_code:'delivery.reconcile'}];
 const owner=[{installation_id:'i',role_id:'owner',permission_code:'delivery.reconcile'}];
 assert.doesNotThrow(()=>assertDeliveryGrantsPreserved(baseline,[...baseline,...owner],owner));
 assert.throws(()=>assertDeliveryGrantsPreserved(baseline,owner,owner),/RECONCILIATION/);
});
test("T5-D 0032 cannot run outside authenticated main Codespaces or without exact approval",()=>{
 const sha='a'.repeat(40),remote='https://github.com/gustavjung24-ops/ERP.git';
 const e={CODESPACES:'true',CODESPACE_NAME:'test-codespace',
  GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:'app.github.dev',GITHUB_TOKEN:'ghu_'+'x'.repeat(30),
  GITHUB_REPOSITORY:'gustavjung24-ops/ERP',GITHUB_USER:'gustavjung24-ops',ERP_APPROVED_SHA:sha,
  ERP_TARGET_PROJECT_ID:'proj_ud3b1s5yn03vh0zp9cbs2upa',ERP_TARGET_DATABASE_ID:'db_jg2bl98hzi1jm06lwo0i4rqx'};
 assert.doesNotThrow(()=>checkOperator(e,'main',sha,remote,[],false));
 assert.throws(()=>checkOperator(e,'main',sha,remote,[],true),/APPROVAL/);
 const approved={...e,ERP_T5D_CLOSE_MIGRATION_APPROVAL:'OWNER_APPROVED_T5D_CLOSE_0032_ERP_DB'};
 assert.doesNotThrow(()=>checkOperator(approved,'main',sha,remote,[],true));
 assert.throws(()=>checkOperator({...approved,GITHUB_ACTIONS:'true'},'main',sha,remote,[],true));
 assert.throws(()=>checkPrimaryMainSha('b'.repeat(40),sha),/MOVED/);
 assert.deepEqual(restoreContainerCleanupArgs('erp-t5d-close-pg-abcdef012345'),
  ['rm','--force','--volumes','erp-t5d-close-pg-abcdef012345']);
 const src=readFileSync(new URL('./t5d-0032-codespaces-migration.mjs',import.meta.url),'utf8');
 for(const name of ['DURABLE_BACKUP_AND_READBACK_PASS','ISOLATED_RESTORE_AND_0032_REHEARSAL_PASS',
  'RECONCILE_PRODUCTION_0032','ownerAdditions','checkPreserved(initial'])assert.ok(src.includes(name),name);
});
