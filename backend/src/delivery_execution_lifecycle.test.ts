import test from "node:test";
import assert from "node:assert/strict";
import {reconciliationToken} from "./delivery_execution_lifecycle.ts";
test("T5-D reconciliation token is canonical, quantity/money/revision sensitive",()=>{
 const a={sources:[{quantity:"9007199254740993.000001"}],amount:"9007199254740999",revision:3};
 assert.equal(reconciliationToken(a),reconciliationToken({revision:3,amount:a.amount,sources:a.sources}));
 for(const b of [{...a,amount:"9007199254741000"},{...a,revision:4},
  {...a,sources:[{quantity:"9007199254740993.000002"}]}])
  assert.notEqual(reconciliationToken(a),reconciliationToken(b));
 assert.match(reconciliationToken(a),/^[a-f0-9]{64}$/);
 assert.throws(()=>reconciliationToken({amount:0.1}));
});
