import test from "node:test";
import assert from "node:assert/strict";
import {randomUUID} from "node:crypto";
import {resolve} from "node:path";
import {Pool} from "pg";
import type {AddressInfo} from "node:net";
import {applyMigrations} from "./migrate.ts";
import {bootstrapInstallation} from "./bootstrap.ts";
import {buildApp} from "./server.ts";
import {isDatabaseReady} from "./db.ts";

const connection=process.env.DATABASE_URL;
const isCi=(()=>{
 try{const u=new URL(connection??"");
  return ["localhost","127.0.0.1"].includes(u.hostname)&&u.pathname==="/erp_ci";
 }catch{return false;}
})();
test("T5-D: real PG dispatch, driver attempt, custody return, AR, COD and handover",{skip:!isCi},async()=>{
 const admin=new Pool({connectionString:connection,max:2});
 const name="erp_ci_t5d_"+randomUUID().replaceAll("-","").slice(0,12);
 let db:Pool|null=null,app:ReturnType<typeof buildApp>|null=null;
 try{
  await admin.query('CREATE DATABASE "'+name+'"');
  const dsn=new URL(connection!);dsn.pathname="/"+name;
  db=new Pool({connectionString:dsn.toString(),max:10,query_timeout:25000});
  db.on("error",()=>{});
  assert.equal((await applyMigrations(db,resolve(process.cwd(),"db/migrations"))).applied.length,32);
  const password="t5d-"+randomUUID();
  const root=await bootstrapInstallation(db,{code:"t5d",displayName:"Delivery execution",
   adminLogin:"owner",adminPassword:password});
  const {installationId:t,branchId:b,warehouseId:w,actorId:owner}=root;
  app=buildApp(()=>isDatabaseReady(db!),async()=>true,{
   pool:db,installationId:t,allowedOrigin:"https://erp.example.test",
   throttleSecret:"test-"+randomUUID()});
  await new Promise<void>(done=>app!.listen(0,"127.0.0.1",done));
  const origin="http://127.0.0.1:"+(app.address() as AddressInfo).port;
  async function call(path:string,method="GET",body?:unknown,token?:string,
   headers:Record<string,string>={}){
   const r=await fetch(origin+path,{method,headers:{
    origin:"https://erp.example.test",...(body===undefined?{}:{"content-type":"application/json"}),
    ...(token?{authorization:"Bearer "+token}:{}),...headers},
    body:body===undefined?undefined:JSON.stringify(body)});
   return {status:r.status,data:r.status===204?{}:await r.json() as Record<string,any>};
  }
  const login=await call("/v1/auth/login","POST",{loginName:"owner",password});
  assert.equal(login.status,200,JSON.stringify(login.data));
  const token=login.data.token as string;
  const write=(path:string,payload:unknown,revision=0,key="t5d-"+randomUUID())=>
   call(path,"POST",payload,token,{"if-match":String(revision),"idempotency-key":key});
  const cat=(name:string,payload:Record<string,unknown>)=>
   write("/v1/catalog/"+name,{branchId:b,...payload});
  const customer=await cat("customers",{code:"T5DC",name:"Khách giao chuyến"});
  const list=await cat("price-lists",{code:"T5DPL",name:"Bảng giá chuyến"});
  const product=await cat("products",{code:"T5DP",name:"Sản phẩm",baseUnit:"cai"});
  for(const x of [customer,list,product])assert.equal(x.status,201,JSON.stringify(x.data));
  assert.equal((await cat("prices",{priceListId:list.data.id,productId:product.data.id,
   amount:"1000",discountRate:"0",effectiveAt:"2026-01-01T00:00:00Z"})).status,201);
  assert.equal((await write("/v1/inventory/openings",{
   branchId:b,warehouseId:w,productId:product.data.id,quantity:"10"})).status,201);
  const order=await write("/v1/sales/orders",{
   branchId:b,customerId:customer.data.id,priceListId:list.data.id,
   shipping:{warehouseId:w,deliveryChoice:"TRIP",customerMode:"EXISTING",
    collectionPolicy:"CREDIT_TERMS",deliveryAddress:"Đường T5D, Cần Thơ, Việt Nam"},
   lines:[{productId:product.data.id,quantity:"4"}]});
  assert.equal(order.status,201,JSON.stringify(order.data));
  const orderId=order.data.id as string;
  assert.equal((await write("/v1/sales/orders/"+orderId+"/confirm",{branchId:b})).status,200);
  const s={branchId:b,warehouseId:w};
  const staff=await write("/v1/delivery/employees",{...s,code:"T5DSTAFF",
   fullName:"Tài xế kiểm thử"});
  assert.equal(staff.status,201,JSON.stringify(staff.data));
  await db.query(`UPDATE org_employee SET account_user_id=$4,revision=revision+1
   WHERE installation_id=$1 AND branch_id=$2 AND id=$3`,
   [t,b,staff.data.employee.id,owner]);
  const driver=await write("/v1/delivery/drivers",{...s,employeeId:staff.data.employee.id});
  const vehicle=await write("/v1/delivery/vehicles",{...s,code:"T5DVEH",
   name:"Xe kiểm thử",licensePlate:"65A-12345"});
  assert.equal(driver.status,201,JSON.stringify(driver.data));
  assert.equal(vehicle.status,201,JSON.stringify(vehicle.data));
  const trip=await write("/v1/delivery/trips",{...s,plannedDate:"2026-11-28"});
  assert.equal(trip.status,201,JSON.stringify(trip.data));
  const tripId=trip.data.id as string;
  const tp="/v1/delivery/trips/"+tripId;
  assert.equal((await write(tp+"/assign",{...s,orderIds:[orderId]},0)).status,200);
  assert.equal((await write(tp+"/plan",{...s,driverId:driver.data.resource.id,
   vehicleId:vehicle.data.resource.id,plannedDate:"2026-11-28"},1)).status,200);
  assert.equal((await write(tp+"/lock",s,2)).status,200);
  const orderScope={...s,orderId,version:1};
  const hold=await write("/v1/inventory/trip-holds",orderScope,1);
  assert.equal(hold.status,200,JSON.stringify(hold.data));
  const pre=await write("/v1/inventory/trips/prepare",{
   ...orderScope,lines:[{lineNo:1,pickedBase:"4",packedBase:"4"}]},2);
  assert.equal(pre.status,201,JSON.stringify(pre.data));
  const parts=pre.data.lines[0].preparations as Record<string,any>[];
  assert.ok(parts.length>0);
  const issued=await write("/v1/inventory/trips/dispatch",{
   ...orderScope,lines:parts.map(p=>({preparationId:p.preparationId,
    sourceLine:p.sourceLine,quantityBase:p.readyBase}))},3);
  assert.equal(issued.status,201,JSON.stringify(issued.data));
  const dispatchId=issued.data.id as string;
  const exec="/v1/delivery/execution/";
  const body={...s,tripId};
  const qs="?"+new URLSearchParams(body);
  assert.equal((await call(exec+"read"+qs)).status,401);
  const before=await call(exec+"read"+qs,"GET",undefined,token);
  assert.equal(before.status,200,JSON.stringify(before.data));
  assert.equal(before.data.execution.status,"LOCKED");
  const noDispatch=await write(exec+"attempt",{
   ...body,orderId,result:"DELIVERED_FULL"},issued.data.revision);
  assert.equal(noDispatch.status,409,"start required before attempt");
  assert.equal((await write(exec+"start",body,3)).data.error.code,"TRIP_ACCEPTANCE_REQUIRED");
  // An authenticated driver with the SAME warehouse grant must not see or mutate another driver's trip.
  const other=randomUUID(),driverRole=randomUUID();
  await db.query(`INSERT INTO app_user(installation_id,id,login_name,password_hash)
   SELECT installation_id,$2,'other-driver',password_hash FROM app_user
   WHERE installation_id=$1 AND id=$3`,[t,other,owner]);
  await db.query(`INSERT INTO app_role(installation_id,id,code) VALUES($1,$2,'T5D_DRIVER')`,[t,driverRole]);
  for(const code of ['delivery.execute','inventory.read'])await db.query(
   `INSERT INTO role_permission VALUES($1,$2,$3)`,[t,driverRole,code]);
  await db.query(`INSERT INTO user_role VALUES($1,$2,$3,$4)`,[t,other,driverRole,b]);
  await db.query(`INSERT INTO user_role_warehouse(installation_id,user_id,role_id,branch_id,warehouse_id)
   VALUES($1,$2,$3,$4,$5)`,[t,other,driverRole,b,w]);
  const otherLogin=await call('/v1/auth/login','POST',{loginName:'other-driver',password});
  assert.equal(otherLogin.status,200,JSON.stringify(otherLogin.data));
  const otherToken=otherLogin.data.token;
  assert.deepEqual((await call(exec+'scopes','GET',undefined,otherToken)).data.warehouses,[]);
  assert.deepEqual((await call(exec+'trips?'+new URLSearchParams(s),'GET',undefined,otherToken)).data.items,[]);
  assert.equal((await call(exec+'read'+qs,'GET',undefined,otherToken)).status,403);
  assert.equal((await call(exec+'accept','POST',body,otherToken,
   {'if-match':'3','idempotency-key':'wrong-'+randomUUID()})).status,403);
  // Driver start must not depend on dispatcher's update/orders permissions.
  const oldPermissions=await db.query(`DELETE FROM role_permission WHERE installation_id=$1
   AND permission_code IN ('delivery.update','orders.read') RETURNING *`,[t]);
  const acceptKey='accept-'+randomUUID();
  const accepted=await write(exec+'accept',body,3,acceptKey);
  assert.equal(accepted.status,201,JSON.stringify(accepted.data));
  assert.deepEqual((await write(exec+'accept',body,3,acceptKey)).data,accepted.data);
  assert.equal((await call(exec+'read'+qs,'GET',undefined,token)).data.execution.status,'ACCEPTED');
  const startKey="start-"+randomUUID();
  const start=await write(exec+"start",body,3,startKey);
  assert.equal(start.status,201,JSON.stringify(start.data));
  for(const row of oldPermissions.rows)await db.query(`INSERT INTO role_permission VALUES($1,$2,$3)`,
   [row.installation_id,row.role_id,row.permission_code]);
  assert.deepEqual((await write(exec+"start",body,3,startKey)).data,start.data);
  assert.equal((await write(exec+"start",body,3)).status,409);
  const read=await call(exec+"read"+qs,"GET",undefined,token);
  assert.equal(read.status,200,JSON.stringify(read.data));
  assert.equal(read.data.execution.status,"DEPARTED");
  const stop=read.data.execution.stops[0];
  assert.equal(stop.lines.length,1);
  assert.equal(stop.lines[0].issuedBase,"4.000000");
  const src={dispatchId,sourceLine:1};
  assert.equal(read.data.execution.assignedDriver,true,
   "driver identity is bound to the canonical employee account");
  // Regression for Codex P2: direct SQL can match a forged SALE ledger and
  // quantity yet must still fail COMMIT against the confirmed price snapshot.
  for(const forgedAmount of ["0","9000"]){
   const conn=await db.connect();
   try{
    await conn.query("BEGIN");
    const forgedId=randomUUID(),reqId="forged-"+randomUUID();
    await conn.query(`INSERT INTO delivery_trip_attempt
     (installation_id,branch_id,id,trip_id,order_id,attempt_no,result,
      amount,actor_id,request_id)
     VALUES($1,$2,$3,$4,$5,1,'DELIVERED_PARTIAL',$6::numeric,$7,$8)`,
     [t,b,forgedId,tripId,orderId,forgedAmount,owner,reqId]);
    await conn.query(`INSERT INTO delivery_trip_attempt_line
     (installation_id,branch_id,attempt_id,dispatch_id,source_line,quantity_base)
     VALUES($1,$2,$3,$4,1,1::numeric)`,[t,b,forgedId,dispatchId]);
    if(forgedAmount!=="0"){
     await conn.query(`INSERT INTO customer_receivable_ledger
      (installation_id,branch_id,customer_id,order_id,kind,source_id,
       amount,actor_id,request_id)
      VALUES($1,$2,$3,$4,'SALE',$5,$6::numeric,$7,$8)`,
      [t,b,customer.data.id,orderId,forgedId,forgedAmount,owner,reqId]);
    }
    await assert.rejects(conn.query("COMMIT"),
     /Delivery attempt amount differs from confirmed line prices/);
   }finally{
    await conn.query("ROLLBACK").catch(()=>undefined);
    conn.release();
   }
  }
  const fraud=await db.query<{n:string}>(`
    SELECT count(*)::text AS n FROM delivery_trip_attempt
    WHERE installation_id=$1 AND branch_id=$2 AND trip_id=$3`,[t,b,tripId]);
  assert.equal(fraud.rows[0]!.n,"0","forged attempts fully rollback");
  const attemptBody={...body,orderId,result:"DELIVERED_PARTIAL",
   lines:[{...src,deliveredBase:"2"}]};
  const attemptKey="attempt-"+randomUUID();
  const partial=await write(exec+"attempt",attemptBody,stop.revision,attemptKey);
  assert.equal(partial.status,201,JSON.stringify(partial.data));
  assert.equal(partial.data.due,"2000");
  assert.equal(partial.data.onVehicle,"2.000000");
  assert.deepEqual((await write(exec+"attempt",attemptBody,stop.revision,attemptKey)).data,partial.data);
  const changed=await write(exec+"attempt",{...attemptBody,lines:[{...src,deliveredBase:"1"}]},
   stop.revision,attemptKey);
  assert.equal(changed.status,409);
  const bad=await write(exec+"attempt",{...body,orderId,result:"DELIVERED_FULL"},stop.revision);
  assert.equal(bad.status,409,"stale revision cannot double post");
  const wrong=await write(exec+"attempt",{...body,orderId:randomUUID(),result:"DELIVERED_FULL"},
   partial.data.revision);
  assert.equal(wrong.status,404);
  const retBody={...body,orderId,reason:"Hàng khách chưa nhận",
   lines:[{...src,quantityBase:"0.500000"}]};
  // Direct HTTP path must accept both fractional and six-decimal stock formats.
  const half=await write(exec+"return",{...retBody,
   lines:[{...src,quantityBase:"0.5"}]},partial.data.revision);
  assert.equal(half.status,201,JSON.stringify(half.data));
  assert.equal(half.data.returned,"0.500000");
  assert.equal(half.data.onVehicle,"1.500000");
  const retKey="return-"+randomUUID();
  const returned=await write(exec+"return",retBody,half.data.revision,retKey);
  assert.equal(returned.status,201,JSON.stringify(returned.data));
  assert.deepEqual((await write(exec+"return",retBody,half.data.revision,retKey)).data,returned.data);
  assert.equal(returned.data.returned,"1.000000");
  assert.equal(returned.data.onVehicle,"1.000000");
  assert.equal(returned.data.due,"2000");
  assert.equal((await write(exec+"return",{
   ...retBody,lines:[{...src,quantityBase:"2"}]},returned.data.revision)).status,409,
   "must reject a return larger than actual goods still on the truck");
  // Two devices, two distinct keys, same If-Match revision: at most one
  // terminal attempt may commit. The losing request must reconcile first.
  const raceBody={...body,orderId,result:"FAILED",reasonCode:"CUSTOMER_ABSENT"};
  const [raceA,raceB]=await Promise.all([
   write(exec+"attempt",raceBody,returned.data.revision,"device-a-"+randomUUID()),
   write(exec+"attempt",raceBody,returned.data.revision,"device-b-"+randomUUID())
  ]);
  assert.deepEqual([raceA.status,raceB.status].sort((a,b)=>a-b),[201,409],
   "concurrent devices must not create duplicate attempt facts");
  const failAttempt=raceA.status===201?raceA:raceB;
  assert.equal(failAttempt.data.due,"2000");
  const finish=await write(exec+"attempt",{
   ...body,orderId,result:"DELIVERED_FULL"},failAttempt.data.revision);
  assert.equal(finish.status,201,JSON.stringify(finish.data));
  assert.equal(finish.data.due,"3000");
  assert.equal(finish.data.onVehicle,"0.000000");
  assert.equal(finish.data.deliveryStatus,"PARTIAL");
  const paymentBody={...body,orderId,amount:"1000",method:"CASH"};
  const payKey="cod-"+randomUUID();
  const paid=await write(exec+"collect",paymentBody,finish.data.revision,payKey);
  assert.equal(paid.status,201,JSON.stringify(paid.data));
  assert.equal(paid.data.remaining,"2000");
  assert.ok(paid.data.collectionId);
  assert.deepEqual((await write(exec+"collect",paymentBody,finish.data.revision,payKey)).data,paid.data);
  const zero=await write(exec+"collect",{...paymentBody,amount:"0"},paid.data.revision);
  assert.equal(zero.status,200,JSON.stringify(zero.data));
  assert.equal(zero.data.recorded,false);
  assert.equal((await write(exec+"collect",{...paymentBody,amount:"4000"},paid.data.revision)).status,409);
  const vehiclePath='/v1/delivery/vehicles/'+vehicle.data.resource.id+'/update';
  assert.equal((await write(vehiclePath,{...s,active:false},0)).status,409,
   'vehicle remains active until physical goods and cash are reconciled');
  const unsettled=(await call(exec+'read'+qs,'GET',undefined,token)).data.execution;
  assert.equal(unsettled.reconciliation.stockReconciled,true);
  assert.equal(unsettled.reconciliation.cashReconciled,false);
  assert.equal((await write(exec+'complete',{...body,reconciliationToken:unsettled.reconciliationToken},3)).data.error.code,
   'TRIP_COD_UNSETTLED');
  const partHandover=await write(exec+'handover',{...body,collectionLines:[{
   collectionId:paid.data.collectionId,amount:'400'}]},3);
  assert.equal(partHandover.status,201,JSON.stringify(partHandover.data));
  const mid=(await call(exec+'read'+qs,'GET',undefined,token)).data.execution;
  assert.equal(mid.reconciliation.cashOnHand,'600');
  assert.equal(mid.reconciliation.canComplete,false);
  const handBody={...body,collectionLines:[{
   collectionId:paid.data.collectionId,amount:"600"}]};
  const handKey="handover-"+randomUUID();
  const hand=await write(exec+"handover",handBody,3,handKey);
  assert.equal(hand.status,201,JSON.stringify(hand.data));
  assert.deepEqual((await write(exec+"handover",handBody,3,handKey)).data,hand.data);
  assert.equal((await write(exec+"handover",handBody,3)).status,409);
  const onHand=await db.query<{qty:string}>(`SELECT coalesce(sum(delta_base),0)::text AS qty
   FROM inventory_ledger WHERE installation_id=$1 AND branch_id=$2 AND
   warehouse_id=$3 AND product_id=$4`,[t,b,w,product.data.id]);
  assert.equal(onHand.rows[0]!.qty,"7.000000","one real RETURN restores warehouse stock");
  const financial=await db.query<{sales:string;payments:string}>(`SELECT
   coalesce(sum(CASE WHEN kind='SALE' THEN amount ELSE 0 END),0)::text AS sales,
   coalesce(-sum(CASE WHEN kind='PAYMENT' THEN amount ELSE 0 END),0)::text AS payments
   FROM customer_receivable_ledger WHERE installation_id=$1 AND branch_id=$2 AND order_id=$3`,
   [t,b,orderId]);
  assert.deepEqual(financial.rows[0],{sales:"3000",payments:"1000"});
  await assert.rejects(db.query(`UPDATE delivery_trip_attempt SET amount=0
   WHERE installation_id=$1 AND branch_id=$2 AND id=$3`,
   [t,b,partial.data.id]),/immutable/i);
  // A historical header may never receive extra lines, even before trip close.
  await assert.rejects(db.query(`INSERT INTO delivery_trip_return_line
   (installation_id,branch_id,return_id,source_line,dispatch_id,dispatch_source_line,
    product_id,quantity_base) VALUES($1,$2,$3,99,$4,1,$5,0.1)`,
   [t,b,returned.data.id,dispatchId,product.data.id]),/Posted execution document/);
  assert.equal((await write(exec+'complete',{...body,reconciliationToken:unsettled.reconciliationToken},3)).data.error.code,
   'TRIP_RECONCILIATION_STALE');
  const ready=(await call(exec+'read'+qs,'GET',undefined,token)).data.execution;
  assert.equal(ready.reconciliation.canComplete,true);
  assert.equal(ready.reconciliation.outstandingReceivable,'2000','unpaid credit is NOT forgiven at logistics close');
  const closeBody={...body,reconciliationToken:ready.reconciliationToken};
  const closeKeys=['close-a-'+randomUUID(),'close-b-'+randomUUID()];
  const close=await Promise.all(closeKeys.map(key=>write(exec+'complete',closeBody,3,key)));
  assert.deepEqual(close.map(x=>x.status).sort(),[201,409]);
  const winner=close.findIndex(x=>x.status===201);
  assert.deepEqual((await write(exec+'complete',closeBody,3,closeKeys[winner])).data,close[winner]!.data);
  const completed=(await call(exec+'read'+qs,'GET',undefined,token)).data.execution;
  assert.equal(completed.status,'COMPLETED');
  assert.equal(completed.completion.outstandingReceivable,'2000');
  assert.equal((await write(exec+'attempt',raceBody,paid.data.revision)).status,409);
  assert.equal((await write(exec+'return',retBody,paid.data.revision)).status,409);
  assert.equal((await write(exec+'collect',paymentBody,paid.data.revision)).status,409);
  assert.equal((await write(exec+'handover',handBody,3)).status,409);
  await assert.rejects(db.query(`UPDATE delivery_trip_completion SET reconciliation='{}'
   WHERE installation_id=$1 AND branch_id=$2 AND trip_id=$3`,[t,b,tripId]),/immutable/i);
  const laterBody={...body,orderId,amount:'2000',method:'BANK_TRANSFER'};
  assert.equal((await call(exec+'settle','POST',laterBody,otherToken,
   {'if-match':String(paid.data.revision),'idempotency-key':'deny-settle-'+randomUUID()})).status,403);
  // Codex P1: an office accountant has branch finance/read grants only.
  // Do not grant stock visibility merely to allow collection of existing AR.
  const financeUser=randomUUID();
  await db.query(`INSERT INTO app_user(installation_id,id,login_name,password_hash)
   SELECT installation_id,$2,'finance_only',password_hash FROM app_user
   WHERE installation_id=$1 AND id=$3`,[t,financeUser,owner]);
  const financeRole=(await db.query<{id:string}>(`INSERT INTO app_role(installation_id,code)
   VALUES($1,'T5D_FINANCE') RETURNING id`,[t])).rows[0]!.id;
  await db.query(`INSERT INTO role_permission(installation_id,role_id,permission_code)
   VALUES($1,$2,'finance.payments.record'),($1,$2,'orders.read')`,[t,financeRole]);
  await db.query(`INSERT INTO user_role(installation_id,user_id,role_id,branch_id)
   VALUES($1,$2,$3,$4)`,[t,financeUser,financeRole,b]);
  assert.equal((await db.query(`SELECT count(*)::integer AS n FROM user_role_warehouse
   WHERE installation_id=$1 AND user_id=$2`,[t,financeUser])).rows[0].n,0);
  const financeLogin=await call('/v1/auth/login','POST',{loginName:'finance_only',password});
  assert.equal(financeLogin.status,200,JSON.stringify(financeLogin.data));
  const financeToken=financeLogin.data.token as string;
  const financeWrite=(action:string,payload:unknown,revision:number,key='finance-'+randomUUID())=>
   call(exec+action,'POST',payload,financeToken,
    {'if-match':String(revision),'idempotency-key':key});
  const settlementPath=exec+'settlement?'+new URLSearchParams({branchId:b,orderId});
  assert.equal((await call(settlementPath)).status,401);
  assert.equal((await call(settlementPath,'GET',undefined,otherToken)).status,403);
  const settlementContext=await call(settlementPath,'GET',undefined,financeToken);
  assert.equal(settlementContext.status,200,JSON.stringify(settlementContext.data));
  assert.deepEqual(settlementContext.data.context,{...s,tripId});
  assert.equal((await call(exec+'settlement?'+new URLSearchParams({branchId:randomUUID(),orderId}),
   'GET',undefined,financeToken)).status,403);
  const financeRead=await call(exec+'read'+qs,'GET',undefined,financeToken);
  assert.equal(financeRead.status,200,JSON.stringify(financeRead.data));
  assert.equal(financeRead.data.execution.financialOnly,true);
  assert.equal(financeRead.data.execution.reconciliation,undefined);
  assert.equal(financeRead.data.execution.driverUserId,undefined);
  assert.deepEqual(financeRead.data.execution.collections,[]);
  assert.deepEqual(financeRead.data.execution.stops[0].lines,[]);
  assert.equal(financeRead.data.execution.stops[0].remaining,'2000');
  const wrongWarehouse=await financeWrite('settle',{...laterBody,warehouseId:randomUUID()},
   completed.stops[0].revision);
  assert.equal(wrongWarehouse.status,409,'canonical warehouse still validated');
  assert.equal(wrongWarehouse.data.error.code,'WAREHOUSE_INACTIVE_OR_WRONG_BRANCH');
  assert.equal((await financeWrite('settle',{...laterBody,orderId:randomUUID()},
   completed.stops[0].revision)).status,404,'order must belong to the closed trip');
  assert.equal((await financeWrite('collect',laterBody,completed.stops[0].revision)).status,403,
   'finance grant cannot impersonate driver COD');
  assert.equal((await financeWrite('start',body,3)).status,403);
  const laterKey="settle-"+randomUUID();
  const later=await financeWrite('settle',laterBody,completed.stops[0].revision,laterKey);
  assert.equal(later.status,201,JSON.stringify(later.data));
  assert.equal(later.data.remaining,'0');
  assert.equal(later.data.collectionId,null,'office receipt does not reopen driver cash custody');
  assert.deepEqual((await financeWrite("settle",laterBody,completed.stops[0].revision,laterKey)).data,later.data);
  const officeRecovery=await financeWrite('recovery',{action:'settle',body:laterBody},
   completed.stops[0].revision,laterKey);
  assert.equal(officeRecovery.status,200,JSON.stringify(officeRecovery.data));
  assert.deepEqual(officeRecovery.data.receipt,later.data);
  const afterOffice=(await call(exec+'read'+qs,'GET',undefined,token)).data.execution;
  assert.equal(afterOffice.completion.outstandingReceivable,'2000','signed-off snapshot is immutable');
  assert.equal(afterOffice.reconciliation.outstandingReceivable,'0','current AR reflects later canonical payment');
  assert.equal(afterOffice.collections.length,1);
  assert.equal((await write(vehiclePath,{...s,active:false},0)).status,200,
   'closed partial delivery no longer permanently blocks the vehicle');
  // The committed receipt read is authoritative after a lost transport ACK.
  const recovery=await write(exec+"recovery",{action:"attempt",body:attemptBody},
   stop.revision,attemptKey);
  assert.equal(recovery.status,200,JSON.stringify(recovery.data));
  assert.equal(recovery.data.receipt.id,partial.data.id);
  const deactivateEmployee=await write('/v1/delivery/employees/'+staff.data.employee.id+'/update',
   {...s,fullName:'T5-D test driver',active:false},1);
  assert.equal(deactivateEmployee.status,200,JSON.stringify(deactivateEmployee.data));
 }finally{
  if(app)await new Promise<void>(done=>app!.close(()=>done()));
  if(db)await db.end().catch(()=>undefined);
  await admin.query('DROP DATABASE IF EXISTS "'+name+'" WITH (FORCE)').catch(()=>undefined);
  await admin.end();
 }
});
