import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import worker from './erp_r2_download_worker.mjs';
const origin='https://erp-android-download.gustavjung24.workers.dev';
const artifact=JSON.parse(readFileSync(new URL('../../../docs/ANDROID_V13_ARTIFACT.json',import.meta.url),'utf8'));
const {signedRun,stageRun,evidence,publicationStatus,deviceUat,...v13}=artifact;
assert.equal(signedRun,46450389009);assert.equal(stageRun,46451909752);
assert.equal(publicationStatus,'IMMUTABLE_STAGED_NOT_GLOBAL_OTA');
assert.equal(deviceUat,'NOT_YET_VERIFIED');assert.ok(evidence.endsWith('7283232373'));
const v9={...v13,versionCode:9,versionName:'0.9.0',size:66343582,objectKey:'releases/9/erp-9.apk',
 sha256:'282af6cd980ee185fe58b291e431559e3ab7ca13e1e6fd215560138a71d9a317',
 sourceSha:'ac65f22832d72579bdbe95c851091264c8cc2af2'};
const metadata=r=>({size:r.size,customMetadata:{sha256:r.sha256,signersha256:r.signerSha256,sourcesha:r.sourceSha}});
function storage(active=v9,patch={}){
 const records={[v9.objectKey]:metadata(v9),[v13.objectKey]:{...metadata(v13),...patch}};
 const reads=[];
 return {reads,ERP_ANDROID_RELEASES:{
  head:async key=>key==='releases/latest.json'?{size:new TextEncoder().encode(JSON.stringify(active)).length}:records[key]??null,
  get:async(key,options)=>{
   reads.push({key,options});
   return key==='releases/latest.json'?{text:async()=>JSON.stringify(active)}:
    records[key]?{...records[key],body:new Response('synthetic-test-stream').body}:null;
  },
 }};
}
const call=(path,env,init)=>worker.fetch(new Request(origin+path,init),env);
test('v13 signed immutable and friendly paths validate HEAD and exact resume without promotion',async()=>{
 const env=storage();
 assert.equal(v13.versionCode,13);assert.equal(v13.size,66736822);
 assert.equal(v13.sourceSha,'58a6ac077cc94c558e03ac6f057748124448445c');
 assert.equal(v13.sha256,'0f049d1295d86c95dcd40c496f1b447180e839315e6b4b00044d31449acc4e23');
 for(const path of ['/releases/13/erp-13.apk','/ERP-Android-0.13.0.apk']){
  const full=await call(path,env);assert.equal(full.status,200);
  assert.equal(full.headers.get('content-length'),String(v13.size));
  assert.equal(full.headers.get('x-erp-sha256'),v13.sha256);
  assert.equal(full.headers.get('x-erp-signer-sha256'),v13.signerSha256);
  await full.body.cancel();
  const head=await call(path,env,{method:'HEAD'});assert.equal(head.status,200);assert.equal(head.body,null);
  const offset=v13.size-16;
  const partial=await call(path,env,{headers:{range:`bytes=${offset}-`}});
  assert.equal(partial.status,206);
  assert.equal(partial.headers.get('content-length'),'16');
  assert.equal(partial.headers.get('content-range'),`bytes ${offset}-${v13.size-1}/${v13.size}`);
  assert.deepEqual(env.reads.at(-1),{key:v13.objectKey,options:{range:{offset}}});
  await partial.body.cancel();
 }
 assert.equal((await (await call('/releases/latest.json',env)).json()).versionCode,9);
 for(const range of [`bytes=${v13.size}-`,'bytes=-16','bytes=0-15'])
  assert.equal((await call('/releases/13/erp-13.apk',env,{headers:{range}})).status,416);
});
test('v13 manifest accepted only after exact signed bytes; reject tampered identity',async()=>{
 assert.deepEqual(await (await call('/releases/latest.json',storage(v13))).json(),v13);
 for(const patch of [{sha256:'f'.repeat(64)},{sourceSha:'f'.repeat(40)},{size:1},
  {versionName:'0.14.0'},{objectKey:v9.objectKey},{signerSha256:'f'.repeat(64)}])
  assert.equal((await call('/releases/latest.json',storage({...v13,...patch}))).status,409);
 for(const patch of [{size:1},...['sha256','signersha256','sourcesha'].map(field=>({
  customMetadata:{...metadata(v13).customMetadata,[field]:'f'.repeat(field==='sourcesha'?40:64)},
 }))]){
  assert.equal((await call('/releases/13/erp-13.apk',storage(v9,patch))).status,409);
  assert.equal((await call('/releases/latest.json',storage(v13,patch))).status,409);
 }
});
test('v13 allowlist grants no write capability, arbitrary next version or query paths',async()=>{
 const env=storage();
 for(const path of ['/releases/14/erp-14.apk','/releases/13/erp-13.apk?x=1','/private'])
  assert.equal((await call(path,env)).status,404);
 for(const method of ['PUT','POST','DELETE'])
  assert.equal((await call('/releases/latest.json',env,{method})).status,404);
 const old=await call('/releases/9/erp-9.apk',env);
 assert.equal(old.status,200);assert.equal(old.headers.get('x-erp-sha256'),v9.sha256);await old.body.cancel();
});
