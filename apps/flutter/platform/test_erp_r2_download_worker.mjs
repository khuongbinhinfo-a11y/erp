import test from "node:test";
import assert from "node:assert/strict";
import worker from "./erp_r2_download_worker.mjs";
const BASE="https://erp-android-download.gustavjung24.workers.dev";
const SIGNER="545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028";
const SHA1="385766285dfc21e4c9d8cca3ab9d332e94476df1ec5ddbe02628bc0dc46b1328";
const SHA2="c1c047754b69e466467c7997c6dd2cb752b806a5a8e4f2d1609524b59102b7c0";
const SHA3="5bce59f3dea1143f148632f5bfc17552b2f4dd3d6a10d56cf5f4e4ef7c23f9f0";
const SHA4="1ad76237794d167df8d9b7fbe928879def8952c7451731e81bcc4421a0c12370";
const SHA5="d050f77e19fa1ce4ba4ac4011442ed7955f7342252f2805ad9db61ddfe0616cf";
const SHA6="c0865670dd95065358aa0028ffc5e08af1609d4740f5ea4b74b9b879b0c8140c";
const SHA7="f16b8dded86468a68bbfcca74e26895a980ee59eca1d79038ce6626f583bc878";
const SHA8="e2d4d8e6a4a844b22d9bbfc9f4d5feca874f18de3188182c4a62ca46cabc1d3e";
const SHA9="282af6cd980ee185fe58b291e431559e3ab7ca13e1e6fd215560138a71d9a317";
const SHA10="3d2534aeaeaa7039301d4765fc9f7200046522d2ce5e7ffe8b9b6c13578bfc25";
const SOURCE10="849004502a026243c5570373b91c9f9881abba87";
const manifest={schema:1,versionCode:2,versionName:"0.2.0",
  packageName:"vn.erpdistribution.erp_distribution",sha256:SHA2,signerSha256:SIGNER,
  size:63769586,objectKey:"releases/2/erp-2.apk",sourceSha:"9963be10fd6d648474b826bcb5e917adbde03b5c",
  releasedAt:"2026-11-26T00:00:00Z",notes:"Android mobile 0.2.0"};
const manifest3={...manifest,versionCode:3,versionName:"0.3.0",
  sha256:SHA3,size:64343306,objectKey:"releases/3/erp-3.apk",
  sourceSha:"56384b325b55129f028906edf3d9b2b33e20b6bb",notes:"POS M4 Android 0.3.0"};
const manifest4={...manifest,versionCode:4,versionName:"0.4.0",
  sha256:SHA4,size:64359714,objectKey:"releases/4/erp-4.apk",
  sourceSha:"a3e2c8f514b23865cc3b6795230939189f092feb",notes:"ERP UX-B Android 0.4.0"};
const manifest5={...manifest,versionCode:5,versionName:"0.5.0",
  sha256:SHA5,size:64605474,objectKey:"releases/5/erp-5.apk",
  sourceSha:"d97e58e9ea437420285cb9a563bf7bb4005f14f4",notes:"ERP UX-C Android 0.5.0"};
const manifest6={...manifest,versionCode:6,versionName:"0.6.0",
  sha256:SHA6,size:64949914,objectKey:"releases/6/erp-6.apk",
  sourceSha:"be18bcb12e97b78b9752b881e561ab90777ca5fd",notes:"ERP T3-C Android 0.6.0"};
const manifest7={...manifest,versionCode:7,versionName:"0.7.0",
  sha256:SHA7,size:65310490,objectKey:"releases/7/erp-7.apk",
  sourceSha:"8194a9d54e9501f736d0294b73f7454f7f300a44",notes:"ERP T5-A Android 0.7.0"};
const manifest8={...manifest7,versionCode:8,versionName:"0.8.0",
  sha256:SHA8,size:66327198,objectKey:"releases/8/erp-8.apk",
  sourceSha:"c32b65d89c75c009a0c65284277ebdebe394190e",notes:"ERP Android 0.8.0: IA-B, IA-C, T5-D và T6-A"};
