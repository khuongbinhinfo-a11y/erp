import test from 'node:test';
import assert from 'node:assert/strict';
import worker from './erp_r2_download_worker.mjs';
const origin='https://erp-android-download.gustavjung24.workers.dev';
const signer='545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028';
const v11={schema:1,versionCode:11,versionName:'0.11.0',packageName:'vn.erpdistribution.erp_distribution',
 sha256:'6da0163c32a4003fed8628a8747813c952e5b5635d9a6e37d5d65a72caa8e4f4',signerSha256:signer,
 size:66523826,objectKey:'releases/11/erp-11.apk',sourceSha:'5ea80f482613c9a1030a4e5da576e83844826c20',
 releasedAt:'2026-11-30T07:58:11Z',notes:'T5-D'};
const v9={...v11,versionCode:9,versionName:'0.9.0',size:66343582,objectKey:'releases/9/erp-9.apk',
 sha256:'282af6cd980ee185fe58b291e431559e3ab7ca13e1e6fd215560138a71d9a317',
 sourceSha:'ac65f22832d72579bdbe95c851091264c8cc2af2'};
const meta=r=>({size:r.size,customMetadata:{sha256:r.sha256,signersha256:r.signerSha256,sourcesha:r.sourceSha}});
function env(active=v9,patch={}){
 const records={[v9.objectKey]:meta(v9),[v11.objectKey]:{...meta(v11),...patch}};
 return {ERP_ANDROID_RELEASES:{
  head:async key=>key==='releases/latest.json'?{size:JSON.stringify(active).length}:records[key]||null,
  get:async key=>key==='releases/latest.json'?{text:async()=>JSON.stringify(active)}:
   records[key]?{...records[key],body:new Response('synthetic-stream').body}:null
 }};
}
const call=(path,environment,options)=>worker.fetch(new Request(origin+path,options),environment);
test('v11 exact immutable/friendly paths, HEAD and resume are available without latest promotion',async()=>{
 const storage=env();
 for(const path of ['/releases/11/erp-11.apk','/ERP-Android-0.11.0.apk']){
  const full=await call(path,storage);assert.equal(full.status,200);
  assert.equal(full.headers.get('x-erp-sha256'),v11.sha256);
  assert.equal(full.headers.get('x-erp-signer-sha256'),signer);
  assert.equal(full.headers.get('content-length'),String(v11.size));
  const head=await call(path,storage,{method:'HEAD'});assert.equal(head.status,200);assert.equal(head.body,null);
  const partial=await call(path,storage,{headers:{range:'bytes=66523816-'}});
  assert.equal(partial.status,206);assert.equal(partial.headers.get('content-length'),'10');
  assert.equal(partial.headers.get('content-range'),'bytes 66523816-66523825/66523826');
 }
 assert.equal((await (await call('/releases/latest.json',storage)).json()).versionCode,9);
 for(const range of ['bytes=66523826-','bytes=-10','bytes=0-9'])
  assert.equal((await call('/releases/11/erp-11.apk',storage,{headers:{range}})).status,416);
});
test('future protected v11 activation is accepted only with exact artifact metadata',async()=>{
 assert.deepEqual(await (await call('/releases/latest.json',env(v11))).json(),v11);
 for(const patch of [{sha256:'f'.repeat(64)},{sourceSha:'f'.repeat(40)},{size:1},
  {objectKey:v9.objectKey},{versionName:'0.12.0'},{signerSha256:'f'.repeat(64)}])
  assert.equal((await call('/releases/latest.json',env({...v11,...patch}))).status,409);
 for(const patch of [{size:1},{customMetadata:{...meta(v11).customMetadata,sha256:'f'.repeat(64)}},
  {customMetadata:{...meta(v11).customMetadata,sourcesha:'f'.repeat(40)}},
  {customMetadata:{...meta(v11).customMetadata,signersha256:'f'.repeat(64)}}]){
  assert.equal((await call('/releases/11/erp-11.apk',env(v9,patch))).status,409);
  assert.equal((await call('/releases/latest.json',env(v11,patch))).status,409);
 }
});
test('v11 change does not allow arbitrary objects, writes, query injection or older-release breakage',async()=>{
 const storage=env();
 for(const path of ['/releases/13/erp-13.apk','/releases/11/erp-11.apk?x=1','/private'])
  assert.equal((await call(path,storage)).status,404);
 for(const method of ['PUT','POST','DELETE'])
  assert.equal((await call('/releases/latest.json',storage,{method})).status,404);
 const old=await call('/releases/9/erp-9.apk',storage);
 assert.equal(old.status,200);assert.equal(old.headers.get('x-erp-sha256'),v9.sha256);
});
