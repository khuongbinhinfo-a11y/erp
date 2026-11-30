import test from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";
import worker from "./erp_r2_oidc_stage_worker.mjs";
if(!globalThis.crypto)globalThis.crypto=crypto.webcrypto;
const BASE="https://erp-android-r2-immutable-stage.gustavjung24.workers.dev";
const SIGNER="545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028";
const SOURCE="a".repeat(40),bytes=Buffer.from("synthetic-apk-not-a-release");
const HASH=crypto.createHash("sha256").update(bytes).digest("hex");
const path=(action,code="11",version="0.11.0")=>BASE+`/stage/${code}/${version}/${action}`;
async function jwtRun(fn,patch={}){
 const pair=await crypto.webcrypto.subtle.generateKey({name:"RSASSA-PKCS1-v1_5",modulusLength:2048,
  publicExponent:new Uint8Array([1,0,1]),hash:"SHA-256"},true,["sign","verify"]);
 const key=await crypto.webcrypto.subtle.exportKey("jwk",pair.publicKey);
 Object.assign(key,{kid:"synthetic",use:"sig"});
 const now=Math.floor(Date.now()/1000);
 const claims={iss:"https://token.actions.githubusercontent.com",aud:"erp-android-r2-immutable-stage",
  exp:now+300,iat:now-1,repository:"khuongbinhinfo-a11y/erp",repository_id:"1466503632",
  repository_owner_id:"269412638",environment:"android-r2-publish",
  sub:"repo:khuongbinhinfo-a11y@269412638/erp@1466503632:environment:android-r2-publish",
  workflow_ref:"khuongbinhinfo-a11y/erp/.github/workflows/erp-android-immutable-stage.yml@refs/heads/main",
  ref:"refs/heads/main",event_name:"workflow_run",sha:"b".repeat(40),...patch};
 const b64=x=>Buffer.from(JSON.stringify(x)).toString("base64url");
 const text=b64({alg:"RS256",kid:"synthetic"})+"."+b64(claims);
 const signature=await crypto.webcrypto.subtle.sign("RSASSA-PKCS1-v1_5",pair.privateKey,Buffer.from(text));
 const token=text+"."+Buffer.from(signature).toString("base64url");
 const original=globalThis.fetch;
 globalThis.fetch=async url=>{
  assert.equal(url,"https://token.actions.githubusercontent.com/.well-known/jwks");
  return new Response(JSON.stringify({keys:[key]}));
 };
 try{await fn(token)}finally{globalThis.fetch=original}
}
function store(race=false){
 const objects=new Map();
 const check=key=>assert.match(key,/^releases\/[1-9][0-9]*\/erp-[1-9][0-9]*\.apk$/);
 const copy=x=>x&&{size:x.bytes.length,customMetadata:x.customMetadata};
 return {objects,ERP_ANDROID_RELEASES:{
  head:async key=>{check(key);return copy(objects.get(key));},
  get:async key=>{check(key);const x=objects.get(key);return x&&{...copy(x),body:new Response(x.bytes).body};},
  put:async(key,body,opts)=>{
   check(key);assert.deepEqual(opts.onlyIf,{etagDoesNotMatch:"*"});
   const input=Buffer.from(await new Response(body).arrayBuffer());
   if(crypto.createHash("sha256").update(input).digest("hex")!==opts.sha256)throw Error("BadDigest");
   if(race){objects.set(key,{bytes:input,customMetadata:{...opts.customMetadata,sha256:"f".repeat(64)}});return null;}
   if(objects.has(key))return null;
   objects.set(key,{bytes:input,customMetadata:opts.customMetadata});
   return copy(objects.get(key));
  }
 }};
}
function upload(token,code="11",version="0.11.0",extra={}){
 return new Request(path("upload",code,version),{method:"PUT",body:bytes,headers:{
  authorization:"Bearer "+token,"content-type":"application/vnd.android.package-archive",
  "content-length":String(bytes.length),"x-erp-sha256":HASH,"x-erp-signer-sha256":SIGNER,
  "x-erp-source-sha":SOURCE,"x-erp-version-code":code,"x-erp-version-name":version,...extra}});
}
function read(token,code="11",version="0.11.0",source=SOURCE){return new Request(path("readback",code,version),{
 headers:{authorization:"Bearer "+token,"x-erp-source-sha":source}})}
