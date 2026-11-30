import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {spawnSync} from "node:child_process";
import {fileURLToPath} from "node:url";
import {validateRelease,releaseTicket,validTicket,releaseConfig,ERP_ANDROID_PACKAGE,selectOwnerAndroidUatRelease} from "./app_release_http.ts";
import {presignR2,presignReleaseRead} from "./r2_media_signer.ts";
const signer="a".repeat(64);
const release={schema:1,versionCode:1,versionName:"1.0.0",packageName:ERP_ANDROID_PACKAGE,
  sha256:"b".repeat(64),signerSha256:signer,size:200,objectKey:"releases/1/erp-1.apk",
  notes:"Bản đầu tiên",releasedAt:"2026-11-24T00:00:00Z",sourceSha:"c".repeat(40)};
test("T2 strict release manifest and independent R2 read namespace",()=>{
  assert.ok(validateRelease(release,signer));
  for(const patch of [{packageName:"other.app"},{signerSha256:"d".repeat(64)},{size:-1},
    {versionCode:0},{objectKey:"releases/2/erp-2.apk"},{objectKey:"../secret.apk"},
    {sha256:"xyz"},{sourceSha:"main"}])assert.equal(validateRelease({...release,...patch},signer),null);
  assert.equal(releaseConfig({}),null);
  const env={ERP_RELEASE_R2_ACCOUNT_ID:"a".repeat(32),ERP_RELEASE_R2_BUCKET:"erp-release",
    ERP_RELEASE_R2_ACCESS_KEY_ID:"b".repeat(32),ERP_RELEASE_R2_SECRET_ACCESS_KEY:"test-only".repeat(5),
    ERP_ANDROID_CERT_SHA256:signer,ERP_RELEASE_TICKET_SECRET:"test-only".repeat(5)};
  const config=releaseConfig(env)!;
  assert.ok(config);
  assert.equal(releaseConfig({...env,ERP_R2_BUCKET:"erp-release"}),null);
  const workerEnv={ERP_RELEASE_READ_ORIGIN:"https://erp-android-download.gustavjung24.workers.dev",
    ERP_ANDROID_CERT_SHA256:"545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028",
    ERP_RELEASE_TICKET_SECRET:"derived-ticket-test-only".repeat(3)};
  assert.equal(releaseConfig(workerEnv)?.readOrigin,workerEnv.ERP_RELEASE_READ_ORIGIN);
  assert.equal(releaseConfig({...workerEnv,ERP_RELEASE_READ_ORIGIN:"https://evil.example"}),null);
  assert.equal(releaseConfig({...workerEnv,ERP_ANDROID_CERT_SHA256:"a".repeat(64)}),null);
  assert.equal(releaseConfig({...workerEnv,ERP_RELEASE_TICKET_SECRET:"weak"}),null);
  assert.throws(()=>presignR2(config.r2!,"GET",release.objectKey));
  assert.throws(()=>presignReleaseRead(config.r2!,"GET","releases/2/erp-1.apk"));
  assert.throws(()=>presignReleaseRead(config.r2!,"GET","media/a.png"));
  assert.match(new URL(presignReleaseRead(config.r2!,"GET",release.objectKey)).pathname,/erp-release\/releases\/1\/erp-1\.apk$/);
});
test("tickets bind actor/session/grants, release bytes, version and short expiration",()=>{
  const checked=validateRelease(release,signer)!;
  const key="test-ticket-key",now=100,expires=400,ticket=releaseTicket(key,"scopeA",checked,expires);
  assert.ok(validTicket(key,"scopeA",checked,expires,ticket,now));
  assert.equal(validTicket(key,"scopeB",checked,expires,ticket,now),false);
  assert.equal(validTicket(key,"scopeA",{...checked,sha256:"e".repeat(64)},expires,ticket,now),false);
  assert.equal(validTicket(key,"scopeA",checked,expires,ticket,expires),false);
  assert.equal(validTicket(key,"scopeA",checked,expires+1,ticket,now),false);
  assert.equal(validTicket(key,"scopeA",checked,expires,"x",now),false);
});

// T2 deploy smoke regression: unsigned APK publishing is NOT a prerequisite for
// deploying the business API; the native release endpoints remain disabled.
test("Compute deployment has no mandatory Android release secret bindings before signed APK setup",()=>{
  const moduleCode=readFileSync(new URL("../deploy/module.ts",import.meta.url),"utf8");
  const serviceCode=readFileSync(new URL("../deploy/service.ts",import.meta.url),"utf8");
  const entryCode=readFileSync(new URL("../deploy/entry.ts",import.meta.url),"utf8");
  for(const variable of ["ERP_RELEASE_R2_ACCOUNT_ID","ERP_RELEASE_R2_BUCKET","ERP_RELEASE_R2_ACCESS_KEY_ID","ERP_RELEASE_R2_SECRET_ACCESS_KEY","ERP_ANDROID_CERT_SHA256","ERP_RELEASE_TICKET_SECRET"]){
    assert.equal(moduleCode.includes('envSecret("'+variable+'")'),false,variable);
    assert.equal(entryCode.includes(variable+': serviceInput.'),false,variable);
  }
  for(const name of ["releaseR2AccountId","releaseR2Bucket","releaseR2AccessKeyId","releaseR2SecretAccessKey","androidCertSha256","releaseTicketSecret"])
    assert.equal(serviceCode.includes('"'+name+'?"'),false,name);
  // All existing DB/identity/media bindings are left intact.
  assert.match(moduleCode,/envSecret\("ERP_POSTGRES_URL"\)/);
  assert.match(moduleCode,/envSecret\("ERP_R2_SECRET_ACCESS_KEY"\)/);
  assert.equal(releaseConfig({}),null);
});

