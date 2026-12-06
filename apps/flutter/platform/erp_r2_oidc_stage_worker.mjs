// Immutable staging and separately authorized OTA promotion, code >=11.
const ISSUER="https://token.actions.githubusercontent.com";
const AUD="erp-android-r2-immutable-stage";
const PUBLISH_AUD="erp-android-r2-publish";
const REPO="khuongbinhinfo-a11y/erp";
const REF=REPO+"/.github/workflows/erp-android-immutable-stage.yml@refs/heads/main";
const SUBJECT="repo:khuongbinhinfo-a11y@269412638/erp@1466503632:environment:android-r2-publish";
const SIGNER="545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028";
const SHA40=/^[a-f0-9]{40}$/,HEX=/^[a-f0-9]{64}$/,MAX=300*1024*1024;
function fail(status,reason){return new Response(reason,{status,headers:{
 "cache-control":"no-store","content-type":"text/plain; charset=utf-8","x-content-type-options":"nosniff"
}})}
function decode(s){
 if(!/^[A-Za-z0-9_-]+$/.test(s))throw Error("Invalid token");
 const b=atob(s.replace(/-/g,"+").replace(/_/g,"/")+"=".repeat((4-s.length%4)%4));
 return Uint8Array.from(b,x=>x.charCodeAt(0));
}
async function verifyOidc(jwt,publish=false){
 const expectedRef=publish?REPO+"/.github/workflows/erp-android-publish.yml@refs/heads/main":REF;
 if(typeof jwt!=="string"||jwt.length<100||jwt.length>16000)throw Error("Invalid token length");
 const parts=jwt.split(".");if(parts.length!==3)throw Error("Invalid JWT");
 const h=JSON.parse(new TextDecoder().decode(decode(parts[0])));
 const p=JSON.parse(new TextDecoder().decode(decode(parts[1])));
 const now=Math.floor(Date.now()/1000);
 if(h.alg!=="RS256"||typeof h.kid!=="string"||p.iss!==ISSUER||p.aud!==(publish?PUBLISH_AUD:AUD)||
  !Number.isFinite(p.exp)||p.exp<=now||p.exp>now+600||
  !Number.isFinite(p.iat)||p.iat>now+30||p.iat<now-600||
  (p.nbf!==undefined&&(!Number.isFinite(p.nbf)||p.nbf>now+30))||
  p.repository!==REPO||String(p.repository_id)!=="1466503632"||
  String(p.repository_owner_id)!=="269412638"||p.environment!=="android-r2-publish"||
  p.sub!==SUBJECT||p.workflow_ref!==expectedRef||p.ref!=="refs/heads/main"||
  (publish?(p.event_name!=="issue_comment"||String(p.actor_id)!=="269748777"||p.actor!=="gustavjung24-ops"):
    !["workflow_run","issue_comment"].includes(p.event_name))||!SHA40.test(p.sha))
  throw Error("Unapproved workflow claims");
 const r=await fetch(ISSUER+"/.well-known/jwks",{headers:{accept:"application/json"}});
 if(!r.ok)throw Error("JWKS unavailable");
 const keys=await r.json();
 const jwk=keys.keys?.find(k=>k.kid===h.kid&&k.kty==="RSA"&&k.use==="sig");
 if(!jwk?.n||!jwk?.e)throw Error("Signing key unavailable");
 const key=await crypto.subtle.importKey("jwk",{kty:"RSA",n:jwk.n,e:jwk.e,ext:true},
  {name:"RSASSA-PKCS1-v1_5",hash:"SHA-256"},false,["verify"]);
 if(!await crypto.subtle.verify("RSASSA-PKCS1-v1_5",key,decode(parts[2]),
  new TextEncoder().encode(parts[0]+"."+parts[1])))throw Error("Invalid signature");
 // Workflow context SHA differs from APK source; protected workflow verifies provenance.
}
function same(obj,sha,size,source,code,version){
 return !!obj&&obj.size===size&&obj.customMetadata?.sha256===sha&&
  obj.customMetadata?.signersha256===SIGNER&&obj.customMetadata?.sourcesha===source&&
  obj.customMetadata?.versioncode===code&&obj.customMetadata?.versionname===version;
}

