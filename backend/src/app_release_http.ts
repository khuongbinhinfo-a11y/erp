import type {IncomingMessage,ServerResponse} from "node:http";
import {createHash,createHmac,timingSafeEqual} from "node:crypto";
import {Readable} from "node:stream";
import {pipeline} from "node:stream/promises";
import {resolveSession} from "./auth.ts";
import {userAccess} from "./identity_admin.ts";
import type {IdentityOptions} from "./identity_http.ts";
import {presignReleaseRead,type R2Config} from "./r2_media_signer.ts";

export const ERP_ANDROID_PACKAGE="vn.erpdistribution.erp_distribution";
const HEX=/^[a-f0-9]{64}$/;
const MAX_APK=300*1024*1024;
type Release={
  schema:1;versionCode:number;versionName:string;packageName:string;sha256:string;
  signerSha256:string;size:number;objectKey:string;notes:string;releasedAt:string;sourceSha:string;
};
type Config={r2:R2Config|null;readOrigin:string|null;signer:string;ticketKey:string};
const RELEASE_READ_ORIGIN="https://erp-android-download.gustavjung24.workers.dev";
const PINNED_SIGNER="545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028";
// Exact signed T6-A v13 from run 46450389009; R2 full-byte readback run 46451909752.
// Pre-promotion device UAT uses the existing authenticated PRIMARY_OWNER route.
// At global version >= 13 the same published release is served to every valid user.
const OWNER_UAT_V13:Release={
  schema:1,versionCode:13,versionName:"0.13.0",packageName:ERP_ANDROID_PACKAGE,
  sha256:"0f049d1295d86c95dcd40c496f1b447180e839315e6b4b00044d31449acc4e23",
  signerSha256:PINNED_SIGNER,size:66736822,objectKey:"releases/13/erp-13.apk",
  sourceSha:"58a6ac077cc94c558e03ac6f057748124448445c",
  releasedAt:"2026-11-30T15:34:56.306Z",
  notes:"ERP Android 0.13.0 — POS nhiều giỏ, quét nhanh, giá và tồn trước khi thêm hàng",
};
export function selectOwnerAndroidUatRelease(current:Release|null,isPrimaryOwner:boolean):Release|null{
  if(!isPrimaryOwner||!current||![9,10,11,12].includes(current.versionCode)||
     current.packageName!==ERP_ANDROID_PACKAGE||current.signerSha256!==PINNED_SIGNER)
    return current;
  return OWNER_UAT_V13;
}
function releaseRead(config:Config,method:"GET"|"HEAD",key:string):string{
  // Even the read-only Worker fallback is restricted to immutable release keys.
  if(!/^releases\/(?:latest\.json|[1-9][0-9]*\/erp-[1-9][0-9]*\.apk)$/.test(key))
    throw new Error("Unsafe release key");
  if(config.r2)return presignReleaseRead(config.r2,method,key);
  if(config.readOrigin===RELEASE_READ_ORIGIN)return config.readOrigin+"/"+key;
  throw new Error("Release storage unavailable");
}
function releaseMetadata(response:Response,config:Config,release:Release):boolean{
  const shaHeader=config.r2?"x-amz-meta-sha256":"x-erp-sha256";
  const signerHeader=config.r2?"x-amz-meta-signersha256":"x-erp-signer-sha256";
  return response.headers.get(shaHeader)===release.sha256&&
    response.headers.get(signerHeader)===release.signerSha256;
}