test("T6-A v13 canary uses actual signed bytes; published updates remain available to non-owner users",()=>{
  const erpSigner="545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028";
  const active9={schema:1 as const,versionCode:9,versionName:"0.9.0",
    packageName:ERP_ANDROID_PACKAGE,signerSha256:erpSigner,
    sha256:"282af6cd980ee185fe58b291e431559e3ab7ca13e1e6fd215560138a71d9a317",
    size:66343582,objectKey:"releases/9/erp-9.apk",
    sourceSha:"ac65f22832d72579bdbe95c851091264c8cc2af2",
    releasedAt:"2026-11-29T11:20:36.819Z",notes:"APK 0.9.0"};
  assert.ok(validateRelease(active9,erpSigner));
  assert.strictEqual(selectOwnerAndroidUatRelease(active9,false),active9);
  assert.equal(selectOwnerAndroidUatRelease(null,true),null);
  for(const code of [1,8,13,14]){
    const current={...active9,versionCode:code};
    assert.strictEqual(selectOwnerAndroidUatRelease(current,true),current);
    assert.strictEqual(selectOwnerAndroidUatRelease(current,false),current);
  }
  for(const patch of [{signerSha256:"f".repeat(64)},{packageName:"other.app"}]){
    const wrong={...active9,...patch};
    assert.strictEqual(selectOwnerAndroidUatRelease(wrong,true),wrong);
  }
  const uat=selectOwnerAndroidUatRelease(active9,true)!;
  assert.equal(uat.versionCode,13);
  assert.equal(uat.versionName,"0.13.0");
  assert.equal(uat.objectKey,"releases/13/erp-13.apk");
  assert.equal(uat.size,66736822);
  assert.equal(uat.sha256,"0f049d1295d86c95dcd40c496f1b447180e839315e6b4b00044d31449acc4e23");
  assert.equal(uat.signerSha256,erpSigner);
  assert.equal(uat.sourceSha,"58a6ac077cc94c558e03ac6f057748124448445c");
  assert.ok(validateRelease(uat,erpSigner));
  const artifact=JSON.parse(readFileSync(new URL("../../docs/ANDROID_V13_ARTIFACT.json",import.meta.url),"utf8"));
  for(const field of ["versionCode","versionName","objectKey","size","sha256","signerSha256","sourceSha","releasedAt"] as const)
    assert.equal(uat[field],artifact[field],field);
  for(const code of [9,10,11,12]){
    const previous={...active9,versionCode:code};
    assert.strictEqual(selectOwnerAndroidUatRelease(previous,true),uat);
    assert.strictEqual(selectOwnerAndroidUatRelease(previous,false),previous);
  }
  // After protected promotion there is NO administrator-only barrier to v13.
  assert.strictEqual(selectOwnerAndroidUatRelease(uat,false),uat);
  assert.strictEqual(selectOwnerAndroidUatRelease(uat,true),uat);
  const ticket=releaseTicket("synthetic-ticket","staff-session",uat,400);
  assert.equal(validTicket("synthetic-ticket","staff-session",uat,400,ticket,100),true);
  assert.equal(validTicket("synthetic-ticket","other-session",uat,400,ticket,100),false);
  assert.equal(validTicket("synthetic-ticket","staff-session",active9,400,ticket,100),false);
  assert.equal(active9.versionCode,9,"canary never mutates global pointer");
});

test("v13 Worker regression executes in required backend CI against synthetic storage only",()=>{
  const file=fileURLToPath(new URL("../../apps/flutter/platform/test_android_v13_download.mjs",import.meta.url));
  const result=spawnSync(process.execPath,["--test",file],{encoding:"utf8",timeout:15000});
  assert.equal(result.status,0,result.stdout+result.stderr);
});
test("v13 Codespaces operator parses and denies CI, outside Codespaces and non-SHA requests before side effects",()=>{
  const file=fileURLToPath(new URL("../scripts/android-v13-codespaces-release.sh",import.meta.url));
  const syntax=spawnSync("bash",["-n",file],{encoding:"utf8",timeout:5000});
  assert.equal(syntax.status,0,syntax.stderr);
  for(const env of [
    {CODESPACES:"false",CODESPACE_NAME:"",GITHUB_ACTIONS:"false"},
    {CODESPACES:"true",CODESPACE_NAME:"synthetic-test",GITHUB_ACTIONS:"true"},
  ]){
    const result=spawnSync("bash",[file,"a".repeat(40)],{encoding:"utf8",timeout:5000,env:{...process.env,...env}});
    assert.equal(result.status,1);assert.match(result.stderr,/ERP_V13_STOP CODESPACES_ONLY/);
  }
  const invalid=spawnSync("bash",[file,"main"],{encoding:"utf8",timeout:5000,
    env:{...process.env,CODESPACES:"true",CODESPACE_NAME:"synthetic-test",GITHUB_ACTIONS:"false"}});
  assert.equal(invalid.status,1);assert.match(invalid.stderr,/EXACT_APPROVED_SHA_REQUIRED/);
});