test("no public writes, latest promotion, old release overwrite or path injection",async()=>{
 const env=store();
 for(const url of [BASE+"/releases/latest.json",path("upload","10","0.10.0"),
  path("upload","011"),path("upload","11","0.11.0\nBAD=1"),path("upload")+"?key=latest"])
  assert.equal((await worker.fetch(new Request(url,{method:"PUT",body:bytes}),env)).status,404);
 assert.equal((await worker.fetch(new Request(path("readback")),env)).status,401);
 assert.equal(env.objects.size,0);
});
test("generic versions stage immutable exact bytes; identical retry and full readback",async()=>{
 await jwtRun(async token=>{
  const env=store();
  for(const [code,version] of [["11","0.11.0"],["12","1.2.3"]]){
   assert.equal((await worker.fetch(upload(token,code,version),env)).status,201);
   assert.equal((await worker.fetch(upload(token,code,version),env)).status,200);
   const response=await worker.fetch(read(token,code,version),env);
   assert.equal(response.status,200);assert.equal(response.headers.get("x-erp-sha256"),HASH);
   assert.deepEqual(Buffer.from(await response.arrayBuffer()),bytes);
  }
  assert.equal(env.objects.size,2);
  assert.equal((await worker.fetch(read(token,"11","0.11.0","c".repeat(40)),env)).status,409);
  assert.equal((await worker.fetch(upload(token,"11","0.11.0",{"x-erp-sha256":"c".repeat(64)}),env)).status,409);
 });
});
test("approved recovery uses same protected workflow identity",async()=>{
 await jwtRun(async token=>assert.equal((await worker.fetch(upload(token),store())).status,201),{event_name:"issue_comment"});
});
test("foreign scope, token times, signer/workflow provenance and PR contexts denied",async()=>{
 for(const patch of [{aud:"erp-android-r2-stage-v10"},{ref:"refs/heads/agent/test"},{repository_owner_id:"0"},
  {repository_id:"0"},{environment:"other"},{event_name:"pull_request"},{sha:"bad"},{exp:0},{nbf:"bad"},
  {workflow_ref:"khuongbinhinfo-a11y/erp/.github/workflows/ci.yml@refs/heads/main"}])
  await jwtRun(async token=>assert.equal((await worker.fetch(upload(token),store())).status,403),patch);
});
test("metadata, version and stream digest must match before object commits",async()=>{
 await jwtRun(async token=>{
  for(const patch of [{"x-erp-version-code":"12"},{"x-erp-version-name":"0.12.0"},
   {"x-erp-source-sha":"bad"},{"x-erp-signer-sha256":"f".repeat(64)},
   {"content-length":"0"},{"x-erp-sha256":"bad"}])
   assert.equal((await worker.fetch(upload(token,"11","0.11.0",patch),store())).status,400);
  const env=store();
  await assert.rejects(()=>worker.fetch(upload(token,"11","0.11.0",{"x-erp-sha256":"f".repeat(64)}),env),/BadDigest/);
  assert.equal(env.objects.size,0);
 });
});
test("CAS conflict and corrupted remote metadata fail closed",async()=>{
 await jwtRun(async token=>{
  assert.equal((await worker.fetch(upload(token),store(true))).status,409);
  const env=store();await worker.fetch(upload(token),env);
  env.objects.get("releases/11/erp-11.apk").customMetadata.signersha256="corrupt";
  assert.equal((await worker.fetch(read(token),env)).status,409);
 });
});
