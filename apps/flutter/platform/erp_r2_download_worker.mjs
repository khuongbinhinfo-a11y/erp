// Immutable signed ERP Android artifact Worker. Public APK bytes are non-secret;
// the app's backend still enforces session, grants and short-lived download ticket.
const SIGNER="545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028";
const RELEASES={
  "/ERP-Android-0.1.0.apk":{key:"releases/1/erp-1.apk",name:"ERP-Android-0.1.0.apk",
    sha:"385766285dfc21e4c9d8cca3ab9d332e94476df1ec5ddbe02628bc0dc46b1328",size:63425634},
  "/ERP-Android-0.2.0.apk":{key:"releases/2/erp-2.apk",name:"ERP-Android-0.2.0.apk",
    sha:"c1c047754b69e466467c7997c6dd2cb752b806a5a8e4f2d1609524b59102b7c0",size:63769586},
  "/releases/2/erp-2.apk":{key:"releases/2/erp-2.apk",name:"ERP-Android-0.2.0.apk",
    sha:"c1c047754b69e466467c7997c6dd2cb752b806a5a8e4f2d1609524b59102b7c0",size:63769586},
  "/ERP-Android-0.3.0.apk":{key:"releases/3/erp-3.apk",name:"ERP-Android-0.3.0.apk",
    sha:"5bce59f3dea1143f148632f5bfc17552b2f4dd3d6a10d56cf5f4e4ef7c23f9f0",size:64343306},
  "/releases/3/erp-3.apk":{key:"releases/3/erp-3.apk",name:"ERP-Android-0.3.0.apk",
    sha:"5bce59f3dea1143f148632f5bfc17552b2f4dd3d6a10d56cf5f4e4ef7c23f9f0",size:64343306},
  "/ERP-Android-0.4.0.apk":{key:"releases/4/erp-4.apk",name:"ERP-Android-0.4.0.apk",
    sha:"1ad76237794d167df8d9b7fbe928879def8952c7451731e81bcc4421a0c12370",size:64359714,
    source:"a3e2c8f514b23865cc3b6795230939189f092feb"},
  "/releases/4/erp-4.apk":{key:"releases/4/erp-4.apk",name:"ERP-Android-0.4.0.apk",
    sha:"1ad76237794d167df8d9b7fbe928879def8952c7451731e81bcc4421a0c12370",size:64359714,
    source:"a3e2c8f514b23865cc3b6795230939189f092feb"},
  "/ERP-Android-0.5.0.apk":{key:"releases/5/erp-5.apk",name:"ERP-Android-0.5.0.apk",
    sha:"d050f77e19fa1ce4ba4ac4011442ed7955f7342252f2805ad9db61ddfe0616cf",size:64605474,source:"d97e58e9ea437420285cb9a563bf7bb4005f14f4"},
  "/releases/5/erp-5.apk":{key:"releases/5/erp-5.apk",name:"ERP-Android-0.5.0.apk",
    sha:"d050f77e19fa1ce4ba4ac4011442ed7955f7342252f2805ad9db61ddfe0616cf",size:64605474,source:"d97e58e9ea437420285cb9a563bf7bb4005f14f4"},
  "/ERP-Android-0.6.0.apk":{key:"releases/6/erp-6.apk",name:"ERP-Android-0.6.0.apk",
    sha:"c0865670dd95065358aa0028ffc5e08af1609d4740f5ea4b74b9b879b0c8140c",size:64949914,source:"be18bcb12e97b78b9752b881e561ab90777ca5fd"},
  "/releases/6/erp-6.apk":{key:"releases/6/erp-6.apk",name:"ERP-Android-0.6.0.apk",
    sha:"c0865670dd95065358aa0028ffc5e08af1609d4740f5ea4b74b9b879b0c8140c",size:64949914,source:"be18bcb12e97b78b9752b881e561ab90777ca5fd"},
  "/ERP-Android-0.7.0.apk":{key:"releases/7/erp-7.apk",name:"ERP-Android-0.7.0.apk",
    sha:"f16b8dded86468a68bbfcca74e26895a980ee59eca1d79038ce6626f583bc878",size:65310490,source:"8194a9d54e9501f736d0294b73f7454f7f300a44"},
  "/releases/7/erp-7.apk":{key:"releases/7/erp-7.apk",name:"ERP-Android-0.7.0.apk",
    sha:"f16b8dded86468a68bbfcca74e26895a980ee59eca1d79038ce6626f583bc878",size:65310490,source:"8194a9d54e9501f736d0294b73f7454f7f300a44"},
  "/ERP-Android-0.8.0.apk":{key:"releases/8/erp-8.apk",name:"ERP-Android-0.8.0.apk",
    sha:"e2d4d8e6a4a844b22d9bbfc9f4d5feca874f18de3188182c4a62ca46cabc1d3e",size:66327198,source:"c32b65d89c75c009a0c65284277ebdebe394190e"},
  "/releases/8/erp-8.apk":{key:"releases/8/erp-8.apk",name:"ERP-Android-0.8.0.apk",
    sha:"e2d4d8e6a4a844b22d9bbfc9f4d5feca874f18de3188182c4a62ca46cabc1d3e",size:66327198,source:"c32b65d89c75c009a0c65284277ebdebe394190e"},
  "/ERP-Android-0.9.0.apk":{key:"releases/9/erp-9.apk",name:"ERP-Android-0.9.0.apk",
    sha:"282af6cd980ee185fe58b291e431559e3ab7ca13e1e6fd215560138a71d9a317",size:66343582,source:"ac65f22832d72579bdbe95c851091264c8cc2af2"},
  "/releases/9/erp-9.apk":{key:"releases/9/erp-9.apk",name:"ERP-Android-0.9.0.apk",
    sha:"282af6cd980ee185fe58b291e431559e3ab7ca13e1e6fd215560138a71d9a317",size:66343582,source:"ac65f22832d72579bdbe95c851091264c8cc2af2"},
  "/ERP-Android-0.10.0.apk":{key:"releases/10/erp-10.apk",name:"ERP-Android-0.10.0.apk",
    sha:"3d2534aeaeaa7039301d4765fc9f7200046522d2ce5e7ffe8b9b6c13578bfc25",size:66507422,source:"849004502a026243c5570373b91c9f9881abba87"},
  "/releases/10/erp-10.apk":{key:"releases/10/erp-10.apk",name:"ERP-Android-0.10.0.apk",
    sha:"3d2534aeaeaa7039301d4765fc9f7200046522d2ce5e7ffe8b9b6c13578bfc25",size:66507422,source:"849004502a026243c5570373b91c9f9881abba87"},
  "/ERP-Android-0.11.0.apk":{key:"releases/11/erp-11.apk",name:"ERP-Android-0.11.0.apk",
    sha:"6da0163c32a4003fed8628a8747813c952e5b5635d9a6e37d5d65a72caa8e4f4",size:66523826,source:"5ea80f482613c9a1030a4e5da576e83844826c20"},
  "/releases/11/erp-11.apk":{key:"releases/11/erp-11.apk",name:"ERP-Android-0.11.0.apk",
    sha:"6da0163c32a4003fed8628a8747813c952e5b5635d9a6e37d5d65a72caa8e4f4",size:66523826,source:"5ea80f482613c9a1030a4e5da576e83844826c20"},
  "/ERP-Android-0.12.0.apk":{key:"releases/12/erp-12.apk",name:"ERP-Android-0.12.0.apk",
    sha:"240fcc5adfe40d4caac50cfeaf1e78b308847785cc10e246d0f73a7c5f7957c7",size:66523826,source:"c96bf9a24a4ddb381a0a8cfd348f40df0e995f04"},
  "/releases/12/erp-12.apk":{key:"releases/12/erp-12.apk",name:"ERP-Android-0.12.0.apk",
    sha:"240fcc5adfe40d4caac50cfeaf1e78b308847785cc10e246d0f73a7c5f7957c7",size:66523826,source:"c96bf9a24a4ddb381a0a8cfd348f40df0e995f04"},
  "/ERP-Android-0.13.0.apk":{key:"releases/13/erp-13.apk",name:"ERP-Android-0.13.0.apk",
    sha:"0f049d1295d86c95dcd40c496f1b447180e839315e6b4b00044d31449acc4e23",size:66736822,source:"58a6ac077cc94c558e03ac6f057748124448445c"},
  "/releases/13/erp-13.apk":{key:"releases/13/erp-13.apk",name:"ERP-Android-0.13.0.apk",
    sha:"0f049d1295d86c95dcd40c496f1b447180e839315e6b4b00044d31449acc4e23",size:66736822,source:"58a6ac077cc94c558e03ac6f057748124448445c"},
};
const PKG="vn.erpdistribution.erp_distribution";
const SOURCE_2="9963be10fd6d648474b826bcb5e917adbde03b5c";
const SOURCE_3="56384b325b55129f028906edf3d9b2b33e20b6bb";
const SOURCE_4="a3e2c8f514b23865cc3b6795230939189f092feb";
const SOURCE_5="d97e58e9ea437420285cb9a563bf7bb4005f14f4";
const SOURCE_6="be18bcb12e97b78b9752b881e561ab90777ca5fd";
const SOURCE_7="8194a9d54e9501f736d0294b73f7454f7f300a44";
const SOURCE_8="c32b65d89c75c009a0c65284277ebdebe394190e";
const SOURCE_9="ac65f22832d72579bdbe95c851091264c8cc2af2";
const SOURCE_10="849004502a026243c5570373b91c9f9881abba87";
const SOURCE_11="5ea80f482613c9a1030a4e5da576e83844826c20";
const SOURCE_12="c96bf9a24a4ddb381a0a8cfd348f40df0e995f04";
const SOURCE_13="58a6ac077cc94c558e03ac6f057748124448445c";
function fail(status,message){return new Response(message,{status,headers:{
  "content-type":"text/plain; charset=utf-8","cache-control":"no-store",
  "x-content-type-options":"nosniff"
}})}
function same(meta,release){
  return !!meta&&meta.size===release.size&&
    meta.customMetadata?.sha256===release.sha&&meta.customMetadata?.signersha256===SIGNER&&
    (!release.source||meta.customMetadata?.sourcesha===release.source);
}
function releaseValid(x){
  if(!x||typeof x!=="object")return false;
  const r=RELEASES["/releases/"+x.versionCode+"/erp-"+x.versionCode+".apk"];
  const versionName=x.versionCode===2?"0.2.0":x.versionCode===3?"0.3.0":x.versionCode===4?"0.4.0":x.versionCode===5?"0.5.0":x.versionCode===6?"0.6.0":x.versionCode===7?"0.7.0":x.versionCode===8?"0.8.0":x.versionCode===9?"0.9.0":x.versionCode===10?"0.10.0":x.versionCode===11?"0.11.0":x.versionCode===12?"0.12.0":x.versionCode===13?"0.13.0":null;
  const sourceSha=x.versionCode===2?SOURCE_2:x.versionCode===3?SOURCE_3:x.versionCode===4?SOURCE_4:x.versionCode===5?SOURCE_5:x.versionCode===6?SOURCE_6:x.versionCode===7?SOURCE_7:x.versionCode===8?SOURCE_8:x.versionCode===9?SOURCE_9:x.versionCode===10?SOURCE_10:x.versionCode===11?SOURCE_11:x.versionCode===12?SOURCE_12:x.versionCode===13?SOURCE_13:null;
  return !!r&&!!versionName&&x.schema===1&&x.versionName===versionName&&
    x.packageName===PKG&&x.sha256===r.sha&&x.signerSha256===SIGNER&&
    x.size===r.size&&x.objectKey===r.key&&x.sourceSha===sourceSha&&
    typeof x.notes==="string"&&x.notes.length<=4000&&
    typeof x.releasedAt==="string"&&Number.isFinite(Date.parse(x.releasedAt));
}
export default {
  async fetch(request,env){
    const url=new URL(request.url);
    if((request.method!=="GET"&&request.method!=="HEAD")||url.search)return fail(404,"Not found");
    if(!env.ERP_ANDROID_RELEASES)return fail(503,"R2 unavailable");
    const bucket=env.ERP_ANDROID_RELEASES;
    if(url.pathname==="/releases/latest.json"){
      const meta=await bucket.head("releases/latest.json");
      if(!meta)return fail(404,"No active release");
      if(meta.size>16384)return fail(409,"Invalid manifest");
      const obj=await bucket.get("releases/latest.json");
      if(!obj)return fail(404,"No active release");
      const raw=await obj.text();
      let active;
      try{active=JSON.parse(raw)}catch{return fail(409,"Invalid manifest")}
      if(!releaseValid(active))return fail(409,"Release identity mismatch");
      const current=RELEASES["/releases/"+active.versionCode+"/erp-"+active.versionCode+".apk"];
      if(!current||!same(await bucket.head(current.key),current))return fail(409,"Signed APK mismatch");
      const headers={"content-type":"application/json; charset=utf-8",
        "content-length":String(new TextEncoder().encode(raw).length),
        "cache-control":"no-store","x-content-type-options":"nosniff"};
      return new Response(request.method==="HEAD"?null:raw,{status:200,headers});
    }
    const rel=RELEASES[url.pathname];
    if(!rel)return fail(404,"Not found");
    const meta=await bucket.head(rel.key);
    if(!meta)return fail(404,"APK unavailable");
    if(!same(meta,rel))return fail(409,"APK identity mismatch");
    const range=request.headers.get("range");
    const match=range===null?null:/^bytes=([0-9]+)-$/.exec(range);
    if(range!==null&&!match)return fail(416,"Invalid range");
    const offset=match?Number(match[1]):0;
    if(!Number.isSafeInteger(offset)||offset>=rel.size)return new Response(null,{status:416,
      headers:{"content-range":"bytes */"+rel.size,"cache-control":"no-store"}});
    const headers=new Headers({"content-type":"application/vnd.android.package-archive",
      "content-disposition":'attachment; filename="'+rel.name+'"',
      "content-length":String(rel.size-offset),"accept-ranges":"bytes",
      "x-content-type-options":"nosniff","cache-control":"no-store",
      "x-erp-sha256":rel.sha,"x-erp-signer-sha256":SIGNER});
    if(range!==null)headers.set("content-range","bytes "+offset+"-"+(rel.size-1)+"/"+rel.size);
    if(request.method==="HEAD")return new Response(null,{status:200,headers});
    const obj=await bucket.get(rel.key,range===null?undefined:{range:{offset}});
    if(!same(obj,rel))return fail(409,"APK content mismatch");
    return new Response(obj.body,{status:range===null?200:206,headers});
  }
};
