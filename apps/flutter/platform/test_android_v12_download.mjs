import test from 'node:test';
import assert from 'node:assert/strict';
import worker from './erp_r2_download_worker.mjs';
const origin='https://erp-android-download.gustavjung24.workers.dev';
const signer='545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028';
const v12={schema:1,versionCode:12,versionName:'0.12.0',packageName:'vn.erpdistribution.erp_distribution',
 sha256:'240fcc5adfe40d4caac50cfeaf1e78b308847785cc10e246d0f73a7c5f7957c7',signerSha256:signer,
 size:66523826,objectKey:'releases/12/erp-12.apk',sourceSha:'c96bf9a24a4ddb381a0a8cfd348f40df0e995f04',
 releasedAt:'2026-11-30T10:16:27Z',notes:'ORDER-UX'};
const v9={...v12,versionCode:9,versionName:'0.9.0',size:66343582,objectKey:'releases/9/erp-9.apk',
 sha256:'282af6cd980ee185fe58b291e431559e3ab7ca13e1e6fd215560138a71d9a317',
 sourceSha:'ac65f22832d72579bdbe95c851091264c8cc2af2'};
const meta=r=>({size:r.size,customMetadata:{sha256:r.sha256,signersha256:r.signerSha256,sourcesha:r.sourceSha}});
function env(active=v9,patch={}){
 const records={[v9.objectKey]:meta(v9),[v12.objectKey]:{...meta(v12),...patch}};
 return {ERP_ANDROID_RELEASES:{
  head:async key=>key==='releases/latest.json'?{size:JSON.stringify(active).length}:records[key]||null,
  get:async key=>key==='releases/latest.json'?{text:async()=>JSON.stringify(active)}:
   records[key]?{...records[key],body:new Response('synthetic-stream').body}:null
 }};
}
const call=(path,environment,options)=>worker.fetch(new Request(origin+path,options),environment);
test('v12 exact immutable/friendly paths, HEAD and resume are available without latest promotion',async()=>{
 const storage=env();
 for(const path of ['/releases/12/erp-12.apk','/ERP-Android-0.12.0.apk']){
  const full=await call(path,storage);assert.equal(full.status,200);
  assert.equal(full.headers.get('x-erp-sha256'),v12.sha256);
  assert.equal(full.headers.get('x-erp-signer-sha256'),signer);
  assert.equal(full.headers.get('content-length'),String(v12.size));
  const head=await call(path,storage,{method:'HEAD'});assert.equal(head.status,200);assert.equal(head.body,null);
  const partial=await call(path,storage,{headers:{range:'bytes=66523816-'}});
  assert.equal(partial.status,206);assert.equal(partial.headers.get('content-length'),'10');
  assert.equal(partial.headers.get('content-range'),'bytes 66523816-66523825/66523826');
 }
 assert.equal((await (await call('/releases/latest.json',storage)).json()).versionCode,9);
 for(const range of ['bytes=66523826-','bytes=-10','bytes=0-9'])
  assert.equal((await call('/releases/12/erp-12.apk',storage,{headers:{range}})).status,416);
});
test('future protected v12 activation is accepted only with exact artifact metadata',async()=>{
 assert.deepEqual(await (await call('/releases/latest.json',env(v12))).json(),v12);
 for(const patch of [{sha256:'f'.repeat(64)},{sourceSha:'f'.repeat(40)},{size:1},
  {objectKey:v9.objectKey},{versionName:'0.13.0'},{signerSha256:'f'.repeat(64)}])
  assert.equal((await call('/releases/latest.json',env({...v12,...patch}))).status,409);
 for(const patch of [{size:1},{customMetadata:{...meta(v12).customMetadata,sha256:'f'.repeat(64)}},
  {customMetadata:{...meta(v12).customMetadata,sourcesha:'f'.repeat(40)}},
  {customMetadata:{...meta(v12).customMetadata,signersha256:'f'.repeat(64)}}]){
  assert.equal((await call('/releases/12/erp-12.apk',env(v9,patch))).status,409);
  assert.equal((await call('/releases/latest.json',env(v12,patch))).status,409);
 }
});
test('v12 change does not allow arbitrary objects, writes, query injection or older-release breakage',async()=>{
 const storage=env();
 for(const path of ['/releases/13/erp-13.apk','/releases/12/erp-12.apk?x=1','/private'])
  assert.equal((await call(path,storage)).status,404);
 for(const method of ['PUT','POST','DELETE'])
  assert.equal((await call('/releases/latest.json',storage,{method})).status,404);
 const old=await call('/releases/9/erp-9.apk',storage);
 assert.equal(old.status,200);assert.equal(old.headers.get('x-erp-sha256'),v9.sha256);
});