const manifest9={...manifest8,versionCode:9,versionName:"0.9.0",sha256:SHA9,
  size:66343582,objectKey:"releases/9/erp-9.apk",sourceSha:"ac65f22832d72579bdbe95c851091264c8cc2af2",
  notes:"ERP Android 0.9.0: menu phân nhóm riêng Android"};
const manifest10={...manifest9,versionCode:10,versionName:"0.10.0",sha256:SHA10,
  size:66507422,objectKey:"releases/10/erp-10.apk",sourceSha:SOURCE10,
  notes:"ERP Android v10: đồng bộ cập nhật từ mã nguồn ERP mới"};
const meta=(size,sha)=>({size,customMetadata:{sha256:sha,signersha256:SIGNER}});
const store={
  "releases/1/erp-1.apk":meta(63425634,SHA1),
  "releases/2/erp-2.apk":meta(63769586,SHA2),
  "releases/3/erp-3.apk":meta(64343306,SHA3),
  "releases/4/erp-4.apk":{size:64359714,customMetadata:{sha256:SHA4,
    signersha256:SIGNER,sourcesha:"a3e2c8f514b23865cc3b6795230939189f092feb"}},
  "releases/5/erp-5.apk":{size:64605474,customMetadata:{sha256:SHA5,
    signersha256:SIGNER,sourcesha:"d97e58e9ea437420285cb9a563bf7bb4005f14f4"}},
  "releases/6/erp-6.apk":{size:64949914,customMetadata:{sha256:SHA6,
    signersha256:SIGNER,sourcesha:"be18bcb12e97b78b9752b881e561ab90777ca5fd"}},
  "releases/7/erp-7.apk":{size:65310490,customMetadata:{sha256:SHA7,
    signersha256:SIGNER,sourcesha:"8194a9d54e9501f736d0294b73f7454f7f300a44"}},
  "releases/8/erp-8.apk":{size:66327198,customMetadata:{sha256:SHA8,
    signersha256:SIGNER,sourcesha:"c32b65d89c75c009a0c65284277ebdebe394190e"}},
  "releases/9/erp-9.apk":{size:66343582,customMetadata:{sha256:SHA9,
    signersha256:SIGNER,sourcesha:"ac65f22832d72579bdbe95c851091264c8cc2af2"}},
  "releases/10/erp-10.apk":{size:66507422,customMetadata:{sha256:SHA10,
    signersha256:SIGNER,sourcesha:SOURCE10}},
  "releases/latest.json":{size:JSON.stringify(manifest).length}
};
let calls=[];
const bucket={
  head:async key=>{calls.push(["head",key]);return store[key]||null},
  get:async (key,opts)=>{calls.push(["get",key,opts||null]);
    if(key==="releases/latest.json")return {text:async()=>JSON.stringify(manifest)};
    const info=store[key];return info?{...info,body:new Response("apk-stream").body}:null}
};
const env={ERP_ANDROID_RELEASES:bucket};
test("old APK path remains downloadable",async()=>{
  calls=[];
  const res=await worker.fetch(new Request(BASE+"/ERP-Android-0.1.0.apk"),env);
  assert.equal(res.status,200);assert.equal(res.headers.get("x-erp-sha256"),SHA1);
  assert.equal(await res.text(),"apk-stream");
});
test("signed v2 exact key supports range and HEAD",async()=>{
  calls=[];
  const path="/releases/2/erp-2.apk";
  const res=await worker.fetch(new Request(BASE+path),env);
  assert.equal(res.status,200);assert.equal(res.headers.get("content-length"),"63769586");
  assert.equal(res.headers.get("x-erp-sha256"),SHA2);
  const partial=await worker.fetch(new Request(BASE+path,{headers:{range:"bytes=10-"}}),env);
  assert.equal(partial.status,206);
  assert.equal(partial.headers.get("content-range"),"bytes 10-63769585/63769586");
  assert.deepEqual(calls[calls.length-1],["get","releases/2/erp-2.apk",{range:{offset:10}}]);
  const head=await worker.fetch(new Request(BASE+path,{method:"HEAD"}),env);
  assert.equal(head.status,200);assert.equal(head.body,null);
  assert.equal((await worker.fetch(new Request(BASE+path,{headers:{range:"bytes=999999999-"}}),env)).status,416);
});
test("R2 latest relay enforces immutable APK identity",async()=>{
  calls=[];
  const res=await worker.fetch(new Request(BASE+"/releases/latest.json"),env);
  assert.equal(res.status,200);assert.deepEqual(JSON.parse(await res.text()),manifest);
  assert.deepEqual(calls.map(x=>x[1]),["releases/latest.json","releases/latest.json","releases/2/erp-2.apk"]);
  const bad={ERP_ANDROID_RELEASES:{head:bucket.head,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify({...manifest,sha256:SHA1})}:null}};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),bad)).status,409);
});
test("signed v3 APK is available for device UAT without activating latest",async()=>{
  const direct=await worker.fetch(new Request(BASE+"/ERP-Android-0.3.0.apk"),env);
  assert.equal(direct.status,200);
  assert.equal(direct.headers.get("x-erp-sha256"),SHA3);
  assert.equal(direct.headers.get("content-length"),"64343306");
  const ranged=await worker.fetch(new Request(BASE+"/releases/3/erp-3.apk",{headers:{range:"bytes=64-"}}),env);
  assert.equal(ranged.status,206);
  assert.equal(ranged.headers.get("content-range"),"bytes 64-64343305/64343306");
  const current=await worker.fetch(new Request(BASE+"/releases/latest.json"),env);
  assert.equal((await current.json()).versionCode,2);
});
test("v3 latest relay accepts only the approved 0.3.0 artifact",async()=>{
  const env3={ERP_ANDROID_RELEASES:{
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest3).length}:store[key]||null,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify(manifest3)}:
      store[key]?{...store[key],body:new Response("apk-stream").body}:null
  }};
  const ok=await worker.fetch(new Request(BASE+"/releases/latest.json"),env3);
  assert.equal(ok.status,200);
  assert.deepEqual(await ok.json(),manifest3);
  const bad={ERP_ANDROID_RELEASES:{...env3.ERP_ANDROID_RELEASES,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify({...manifest3,sourceSha:"f".repeat(40)})}:null
  }};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),bad)).status,409);
});
test("signed UX-B 0.4.0 APK is downloadable by immutable key and friendly filename before activation",async()=>{
  calls=[];
  const direct=await worker.fetch(new Request(BASE+"/ERP-Android-0.4.0.apk"),env);
  assert.equal(direct.status,200);
  assert.equal(direct.headers.get("x-erp-sha256"),SHA4);
  assert.equal(direct.headers.get("x-erp-signer-sha256"),SIGNER);
  assert.equal(direct.headers.get("content-length"),"64359714");
  assert.equal(await direct.text(),"apk-stream");
  const path=BASE+"/releases/4/erp-4.apk";
  const part=await worker.fetch(new Request(path,{headers:{range:"bytes=64-"}}),env);
  assert.equal(part.status,206);
  assert.equal(part.headers.get("content-range"),"bytes 64-64359713/64359714");
  const head=await worker.fetch(new Request(path,{method:"HEAD"}),env);
  assert.equal(head.status,200);
  assert.equal(head.body,null);
  assert.equal((await worker.fetch(new Request(path+"?debug=1"),env)).status,404);
});
test("v4 latest relay verifies published manifest only when pointer is approved later",async()=>{
  const env4={ERP_ANDROID_RELEASES:{
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest4).length}:store[key]||null,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify(manifest4)}:
      store[key]?{...store[key],body:new Response("apk-stream").body}:null
  }};
  const ok=await worker.fetch(new Request(BASE+"/releases/latest.json"),env4);
  assert.equal(ok.status,200);
  assert.deepEqual(await ok.json(),manifest4);
  for(const changed of [
    {sourceSha:"b".repeat(40)},
    {sha256:SHA3},
    {signerSha256:"c".repeat(64)},
    {objectKey:"releases/3/erp-3.apk"}
  ]){
    const wrong={ERP_ANDROID_RELEASES:{...env4.ERP_ANDROID_RELEASES,
      get:async key=>key==="releases/latest.json"?
        {text:async()=>JSON.stringify({...manifest4,...changed})}:null
    }};
    assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),wrong)).status,409);
  }
  const mismatched={ERP_ANDROID_RELEASES:{...env4.ERP_ANDROID_RELEASES,
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest4).length}:
      key==="releases/4/erp-4.apk"?{...store[key],customMetadata:{...store[key].customMetadata,sourcesha:"b".repeat(40)}}:store[key]||null
  }};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),mismatched)).status,409);
});
test("arbitrary R2 files, writes and queries are denied",async()=>{
  for(const path of ["/releases/11/erp-11.apk","/releases/2/manifest.json","/private","/releases/latest.json?a=1"]){
    assert.equal((await worker.fetch(new Request(BASE+path),env)).status,404);
  }
  for(const method of ["POST","PUT","DELETE"])assert.equal(
    (await worker.fetch(new Request(BASE+"/releases/latest.json",{method}),env)).status,404);
});
test("incorrect R2 signer/hash is denied",async()=>{
  const bad={ERP_ANDROID_RELEASES:{head:async()=>meta(63769586,SHA1),
    get:async()=>{throw Error("GET must not happen")}}};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/2/erp-2.apk"),bad)).status,409);
});

