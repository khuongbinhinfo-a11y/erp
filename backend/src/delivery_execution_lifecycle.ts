import {createHash} from "node:crypto";
import type {PoolClient} from "pg";
import {DeliveryTripFault} from "./delivery_trip.ts";
import {canonicalPayload,requireRevision,type MutationContext} from "./mutation.ts";

type Scope={branchId:string;warehouseId:string;tripId:string};
type Snapshot=Record<string,unknown>&{canComplete:boolean;departed:boolean;
 stockReconciled:boolean;receivablesReconciled:boolean;cashReconciled:boolean};
const fail=(code:string,status=409):never=>{throw new DeliveryTripFault(status,code);};
const args=(c:MutationContext,s:Scope)=>[c.installationId,s.branchId,s.tripId];
export const reconciliationToken=(snapshot:unknown)=>
 createHash("sha256").update(canonicalPayload(snapshot)).digest("hex");

/** Shared lock ordering: trip, then sorted canonical orders, then receipts. */
export async function lockActiveExecution(db:PoolClient,c:MutationContext,s:Scope,allowCompleted=false){
 const tr=await db.query<{revision:number;driverId:string;actorId:string|null;active:boolean}>(`
 SELECT t.revision::integer,t.driver_id AS "driverId",e.account_user_id AS "actorId",
  (t.status='LOCKED' AND coalesce(d.active,false) AND coalesce(e.active,false)) AS active
 FROM delivery_trip t LEFT JOIN delivery_driver d ON d.installation_id=t.installation_id
  AND d.branch_id=t.branch_id AND d.id=t.driver_id
 LEFT JOIN org_employee e ON e.installation_id=d.installation_id
  AND e.branch_id=d.branch_id AND e.id=d.employee_id
 WHERE t.installation_id=$1 AND t.branch_id=$2 AND t.id=$3 AND t.warehouse_id=$4
 FOR UPDATE OF t`,[...args(c,s),s.warehouseId]);
 if(!tr.rows[0])fail("TRIP_NOT_FOUND",404);
 const completed=await db.query(`SELECT 1 FROM delivery_trip_completion
  WHERE installation_id=$1 AND branch_id=$2 AND trip_id=$3`,args(c,s));
 if(completed.rowCount&&!allowCompleted)fail("TRIP_ALREADY_COMPLETED");
 const identity=await db.query<{actorId:string;active:boolean}>(`SELECT e.account_user_id AS "actorId",
   (d.active AND e.active AND NOT u.disabled) AS active
  FROM delivery_driver d JOIN org_employee e ON e.installation_id=d.installation_id
   AND e.branch_id=d.branch_id AND e.id=d.employee_id
  JOIN app_user u ON u.installation_id=e.installation_id AND u.id=e.account_user_id
  WHERE d.installation_id=$1 AND d.branch_id=$2 AND d.id=$3 FOR SHARE OF d,e,u`,
  [c.installationId,s.branchId,tr.rows[0]!.driverId]);
 return {...tr.rows[0]!,actorId:identity.rows[0]?.actorId??null,
  active:tr.rows[0]!.active&&identity.rows[0]?.active===true};
}
export async function executionLifecycleRead(db:PoolClient,c:MutationContext,s:Scope){
 const states=await db.query<{acceptedAt:string|null;completedAt:string|null;completion:unknown}>(`
 SELECT a.accepted_at::text AS "acceptedAt",f.completed_at::text AS "completedAt",f.reconciliation AS completion
 FROM delivery_trip t LEFT JOIN delivery_trip_acceptance a ON a.installation_id=t.installation_id
  AND a.branch_id=t.branch_id AND a.trip_id=t.id
 LEFT JOIN delivery_trip_completion f ON f.installation_id=t.installation_id
  AND f.branch_id=t.branch_id AND f.trip_id=t.id
 WHERE t.installation_id=$1 AND t.branch_id=$2 AND t.id=$3 AND t.warehouse_id=$4`,
 [...args(c,s),s.warehouseId]);
 const result=await db.query<{snapshot:Snapshot}>(
  "SELECT erp_t5d_trip_reconciliation($1,$2,$3) AS snapshot",args(c,s));
 const snapshot=result.rows[0]!.snapshot;
 return {...states.rows[0],reconciliation:snapshot,reconciliationToken:reconciliationToken(snapshot)};
}
export async function executeAccept(db:PoolClient,c:MutationContext,s:Scope){
 const tr=await lockActiveExecution(db,c,s);
 requireRevision(c.expectedRevision,tr.revision);
 if(!tr.active||tr.actorId!==c.actorId)fail("ASSIGNED_DRIVER_REQUIRED",403);
 const accepted=await db.query(`INSERT INTO delivery_trip_acceptance
  (installation_id,branch_id,trip_id,driver_id,actor_id,request_id) VALUES($1,$2,$3,$4,$5,$6)
  RETURNING accepted_at::text AS "acceptedAt"`,[...args(c,s),tr.driverId,c.actorId,c.requestId]);
 return {status:201,body:{tripId:s.tripId,status:"ACCEPTED",acceptedAt:accepted.rows[0]!.acceptedAt}};
}
export async function requireDriverAcceptance(db:PoolClient,c:MutationContext,s:Scope){
 const tr=await lockActiveExecution(db,c,s);
 if(!tr.active||tr.actorId!==c.actorId)fail("ASSIGNED_DRIVER_REQUIRED",403);
 const accepted=await db.query(`SELECT 1 FROM delivery_trip_acceptance
  WHERE installation_id=$1 AND branch_id=$2 AND trip_id=$3 AND actor_id=$4 AND driver_id=$5`,
 [...args(c,s),c.actorId,tr.driverId]);
 if(!accepted.rowCount)fail("TRIP_ACCEPTANCE_REQUIRED");
}
export async function executeComplete(db:PoolClient,c:MutationContext,s:Scope,token:string){
 const tr=await lockActiveExecution(db,c,s);
 requireRevision(c.expectedRevision,tr.revision);
 await db.query(`SELECT o.id FROM sales_order o JOIN delivery_trip_stop st
  ON st.installation_id=o.installation_id AND st.branch_id=o.branch_id AND st.order_id=o.id
  WHERE st.installation_id=$1 AND st.branch_id=$2 AND st.trip_id=$3
  ORDER BY o.id FOR UPDATE OF o`,args(c,s));
 const {reconciliation:snapshot,reconciliationToken:current}=await executionLifecycleRead(db,c,s);
 if(current!==token)fail("TRIP_RECONCILIATION_STALE");
 if(!snapshot.departed)fail("TRIP_NOT_DEPARTED");
 if(!snapshot.stockReconciled)fail("TRIP_GOODS_UNSETTLED");
 if(!snapshot.cashReconciled)fail("TRIP_COD_UNSETTLED");
 if(!snapshot.receivablesReconciled||!snapshot.canComplete)fail("RECEIVABLE_RECONCILIATION_REQUIRED");
 const posted=await db.query(`INSERT INTO delivery_trip_completion
  (installation_id,branch_id,trip_id,actor_id,request_id,reconciliation)
  VALUES($1,$2,$3,$4,$5,$6::jsonb) RETURNING completed_at::text AS "completedAt"`,
 [...args(c,s),c.actorId,c.requestId,JSON.stringify(snapshot)]);
 // Closing logistics NEVER creates a payment, writes off AR or invents a return.
 return {status:201,body:{tripId:s.tripId,status:"COMPLETED",
  completedAt:posted.rows[0]!.completedAt,reconciliation:snapshot}};
}