export function releaseConfig(env:Record<string,string|undefined>=process.env):Config|null{
  const accountId=env.ERP_RELEASE_R2_ACCOUNT_ID??"",bucket=env.ERP_RELEASE_R2_BUCKET??"";
  const accessKeyId=env.ERP_RELEASE_R2_ACCESS_KEY_ID??"",secretAccessKey=env.ERP_RELEASE_R2_SECRET_ACCESS_KEY??"";
  const signer=env.ERP_ANDROID_CERT_SHA256??"",ticketKey=env.ERP_RELEASE_TICKET_SECRET??"";
  if(!HEX.test(signer)||ticketKey.length<32)return null;
  if(/^[a-f0-9]{32}$/i.test(accountId)&&/^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$/.test(bucket)&&
    bucket!==env.ERP_R2_BUCKET&&/^[a-f0-9]{32}$/i.test(accessKeyId)&&secretAccessKey.length>=32)
    return {r2:{accountId,bucket,accessKeyId,secretAccessKey},readOrigin:null,signer,ticketKey};
  // Fixed public artifact Worker; authorization and ticket checks stay in backend.
  if(env.ERP_RELEASE_READ_ORIGIN===RELEASE_READ_ORIGIN&&signer===PINNED_SIGNER)
    return {r2:null,readOrigin:RELEASE_READ_ORIGIN,signer,ticketKey};
  return null;
}
export function validateRelease(raw:unknown,signer:string):Release|null{
  if(!raw||typeof raw!=="object"||Array.isArray(raw))return null;
  const d=raw as Record<string,unknown>;
  if(d.schema!==1||typeof d.versionCode!=="number"||!Number.isSafeInteger(d.versionCode)||
    d.versionCode<1||d.versionCode>999999999||d.packageName!==ERP_ANDROID_PACKAGE||
    typeof d.versionName!=="string"||!/^[0-9][0-9A-Za-z.+-]{0,63}$/.test(d.versionName)||
    typeof d.sha256!=="string"||!HEX.test(d.sha256)||!HEX.test(signer)||d.signerSha256!==signer||
    typeof d.size!=="number"||!Number.isSafeInteger(d.size)||d.size<1||d.size>MAX_APK||
    d.objectKey!=="releases/"+d.versionCode+"/erp-"+d.versionCode+".apk"||
    typeof d.notes!=="string"||d.notes.length>4000||typeof d.releasedAt!=="string"||
    !Number.isFinite(Date.parse(d.releasedAt))||typeof d.sourceSha!=="string"||! /^[a-f0-9]{40}$/.test(d.sourceSha))return null;
  return d as Release;
}
export function releaseTicket(secret:string,scope:string,release:Release,expires:number):string{
  return createHmac("sha256",secret).update(JSON.stringify([scope,release.versionCode,
    release.sha256,release.signerSha256,release.size,expires])).digest("hex");
}
export function validTicket(secret:string,scope:string,release:Release,expires:number,ticket:string,now:number):boolean{
  return Number.isSafeInteger(expires)&&expires>now&&expires<=now+300&&HEX.test(ticket)&&
    timingSafeEqual(Buffer.from(ticket,"hex"),Buffer.from(releaseTicket(secret,scope,release,expires),"hex"));
}
class Fault extends Error{readonly status:number;readonly code:string;constructor(status:number,code:string){super(code);this.status=status;this.code=code;}}
async function active(config:Config):Promise<Release|null>{
  const response=await fetch(releaseRead(config,"GET","releases/latest.json"),{
    redirect:"error",signal:AbortSignal.timeout(8000)});
  if(response.status===404){await response.body?.cancel();return null;}
  if(!response.ok||!response.body){await response.body?.cancel();throw new Fault(503,"RELEASE_UNAVAILABLE");}
  const reader=response.body.getReader();let total=0;const chunks:Uint8Array[]=[];
  try{for(;;){const part=await reader.read();if(part.done)break;
    total+=part.value.length;if(total>16384)throw new Fault(503,"RELEASE_INVALID");chunks.push(part.value);}}
  finally{await reader.cancel().catch(()=>undefined);}
  let release:Release|null;
  try{release=validateRelease(JSON.parse(Buffer.concat(chunks).toString("utf8")),config.signer);}
  catch{throw new Fault(503,"RELEASE_INVALID");}
  if(!release)throw new Fault(503,"RELEASE_INVALID");
  await ensureSignedReleaseArtifact(config,release);
  return release;
}
async function ensureSignedReleaseArtifact(config:Config,release:Release):Promise<void>{
  const head=await fetch(releaseRead(config,"HEAD",release.objectKey),{
    method:"HEAD",redirect:"error",signal:AbortSignal.timeout(8000)});
  try{
    if(!head.ok||head.headers.get("content-length")!==String(release.size)||
       !releaseMetadata(head,config,release))throw new Fault(503,"RELEASE_INVALID");
  }finally{await head.body?.cancel();}
}
function json(res:ServerResponse,status:number,data:unknown,id:string){
  res.writeHead(status,{"content-type":"application/json; charset=utf-8","cache-control":"no-store",
    "referrer-policy":"no-referrer","x-content-type-options":"nosniff","x-request-id":id});
  res.end(JSON.stringify(data));
}
async function versionBody(req:IncomingMessage):Promise<number>{
  if(req.headers["content-type"]?.split(";")[0]!=="application/json")throw new Fault(415,"INVALID_BODY");
  let n=0;const chunks:Buffer[]=[];
  for await(const chunk of req){const b=Buffer.from(chunk);n+=b.length;if(n>1024)throw new Fault(413,"INVALID_BODY");chunks.push(b);}
  try{const d=JSON.parse(Buffer.concat(chunks).toString("utf8"));
    if(!d||Object.keys(d).length!==1||!Number.isSafeInteger(d.versionCode))throw new Error();
    return d.versionCode;
  }catch{throw new Fault(400,"INVALID_BODY");}
}
export async function handleAppReleaseHttp(req:IncomingMessage,res:ServerResponse,id:string,url:URL,
  opts:IdentityOptions,ready:()=>Promise<boolean>){
  try{
    // Native Android only; never expose release tickets to browser origins.
    if(req.headers.origin)throw new Fault(403,"ORIGIN_DENIED");
    const token=/^Bearer ([A-Za-z0-9_-]{43})$/.exec(req.headers.authorization??"")?.[1];
    if(!token)throw new Fault(401,"AUTH_DENIED");
    if(!opts.pool||!opts.installationId||!await ready())throw new Fault(503,"RELEASE_UNAVAILABLE");
    const db=await opts.pool.connect();
    let scope:string;
    let isPrimaryOwner=false;
    try{
      const actor=await resolveSession(db,opts.installationId,token);
      if(!actor)throw new Fault(401,"AUTH_DENIED");
      const grants=await userAccess(db,opts.installationId,actor.actorId);
      if(!grants.length)throw new Fault(403,"FORBIDDEN");
      // Only PRIMARY_OWNER can exercise the candidate before release activation.
      // This read-only role check is repeated for latest, ticket and every download range.
      const role=await db.query(
        `SELECT 1 FROM user_role ur JOIN app_role ar
            ON ar.installation_id=ur.installation_id AND ar.id=ur.role_id
          WHERE ur.installation_id=$1 AND ur.user_id=$2
            AND ar.code='PRIMARY_OWNER' LIMIT 1`,
        [opts.installationId,actor.actorId]);
      isPrimaryOwner=(role.rowCount??0)>0;
      // Revalidate all grants and the same live session on every range request.
      const scopeGrants=grants.map(g=>JSON.stringify([g.permission,g.branchId,g.warehouseId])).sort();
      scope=createHash("sha256").update(JSON.stringify([opts.installationId,actor.actorId,token,scopeGrants])).digest("hex");
    }finally{db.release();}
    const config=releaseConfig();if(!config)throw new Fault(503,"RELEASE_UNAVAILABLE");
    const path=url.pathname;
    const latest=path==="/v1/app/releases/latest"&&req.method==="GET";
    const issue=path==="/v1/app/releases/ticket"&&req.method==="POST";
    const download=path==="/v1/app/releases/download"&&req.method==="GET";
    if(!latest&&!issue&&!download)throw new Fault(404,"NOT_FOUND");
    const globallyActive=await active(config);
    const release=selectOwnerAndroidUatRelease(globallyActive,isPrimaryOwner);
    if(release!==globallyActive&&release)await ensureSignedReleaseArtifact(config,release);
    if(latest){
      const publicRelease=release?{versionCode:release.versionCode,versionName:release.versionName,
        packageName:release.packageName,sha256:release.sha256,signerSha256:release.signerSha256,
        size:release.size,notes:release.notes,releasedAt:release.releasedAt}:null;
      json(res,200,{release:publicRelease,requestId:id},id);return;
    }
    if(!release)throw new Fault(404,"RELEASE_NOT_FOUND");
    const now=Math.floor(Date.now()/1000);
    if(issue){
      if(await versionBody(req)!==release.versionCode)throw new Fault(409,"RELEASE_CHANGED");
      const expires=now+300,ticket=releaseTicket(config.ticketKey,scope,release,expires);
      const query=new URLSearchParams({versionCode:String(release.versionCode),expires:String(expires),ticket});
      json(res,200,{path:"/v1/app/releases/download?"+query,expiresAt:new Date(expires*1000).toISOString(),requestId:id},id);return;
    }
    if(url.searchParams.get("versionCode")!==String(release.versionCode)||
      !validTicket(config.ticketKey,scope,release,Number(url.searchParams.get("expires")),
        url.searchParams.get("ticket")??"",now))throw new Fault(403,"TICKET_DENIED");
    const range=req.headers.range;const offset=range===undefined?0:Number(/^bytes=([0-9]+)-$/.exec(range)?.[1]??NaN);
    if(!Number.isSafeInteger(offset)||offset<0||offset>=release.size){
      res.writeHead(416,{"content-range":"bytes */"+release.size,"cache-control":"no-store"});res.end();return;
    }
    const controller=new AbortController();res.once("close",()=>controller.abort());
    const partial=range!==undefined;
    const expectedRange="bytes "+offset+"-"+(release.size-1)+"/"+release.size;
    const upstream=await fetch(releaseRead(config,"GET",release.objectKey),{
      headers:partial?{range:"bytes="+offset+"-"}:{},redirect:"error",
      signal:AbortSignal.any([controller.signal,AbortSignal.timeout(180000)])});
    if(upstream.status!==(partial?206:200)||!upstream.body||
      upstream.headers.get("content-length")!==String(release.size-offset)||
      !releaseMetadata(upstream,config,release)||
      (partial&&upstream.headers.get("content-range")!==expectedRange)){
      await upstream.body?.cancel();throw new Fault(503,"RELEASE_INVALID");
    }
    res.writeHead(partial?206:200,{"content-type":"application/vnd.android.package-archive",
      "content-length":String(release.size-offset),"accept-ranges":"bytes",
      ...(partial?{"content-range":expectedRange}:{}),"cache-control":"no-store",
      "referrer-policy":"no-referrer","x-content-type-options":"nosniff","x-request-id":id});
    await pipeline(Readable.fromWeb(upstream.body as unknown as import("node:stream/web").ReadableStream),res);
  }catch(e){
    if(res.headersSent){res.destroy();return;}
    if(!res.destroyed)json(res,e instanceof Fault?e.status:503,{error:{code:e instanceof Fault?e.code:"RELEASE_UNAVAILABLE",
      message:"Không thể kiểm tra hoặc tải bản cập nhật."},requestId:id},id);
  }
}