test("UX-C v5 signed APK downloaded in full or resumed, old releases preserved",async()=>{
  for(const path of ["/ERP-Android-0.5.0.apk","/releases/5/erp-5.apk"]){
    const resp=await worker.fetch(new Request(BASE+path),env);
    assert.equal(resp.status,200);
    assert.equal(resp.headers.get("x-erp-sha256"),SHA5);
    assert.equal(resp.headers.get("x-erp-signer-sha256"),SIGNER);
    assert.equal(resp.headers.get("content-length"),"64605474");
    assert.equal(await resp.text(),"apk-stream");
  }
  const resume=await worker.fetch(new Request(BASE+"/releases/5/erp-5.apk",
    {headers:{range:"bytes=64605464-"}}),env);
  assert.equal(resume.status,206);
  assert.equal(resume.headers.get("content-range"),"bytes 64605464-64605473/64605474");
  const head=await worker.fetch(new Request(BASE+"/ERP-Android-0.5.0.apk",{method:"HEAD"}),env);
  assert.equal(head.status,200);
  assert.equal(head.body,null);
  assert.equal((await worker.fetch(new Request(BASE+"/ERP-Android-0.4.0.apk"),env)).status,200);
});
test("UX-C latest relay validates v5 hash, signer, object, source and version",async()=>{
  const env5={ERP_ANDROID_RELEASES:{
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest5).length}:store[key]||null,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify(manifest5)}:
      store[key]?{...store[key],body:new Response("apk-stream").body}:null
  }};
  const ok=await worker.fetch(new Request(BASE+"/releases/latest.json"),env5);
  assert.equal(ok.status,200);
  assert.deepEqual(await ok.json(),manifest5);
  for(const change of [
    {sha256:SHA4},{sourceSha:"f".repeat(40)},{objectKey:"releases/4/erp-4.apk"},
    {signerSha256:"e".repeat(64)},{versionCode:6}
  ]){
    const bad={ERP_ANDROID_RELEASES:{...env5.ERP_ANDROID_RELEASES,
      get:async key=>key==="releases/latest.json"?
        {text:async()=>JSON.stringify({...manifest5,...change})}:null
    }};
    assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),bad)).status,409);
  }
  const wrong={ERP_ANDROID_RELEASES:{...env5.ERP_ANDROID_RELEASES,
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest5).length}:
      key==="releases/5/erp-5.apk"?{...store[key],customMetadata:{...store[key].customMetadata,sourcesha:"b".repeat(40)}}:store[key]||null
  }};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),wrong)).status,409);
});