const PACKAGE="vn.erpdistribution.erp_distribution";
const LATEST="releases/latest.json";
const EVIDENCE=/^https:\/\/github\.com\/khuongbinhinfo-a11y\/erp\/issues\/46#issuecomment-[1-9][0-9]*$/;
const KEYS=["schema","versionCode","versionName","packageName","signerSha256","sha256","size","objectKey","sourceSha","notes","releasedAt"];
function exactKeys(o,keys){
 return !!o&&typeof o==="object"&&!Array.isArray(o)&&Object.keys(o).length===keys.length&&keys.every(k=>Object.hasOwn(o,k));
}
function canonical(v){
 if(Array.isArray(v))return v.map(canonical);
 if(v!==null&&typeof v==="object")return Object.fromEntries(Object.keys(v).sort().map(k=>[k,canonical(v[k])]));
 return v;
}
function equal(a,b){return JSON.stringify(canonical(a))===JSON.stringify(canonical(b));}
function validManifest(m){
 return exactKeys(m,KEYS)&&m.schema===1&&Number.isSafeInteger(m.versionCode)&&m.versionCode>=1&&m.versionCode<=999999999&&
 typeof m.versionName==="string"&&m.versionName.length<=32&&/^[0-9]+\.[0-9]+\.[0-9]+$/.test(m.versionName)&&
 m.packageName===PACKAGE&&m.signerSha256===SIGNER&&typeof m.sha256==="string"&&HEX.test(m.sha256)&&
 Number.isSafeInteger(m.size)&&m.size>=1&&m.size<=MAX&&m.objectKey==="releases/"+m.versionCode+"/erp-"+m.versionCode+".apk"&&
 typeof m.sourceSha==="string"&&SHA40.test(m.sourceSha)&&typeof m.notes==="string"&&m.notes.length>0&&m.notes.length<=4000&&
 typeof m.releasedAt==="string"&&Number.isFinite(Date.parse(m.releasedAt));
}
async function readJson(bucket,key,limit){
 const obj=await bucket.get(key);
 if(!obj)return null;
 if(obj.size>limit||!obj.etag)throw Error("Invalid release object");
 return {value:JSON.parse(await obj.text()),etag:obj.etag};
}
async function putJson(bucket,key,value,onlyIf,limit){
 const body=JSON.stringify(value);
 if(new TextEncoder().encode(body).length>limit)throw Error("Release manifest too large");
 // Timeout and CAS conflicts can only succeed by exact authoritative read-back.
 try{await bucket.put(key,body,{onlyIf,httpMetadata:{contentType:"application/json",cacheControl:"no-store"}})}catch{}
 const readback=await readJson(bucket,key,limit);
 if(!readback||!equal(readback.value,value))throw Error("Release CAS/readback conflict");
}
async function promote(request,bucket,code,version){
 if(request.headers.get("content-type")!=="application/json")return fail(400,"JSON required");
 const length=Number(request.headers.get("content-length"));
 if(!Number.isSafeInteger(length)||length<1||length>16384)return fail(400,"Invalid manifest size");
 let p;
 try{
  const raw=await request.text();
  if(new TextEncoder().encode(raw).length!==length)return fail(400,"Invalid manifest length");
  p=JSON.parse(raw);
 }catch{return fail(400,"Invalid JSON")}
 if(!exactKeys(p,["sourceSha","apkSha256","size","approval","signedRunId","backendSha","notes"])||
  typeof p.sourceSha!=="string"||!SHA40.test(p.sourceSha)||typeof p.apkSha256!=="string"||!HEX.test(p.apkSha256)||
  !Number.isSafeInteger(p.size)||p.size<1||p.size>MAX||typeof p.approval!=="string"||
  !EVIDENCE.test(p.approval)||typeof p.signedRunId!=="string"||!(/^[1-9][0-9]{0,19}$/).test(p.signedRunId)||
  typeof p.backendSha!=="string"||!SHA40.test(p.backendSha)||
  typeof p.notes!=="string"||!p.notes.trim()||p.notes.length>4000)return fail(400,"Invalid approved release");
 const key="releases/"+code+"/erp-"+code+".apk", historyKey="releases/"+code+"/manifest.json";
 if(!same(await bucket.head(key),p.apkSha256,p.size,p.sourceSha,code,version))
  return fail(409,"Signed staged APK identity mismatch");
 const old=await readJson(bucket,LATEST,16384);
 if(!old||!validManifest(old.value)||old.value.versionCode>Number(code))return fail(409,"Current release invalid or newer");
 const prior=await readJson(bucket,historyKey,65536);
 const manifest={schema:1,versionCode:Number(code),versionName:version,packageName:PACKAGE,
  signerSha256:SIGNER,sha256:p.apkSha256,size:p.size,objectKey:key,sourceSha:p.sourceSha,notes:p.notes,
  releasedAt:prior?prior.value.releasedAt:new Date().toISOString()};
 if(!validManifest(manifest)||new TextEncoder().encode(JSON.stringify(manifest)).length>16384)
  return fail(409,"Invalid generated manifest");
 const already=equal(old.value,manifest);
 if(old.value.versionCode===Number(code)&&!already)return fail(409,"Different release already active");
 if(already&&!prior)return fail(409,"Active release has no immutable history");
 const previous=already?prior.value.previous:old.value;
 if(!validManifest(previous)||previous.versionCode>=Number(code))return fail(409,"Invalid release history");
 const history={...manifest,approval:p.approval,signedRunId:p.signedRunId,backendSha:p.backendSha,
  deviceUat:"PENDING_POST_RELEASE",previous};
 if(prior&&!equal(prior.value,history))return fail(409,"Immutable version history conflict");
 if(!prior)await putJson(bucket,historyKey,history,{etagDoesNotMatch:"*"},65536);
 if(!already)await putJson(bucket,LATEST,manifest,{etagMatches:old.etag},16384);
 const active=await readJson(bucket,LATEST,16384);
 if(!active||!equal(active.value,manifest))return fail(409,"Latest readback conflict");
 return new Response(JSON.stringify(manifest),{status:200,headers:{"content-type":"application/json","cache-control":"no-store"}});
}

