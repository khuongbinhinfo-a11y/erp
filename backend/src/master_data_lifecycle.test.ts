import test from "node:test";
import assert from "node:assert/strict";
import {randomUUID} from "node:crypto";
import type {AddressInfo} from "node:net";
import {resolve} from "node:path";
import {Pool} from "pg";
import {applyMigrations} from "./migrate.ts";
import {bootstrapInstallation} from "./bootstrap.ts";
import {buildApp} from "./server.ts";
import {isDatabaseReady} from "./db.ts";

const source=process.env.DATABASE_URL;
const local=(()=>{
 try{const u=new URL(source??"");return ["localhost","127.0.0.1"].includes(u.hostname)
  &&u.pathname==="/erp_ci";}catch{return false;}
})();

test("0031 Master Data: unit, vehicle, location and lot corrections preserve immutable business facts",
 {skip:!local},async()=>{
 const admin=new Pool({connectionString:source,max:2});
 const name="erp_ci_master_"+randomUUID().replaceAll("-","").slice(0,12);
 let db:Pool|null=null,app:ReturnType<typeof buildApp>|null=null;
 try{
  await admin.query('CREATE DATABASE "'+name+'"');
  const u=new URL(source!);u.pathname="/"+name;
  db=new Pool({connectionString:u.toString(),max:7,query_timeout:20000});
  db.on("error",()=>{});
  assert.equal((await applyMigrations(db,resolve(process.cwd(),"db/migrations"))).applied.length,31);
  assert.equal((await applyMigrations(db,resolve(process.cwd(),"db/migrations"))).skipped.length,31);
  const pass="Master-test-"+randomUUID();
  const own=await bootstrapInstallation(db,{code:"master-ci",displayName:"Test Master",
   adminLogin:"owner",adminPassword:pass});
  const {installationId:t,branchId:b,warehouseId:w}=own;
  app=buildApp(()=>isDatabaseReady(db!),async()=>true,{
   pool:db,installationId:t,allowedOrigin:"https://erp.example.test",
   throttleSecret:"test-"+randomUUID(),
  });
  await new Promise<void>(ok=>app!.listen(0,"127.0.0.1",ok));
  const host="http://127.0.0.1:"+(app.address() as AddressInfo).port;
  const call=async(path:string,method="GET",body?:unknown,token?:string,
    extra:Record<string,string>={})=>{
   const res=await fetch(host+path,{method,headers:{
    origin:"https://erp.example.test",
    ...(body===undefined?{}:{"content-type":"application/json"}),
    ...(token?{authorization:"Bearer "+token}:{}),...extra,
   },body:body===undefined?undefined:JSON.stringify(body)});
   return {status:res.status,data:await res.json() as Record<string,any>};
  };
  const auth=await call("/v1/auth/login","POST",{loginName:"owner",password:pass});
  assert.equal(auth.status,200,JSON.stringify(auth.data));
  const token=auth.data.token as string;
  const mutate=(path:string,payload:unknown,revision=0,key="master-"+randomUUID(),method="POST")=>
   call(path,method,payload,token,{"if-match":String(revision),"idempotency-key":key});
  const product=await mutate("/v1/catalog/products",
   {branchId:b,code:"MST01",name:"Hàng kiểm tra",baseUnit:"cai"});
  assert.equal(product.status,201,JSON.stringify(product.data));
  const p=product.data.id as string;
  // Unit conversion identity/factor stay stable across lifecycle changes.
  const unit=await mutate("/v1/catalog/r1/units",
   {branchId:b,productId:p,unitCode:"thung",toBase:"24"});
  assert.equal(unit.status,201,JSON.stringify(unit.data));
  const units=await call("/v1/catalog/r1/units?branchId="+b,"GET",undefined,token);
  const row=(units.data.items as any[]).find(x=>x.productId===p&&x.unitCode==="thung");
  assert.ok(row?.id);
  const retired=await mutate("/v1/catalog/r1/units/"+row.id,
   {branchId:b,active:false,reason:"Quy đổi ngừng sử dụng"},0,undefined,"PATCH");
  assert.equal(retired.status,200,JSON.stringify(retired.data));
  assert.equal(retired.data.resource.active,false);
  assert.equal(retired.data.resource.toBase,"24.000000");
  const rawSku=`INSERT INTO catalog_sell_sku
    (installation_id,branch_id,product_id,sku,unit_code,conversion_to_base)
    VALUES($1,$2,$3,'MST01-BOX','thung',24)`;
  await assert.rejects(db.query(rawSku,[t,b,p]),
    /ACTIVE_SKU_REQUIRES_ACTIVE_UNIT/);

  assert.equal((await mutate("/v1/catalog/r1/units/"+row.id,
   {branchId:b,active:true},0,undefined,"PATCH")).status,409);
  assert.equal((await mutate("/v1/catalog/r1/units/"+row.id,
   {branchId:b,active:true},1,undefined,"PATCH")).status,200);
  await db.query(rawSku,[t,b,p]);
  assert.equal((await mutate("/v1/catalog/r1/units/"+row.id,
   {branchId:b,active:false,reason:"Thử ngừng khi SKU còn dùng"},2,undefined,"PATCH")).status,409);
  await db.query(`UPDATE catalog_sell_sku SET active=false,revision=revision+1
   WHERE installation_id=$1 AND branch_id=$2 AND product_id=$3
    AND sku='MST01-BOX'`,[t,b,p]);
  const unitRetiredAfterSku=await mutate("/v1/catalog/r1/units/"+row.id,
   {branchId:b,active:false,reason:"SKU cũ đã ngừng bán"},2,undefined,"PATCH");
  assert.equal(unitRetiredAfterSku.status,200,JSON.stringify(unitRetiredAfterSku.data));
  await assert.rejects(db.query(`UPDATE catalog_unit SET to_base=25,revision=revision+1
   WHERE installation_id=$1 AND branch_id=$2 AND product_id=$3 AND unit_code='thung'`,
   [t,b,p]),/Canonical unit identity\/factor immutable/);

  // Race regression: concurrent SQL SKU creation and API unit retirement
  // must serialize on the same unit row. Both may not commit incompatible facts.
  assert.equal((await mutate("/v1/catalog/r1/units",{
   branchId:b,productId:p,unitCode:"hop",toBase:"6"})).status,201);
  const unitPage=await call("/v1/catalog/r1/units?branchId="+b,"GET",undefined,token);
  const raceUnit=(unitPage.data.items as any[]).find(
    x=>x.productId===p&&x.unitCode==="hop");
  assert.ok(raceUnit?.id);
  const raceResult=await Promise.allSettled([
   db.query(`INSERT INTO catalog_sell_sku
    (installation_id,branch_id,product_id,sku,unit_code,conversion_to_base)
    VALUES($1,$2,$3,'MST01-HOP','hop',6)`,[t,b,p]),
   mutate("/v1/catalog/r1/units/"+raceUnit.id,{
    branchId:b,active:false,reason:"Ngừng quy đổi trong khi nhập SKU"},0,
    undefined,"PATCH"),
  ]);
  const skuResult=await db.query<{active:boolean;unitActive:boolean}>(`
   SELECT s.active,u.active AS "unitActive" FROM catalog_sell_sku s
   JOIN catalog_unit u ON u.installation_id=s.installation_id
    AND u.branch_id=s.branch_id AND u.product_id=s.product_id
    AND u.unit_code=s.unit_code
   WHERE s.installation_id=$1 AND s.branch_id=$2 AND s.product_id=$3
    AND s.sku='MST01-HOP'`,[t,b,p]);
  assert.ok(!skuResult.rows.some(x=>x.active&&!x.unitActive),
   "race cannot leave an active SKU referencing a retired conversion");
  assert.ok(raceResult[0].status==="rejected"||
    raceResult[1].status==="fulfilled"&&raceResult[1].value.status===409,
    "one competing mutation must reject");
  // Vehicle can be renamed/disabled without rewriting trip facts.
  const vehicle=await mutate("/v1/delivery/vehicles",
   {branchId:b,warehouseId:w,code:"XE99",name:"Xe số một",licensePlate:"59A-12345"});
  assert.equal(vehicle.status,201,JSON.stringify(vehicle.data));
  const vehicleId=vehicle.data.resource.id as string;
  const vehicleChange=await mutate("/v1/delivery/vehicles/"+vehicleId+"/update",
   {branchId:b,warehouseId:w,name:"Xe số hai",licensePlate:"59A-12346",active:false});
  assert.equal(vehicleChange.status,200,JSON.stringify(vehicleChange.data));
  assert.equal(vehicleChange.data.resource.revision,1);
  assert.equal(vehicleChange.data.resource.active,false);
  assert.equal((await mutate("/v1/delivery/vehicles/"+vehicleId+"/update",
    {branchId:b,warehouseId:w,active:true},0)).status,409);
  // Warehouse storage location is a reusable directory, not a stock movement.
  const location=await mutate("/v1/inventory/locations",
   {branchId:b,warehouseId:w,code:"A-01",name:"Tầng một"});
  assert.equal(location.status,201,JSON.stringify(location.data));
  const locationId=location.data.id as string;
  const locChanged=await mutate("/v1/inventory/locations/"+locationId+"/update",
   {branchId:b,warehouseId:w,name:"Tầng hai",active:false});
  assert.equal(locChanged.status,200,JSON.stringify(locChanged.data));
  assert.equal(locChanged.data.resource.revision,1);
  const scopes=await call("/v1/inventory/stock-scopes?branchId="+b+
   "&warehouseId="+w+"&productId="+p+"&manage=true","GET",undefined,token);
  assert.equal(scopes.status,200,JSON.stringify(scopes.data));
  assert.equal((scopes.data.locations as any[]).find(x=>x.id===locationId).active,false);
  // Lot HSD correction is an immutable append-only receipt, no inventory post.
  const lot=await mutate("/v1/inventory/lots",
   {branchId:b,warehouseId:w,productId:p,lotCode:"LO2029",expiryDate:"2030-12-31"});
  assert.equal(lot.status,201,JSON.stringify(lot.data));
  const correctionBody={branchId:b,warehouseId:w,productId:p,expiryDate:"2031-01-31",
   reason:"Hạn sử dụng trên phiếu nhập bị sai"};
  const key="lot-correct-"+randomUUID();
  const corrected=await mutate("/v1/inventory/lots/"+lot.data.id+"/correct",correctionBody,0,key);
  assert.equal(corrected.status,200,JSON.stringify(corrected.data));
  const repeated=await mutate("/v1/inventory/lots/"+lot.data.id+"/correct",correctionBody,0,key);
  assert.equal(repeated.status,200);
  assert.equal(repeated.data.correctionId,corrected.data.correctionId);
  assert.equal((await mutate("/v1/inventory/lots/"+lot.data.id+"/correct",
   {...correctionBody,expiryDate:"2031-02-01"},0)).status,409);
  const record=await db.query<{n:number}>(`SELECT count(*)::integer n
   FROM inventory_lot_metadata_correction WHERE installation_id=$1 AND branch_id=$2
   AND lot_id=$3`,[t,b,lot.data.id]);
  assert.equal(record.rows[0]?.n,1);
  // True two-connection regression: a cross-warehouse scope validation must
  // wait for an in-flight lot expiry correction, then re-evaluate the expiry.
  const otherWarehouse=await mutate("/v1/admin/directory/warehouses",
    {branchId:b,code:"OTHER",name:"Kho phụ"});
  assert.equal(otherWarehouse.status,201,JSON.stringify(otherWarehouse.data));
  const w2=otherWarehouse.data.id as string;
  assert.notEqual(w2,w);
  const holder=await db.connect();
  const validator=await db.connect();
  try{
   await holder.query("BEGIN");
   await holder.query(`SELECT 1 FROM inventory_product_lot
    WHERE installation_id=$1 AND branch_id=$2 AND product_id=$3
      AND id=$4 FOR UPDATE`,[t,b,p,lot.data.id]);
   await validator.query("BEGIN");
   await validator.query("SET LOCAL lock_timeout='350ms'");
   await assert.rejects(validator.query(`
    SELECT erp_t3b_validate_scope($1::uuid,$2::uuid,$3::uuid,
      $4::uuid,NULL::uuid,$5::uuid)`,[t,b,w2,p,lot.data.id]),
    /lock timeout/,"cross-warehouse assignment cannot bypass lot correction lock");
   await validator.query("ROLLBACK");
   await holder.query("ROLLBACK");
  }finally{
   await validator.query("ROLLBACK").catch(()=>undefined);
   await holder.query("ROLLBACK").catch(()=>undefined);
   validator.release();holder.release();
  }
  const expired=await mutate("/v1/inventory/lots/"+lot.data.id+"/correct",
    {...correctionBody,expiryDate:"2000-01-01",
     reason:"Đối chiếu lại nhãn hàng đã quá hạn"},1);
  assert.equal(expired.status,200,JSON.stringify(expired.data));
  await assert.rejects(db.query(`
    SELECT erp_t3b_validate_scope($1::uuid,$2::uuid,$3::uuid,
     $4::uuid,NULL::uuid,$5::uuid)`,[t,b,w2,p,lot.data.id]),
    /Stock lot unavailable or expired/,
    "expired lot cannot be newly assigned in any warehouse");
  const noStock=await db.query<{n:number}>(`SELECT count(*)::integer n
   FROM inventory_ledger WHERE installation_id=$1 AND branch_id=$2
   AND warehouse_id=$3`,[t,b,w]);
  assert.equal(noStock.rows[0]?.n,0);
  assert.equal((await db.query<{name:string}>(`SELECT name FROM inventory_storage_location
   WHERE installation_id=$1 AND branch_id=$2 AND warehouse_id=$3 AND id=$4`,
   [t,b,w,locationId])).rows[0]?.name,"Tầng hai");
  assert.ok((await db.query(`SELECT 1 FROM audit_event
   WHERE installation_id=$1 AND action_code='inventory.lot.correct'`,[t])).rowCount);
 }finally{
  if(app)await new Promise<void>(ok=>app!.close(()=>ok()));
  if(db)await db.end();
  await admin.query('DROP DATABASE IF EXISTS "'+name+'" WITH (FORCE)').catch(()=>{});
  await admin.end();
 }
});