test("signed T3-C v6 immutable APK is UAT-downloadable, latest remains v5 until approved",async()=>{
  for(const path of ["/ERP-Android-0.6.0.apk","/releases/6/erp-6.apk"]){
    const res=await worker.fetch(new Request(BASE+path),env);
    assert.equal(res.status,200);
    assert.equal(res.headers.get("x-erp-sha256"),SHA6);
    assert.equal(res.headers.get("content-length"),"64949914");
  }
  const part=await worker.fetch(new Request(BASE+"/releases/6/erp-6.apk",{headers:{range:"bytes=64949904-"}}),env);
  assert.equal(part.status,206);
  assert.equal(part.headers.get("content-range"),"bytes 64949904-64949913/64949914");
  const check={ERP_ANDROID_RELEASES:{
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest6).length}:store[key]||null,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify(manifest6)}:
      store[key]?{...store[key],body:new Response("apk-stream").body}:null
  }};
  const rel=await worker.fetch(new Request(BASE+"/releases/latest.json"),check);
  assert.equal(rel.status,200);assert.deepEqual(await rel.json(),manifest6);
  const bad={ERP_ANDROID_RELEASES:{...check.ERP_ANDROID_RELEASES,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify({...manifest6,sourceSha:"f".repeat(40)})}:null}};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),bad)).status,409);
});