export default {async fetch(request,env){
 const u=new URL(request.url);
 const pub=/^\/publish\/([1-9][0-9]{0,8})\/([0-9]+\.[0-9]+\.[0-9]+)\/promote$/.exec(u.pathname);
 if(pub){
  if(u.search||request.method!=="POST"||Number(pub[1])<11||pub[2].length>32)return fail(404,"Not found");
  if(!env.ERP_ANDROID_RELEASES)return fail(503,"R2 unavailable");
  const token=/^Bearer ([A-Za-z0-9._-]+)$/.exec(request.headers.get("authorization")||"")?.[1];
  if(!token)return fail(401,"OIDC required");
  try{await verifyOidc(token,true)}catch{return fail(403,"GitHub publish OIDC denied")}
  try{return await promote(request,env.ERP_ANDROID_RELEASES,pub[1],pub[2])}catch{return fail(409,"Release promotion/readback refused")}
 }
 const m=/^\/stage\/([1-9][0-9]{0,8})\/([0-9]+\.[0-9]+\.[0-9]+)\/(upload|readback)$/.exec(u.pathname);
 if(u.search||!m||Number(m[1])<11||m[2].length>32)return fail(404,"Not found");
 const [,code,version,action]=m;
 if((action==="upload"&&request.method!=="PUT")||(action==="readback"&&request.method!=="GET"))return fail(404,"Not found");
 if(!env.ERP_ANDROID_RELEASES)return fail(503,"R2 unavailable");
 const token=/^Bearer ([A-Za-z0-9._-]+)$/.exec(request.headers.get("authorization")||"")?.[1];
 if(!token)return fail(401,"OIDC required");
 // The owner-approved publisher can also stage the exact signed artifact in
 // the same job. Staging credentials still cannot authorize promotion.
 try{await verifyOidc(token)}catch{
  try{await verifyOidc(token,true)}catch{return fail(403,"GitHub OIDC denied")}
 }
 const source=request.headers.get("x-erp-source-sha")||"";
 if(!SHA40.test(source))return fail(400,"Invalid APK source SHA");
 const key=`releases/${code}/erp-${code}.apk`,bucket=env.ERP_ANDROID_RELEASES;
 if(action==="readback"){
  const obj=await bucket.get(key);
  if(!obj)return fail(404,"Signed APK not staged");
  const sha=obj.customMetadata?.sha256;
  if(!HEX.test(sha||"")||!same(obj,sha,obj.size,source,code,version))return fail(409,"Release identity mismatch");
  return new Response(obj.body,{status:200,headers:{"content-type":"application/vnd.android.package-archive",
   "content-length":String(obj.size),"cache-control":"no-store","x-content-type-options":"nosniff","x-erp-sha256":sha}});
 }
 const sha=request.headers.get("x-erp-sha256")||"",size=Number(request.headers.get("content-length"));
 if(!HEX.test(sha)||!Number.isSafeInteger(size)||size<1||size>MAX||
  request.headers.get("x-erp-signer-sha256")!==SIGNER||
  request.headers.get("x-erp-version-code")!==code||request.headers.get("x-erp-version-name")!==version||
  request.headers.get("content-type")!=="application/vnd.android.package-archive"||!request.body)
  return fail(400,"APK identity declaration mismatch");
 const old=await bucket.head(key);
 if(old)return same(old,sha,size,source,code,version)?fail(200,"Already staged; verify GET bytes"):fail(409,"Immutable release conflict");
 // R2 validates stream hash before committing; CAS never overwrites an existing APK.
 const put=await bucket.put(key,request.body,{onlyIf:{etagDoesNotMatch:"*"},sha256:sha,
  httpMetadata:{contentType:"application/vnd.android.package-archive"},
  customMetadata:{sha256:sha,signersha256:SIGNER,sourcesha:source,versioncode:code,versionname:version}});
 const remote=put||await bucket.head(key);
 if(!same(remote,sha,size,source,code,version))return fail(409,"Immutable R2 readback mismatch");
 return fail(201,"ERP_ANDROID_IMMUTABLE_STAGED");
}};
