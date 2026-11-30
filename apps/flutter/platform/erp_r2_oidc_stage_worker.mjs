// Protected immutable APK staging for code >= 11. Never writes latest.json.
const ISSUER="https://token.actions.githubusercontent.com";
const AUD="erp-android-r2-immutable-stage";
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
async function verifyOidc(jwt){
 if(typeof jwt!=="string"||jwt.length<100||jwt.length>16000)throw Error("Invalid token length");
 const parts=jwt.split(".");if(parts.length!==3)throw Error("Invalid JWT");
 const h=JSON.parse(new TextDecoder().decode(decode(parts[0])));
 const p=JSON.parse(new TextDecoder().decode(decode(parts[1])));
 const now=Math.floor(Date.now()/1000);
 if(h.alg!=="RS256"||typeof h.kid!=="string"||p.iss!==ISSUER||p.aud!==AUD||
  !Number.isFinite(p.exp)||p.exp<=now||p.exp>now+600||
  !Number.isFinite(p.iat)||p.iat>now+30||p.iat<now-600||
  (p.nbf!==undefined&&(!Number.isFinite(p.nbf)||p.nbf>now+30))||
  p.repository!==REPO||String(p.repository_id)!=="1466503632"||
  String(p.repository_owner_id)!=="269412638"||p.environment!=="android-r2-publish"||
  p.sub!==SUBJECT||p.workflow_ref!==REF||p.ref!=="refs/heads/main"||
  !["workflow_run","issue_comment"].includes(p.event_name)||!SHA40.test(p.sha))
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
export default {async fetch(request,env){
 const u=new URL(request.url);
 const m=/^\/stage\/([1-9][0-9]{0,8})\/([0-9]+\.[0-9]+\.[0-9]+)\/(upload|readback)$/.exec(u.pathname);
 if(u.search||!m||Number(m[1])<11||m[2].length>32)return fail(404,"Not found");
 const [,code,version,action]=m;
 if((action==="upload"&&request.method!=="PUT")||(action==="readback"&&request.method!=="GET"))return fail(404,"Not found");
 if(!env.ERP_ANDROID_RELEASES)return fail(503,"R2 unavailable");
 const token=/^Bearer ([A-Za-z0-9._-]+)$/.exec(request.headers.get("authorization")||"")?.[1];
 if(!token)return fail(401,"OIDC required");
 try{await verifyOidc(token)}catch{return fail(403,"GitHub OIDC denied")}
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