test("T5-A v7 signed APK exact immutable path, friendly name and range support",async()=>{
  for(const path of ["/ERP-Android-0.7.0.apk","/releases/7/erp-7.apk"]){
    const res=await worker.fetch(new Request(BASE+path),env);
    assert.equal(res.status,200);
    assert.equal(res.headers.get("x-erp-sha256"),SHA7);
    assert.equal(res.headers.get("x-erp-signer-sha256"),SIGNER);
    assert.equal(res.headers.get("content-length"),"65310490");
  }
  const part=await worker.fetch(new Request(BASE+"/releases/7/erp-7.apk",{headers:{range:"bytes=65310480-"}}),env);
  assert.equal(part.status,206);
  assert.equal(part.headers.get("content-range"),"bytes 65310480-65310489/65310490");
  const head=await worker.fetch(new Request(BASE+"/releases/7/erp-7.apk",{method:"HEAD"}),env);
  assert.equal(head.status,200);assert.equal(head.body,null);
});
test("T5-A v7 latest relay fail-closed on forged signer, source, hash and object",async()=>{
  const bkt={ERP_ANDROID_RELEASES:{
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest7).length}:store[key]||null,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify(manifest7)}:
      store[key]?{...store[key],body:new Response("apk-stream").body}:null
  }};
  const valid=await worker.fetch(new Request(BASE+"/releases/latest.json"),bkt);
  assert.equal(valid.status,200);assert.deepEqual(await valid.json(),manifest7);
  for(const change of [{sha256:SHA6},{sourceSha:"f".repeat(40)},
    {signerSha256:"e".repeat(64)},{objectKey:"releases/6/erp-6.apk"},{versionCode:8}]){
    const fake={ERP_ANDROID_RELEASES:{...bkt.ERP_ANDROID_RELEASES,
      get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify({...manifest7,...change})}:null}};
    assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),fake)).status,409);
  }
});

// The version 8 APK is public for controlled device UAT, but OTA activation remains separate.
test("v8 signed APK friendly and immutable paths support GET, HEAD, Range",async()=>{
  for(const path of ["/ERP-Android-0.8.0.apk","/releases/8/erp-8.apk"]){
    const res=await worker.fetch(new Request(BASE+path),env);
    assert.equal(res.status,200);
    assert.equal(res.headers.get("x-erp-sha256"),SHA8);
    assert.equal(res.headers.get("x-erp-signer-sha256"),SIGNER);
    assert.equal(res.headers.get("content-length"),"66327198");
  }
  const part=await worker.fetch(new Request(BASE+"/releases/8/erp-8.apk",
    {headers:{range:"bytes=66327182-"}}),env);
  assert.equal(part.status,206);
  assert.equal(part.headers.get("content-range"),"bytes 66327182-66327197/66327198");
  const head=await worker.fetch(new Request(BASE+"/releases/8/erp-8.apk",{method:"HEAD"}),env);
  assert.equal(head.status,200);
  assert.equal(head.body,null);
  assert.equal((await worker.fetch(new Request(BASE+"/releases/8/erp-8.apk",
    {headers:{range:"bytes=66327198-"}}),env)).status,416);
});

test("v8 latest manifest can be validated, but cannot activate without matching R2 identity",async()=>{
  const bkt={ERP_ANDROID_RELEASES:{
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest8).length}:store[key]||null,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify(manifest8)}:
      store[key]?{...store[key],body:new Response("apk-stream").body}:null
  }};
  const response=await worker.fetch(new Request(BASE+"/releases/latest.json"),bkt);
  assert.equal(response.status,200);
  assert.deepEqual(await response.json(),manifest8);
  for(const change of [
    {sha256:SHA7},{sourceSha:"f".repeat(40)},
    {signerSha256:"f".repeat(64)},{objectKey:"releases/7/erp-7.apk"},
    {versionCode:7},{versionName:"0.7.0"}
  ]){
    const bad={ERP_ANDROID_RELEASES:{...bkt.ERP_ANDROID_RELEASES,
      get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify({...manifest8,...change})}:null}};
    assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),bad)).status,409);
  }
  const tampered={ERP_ANDROID_RELEASES:{...bkt.ERP_ANDROID_RELEASES,
    head:async key=>key==="releases/8/erp-8.apk"?
      {...store[key],customMetadata:{...store[key].customMetadata,sourcesha:"f".repeat(40)}}:
      key==="releases/latest.json"?{size:JSON.stringify(manifest8).length}:store[key]||null}};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),tampered)).status,409);
});


test("v9 signed APK supports immutable/friendly GET, HEAD, Range without altering v8",async()=>{
  for(const path of ["/ERP-Android-0.9.0.apk","/releases/9/erp-9.apk"]){
    const r=await worker.fetch(new Request(BASE+path),env);
    assert.equal(r.status,200);
    assert.equal(r.headers.get("x-erp-sha256"),SHA9);
    assert.equal(r.headers.get("x-erp-signer-sha256"),SIGNER);
    assert.equal(r.headers.get("content-length"),"66343582");
  }
  const partial=await worker.fetch(new Request(BASE+"/releases/9/erp-9.apk",
    {headers:{range:"bytes=66343562-"}}),env);
  assert.equal(partial.status,206);
  assert.equal(partial.headers.get("content-range"),"bytes 66343562-66343581/66343582");
  const head=await worker.fetch(new Request(BASE+"/releases/9/erp-9.apk",{method:"HEAD"}),env);
  assert.equal(head.status,200);assert.equal(head.body,null);
  assert.equal((await worker.fetch(new Request(BASE+"/releases/9/erp-9.apk",
    {headers:{range:"bytes=66343582-"}}),env)).status,416);
  assert.equal((await worker.fetch(new Request(BASE+"/ERP-Android-0.8.0.apk"),env)).status,200);
});

test("v9 latest validates exact signer/hash/commit/size, denies tampering",async()=>{
  const bucket9={ERP_ANDROID_RELEASES:{
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest9).length}:store[key]||null,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify(manifest9)}:
      store[key]?{...store[key],body:new Response("apk-stream").body}:null
  }};
  const valid=await worker.fetch(new Request(BASE+"/releases/latest.json"),bucket9);
  assert.equal(valid.status,200);assert.deepEqual(await valid.json(),manifest9);
  for(const change of [
    {sha256:SHA8},{sourceSha:"e".repeat(40)},
    {signerSha256:"e".repeat(64)},{versionCode:8},
    {versionName:"0.8.0"},{size:66343581},
    {objectKey:"releases/8/erp-8.apk"}
  ]){
    const bad={ERP_ANDROID_RELEASES:{...bucket9.ERP_ANDROID_RELEASES,
      get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify({...manifest9,...change})}:null}};
    assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),bad)).status,409);
  }
  const mismatched={ERP_ANDROID_RELEASES:{...bucket9.ERP_ANDROID_RELEASES,
    head:async key=>key==="releases/9/erp-9.apk"?
      {...store[key],customMetadata:{...store[key].customMetadata,sourcesha:"e".repeat(40)}}:
      key==="releases/latest.json"?{size:JSON.stringify(manifest9).length}:store[key]||null}};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),mismatched)).status,409);
});


test("v10 signed immutable APK supports friendly GET, HEAD, Range before OTA activation",async()=>{
  for(const path of ["/ERP-Android-0.10.0.apk","/releases/10/erp-10.apk"]){
    const response=await worker.fetch(new Request(BASE+path),env);
    assert.equal(response.status,200);
    assert.equal(response.headers.get("x-erp-sha256"),SHA10);
    assert.equal(response.headers.get("x-erp-signer-sha256"),SIGNER);
    assert.equal(response.headers.get("content-length"),"66507422");
    assert.equal(await response.text(),"apk-stream");
  }
  const part=await worker.fetch(new Request(BASE+"/releases/10/erp-10.apk",
    {headers:{range:"bytes=66507402-"}}),env);
  assert.equal(part.status,206);
  assert.equal(part.headers.get("content-range"),"bytes 66507402-66507421/66507422");
  const head=await worker.fetch(new Request(BASE+"/releases/10/erp-10.apk",{method:"HEAD"}),env);
  assert.equal(head.status,200);assert.equal(head.body,null);
  assert.equal((await worker.fetch(new Request(BASE+"/releases/10/erp-10.apk",
    {headers:{range:"bytes=66507422-"}}),env)).status,416);
  assert.equal((await worker.fetch(new Request(BASE+"/ERP-Android-0.9.0.apk"),env)).status,200);
});
test("v10 manifest is pinned to actual immutable source, signer, size and hash",async()=>{
  const bkt={ERP_ANDROID_RELEASES:{
    head:async key=>key==="releases/latest.json"?{size:JSON.stringify(manifest10).length}:store[key]||null,
    get:async key=>key==="releases/latest.json"?{text:async()=>JSON.stringify(manifest10)}:
      store[key]?{...store[key],body:new Response("apk-stream").body}:null
  }};
  const valid=await worker.fetch(new Request(BASE+"/releases/latest.json"),bkt);
  assert.equal(valid.status,200);assert.deepEqual(await valid.json(),manifest10);
  for(const change of [
    {sha256:SHA9},{sourceSha:"f".repeat(40)},{size:66507421},
    {signerSha256:"e".repeat(64)},{versionCode:9},
    {versionName:"0.9.0"},{objectKey:"releases/9/erp-9.apk"}
  ]){
    const fake={ERP_ANDROID_RELEASES:{...bkt.ERP_ANDROID_RELEASES,
      get:async key=>key==="releases/latest.json"?
        {text:async()=>JSON.stringify({...manifest10,...change})}:null}};
    assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),fake)).status,409);
  }
  const wrong={ERP_ANDROID_RELEASES:{...bkt.ERP_ANDROID_RELEASES,
    head:async key=>key==="releases/10/erp-10.apk"?
      {...store[key],customMetadata:{...store[key].customMetadata,sourcesha:"f".repeat(40)}}:
      key==="releases/latest.json"?{size:JSON.stringify(manifest10).length}:store[key]||null}};
  assert.equal((await worker.fetch(new Request(BASE+"/releases/latest.json"),wrong)).status,409);
});
