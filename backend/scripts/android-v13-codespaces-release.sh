#!/usr/bin/env bash
# Backend metadata compatibility only. Never migrate SQL or activate latest.json.
set +x
set -euo pipefail
umask 077
fail() { printf 'ERP_V13_STOP %s\n' "$1" >&2; exit 1; }
[[ "${CODESPACES:-}" == true && -n "${CODESPACE_NAME:-}" && "${GITHUB_ACTIONS:-}" != true ]] || fail CODESPACES_ONLY
approved="${1:-}"
[[ "$approved" =~ ^[a-f0-9]{40}$ ]] || fail EXACT_APPROVED_SHA_REQUIRED
root="$(git rev-parse --show-toplevel)"
cd "$root"
[[ "$(git branch --show-current)" == main ]] || fail MAIN_BRANCH_REQUIRED
origin="$(git remote get-url origin)"
case "$origin" in
 https://github.com/gustavjung24-ops/ERP|https://github.com/gustavjung24-ops/ERP.git|git@github.com:gustavjung24-ops/ERP.git) ;;
 *) fail WRONG_REPOSITORY ;;
esac
test "$(git rev-parse HEAD)" = "$approved" || fail LOCAL_SHA_MISMATCH
git diff --quiet && git diff --cached --quiet || fail TRACKED_CHANGES
# Do not silently run a stale or superseded primary release.
git fetch --quiet origin main
test "$(git rev-parse origin/main)" = "$approved" || fail REMOTE_MAIN_CHANGED
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
node --input-type=module > "$scratch/identity" <<'NODE'
import {readFileSync} from 'node:fs';
const d=JSON.parse(readFileSync('docs/ANDROID_V13_ARTIFACT.json','utf8'));
if(d.versionCode!==13||d.versionName!=='0.13.0'||d.objectKey!=='releases/13/erp-13.apk'||
   d.packageName!=='vn.erpdistribution.erp_distribution'||
   d.sourceSha!=='58a6ac077cc94c558e03ac6f057748124448445c'||
   d.sha256!=='0f049d1295d86c95dcd40c496f1b447180e839315e6b4b00044d31449acc4e23'||
   d.signerSha256!=='545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028'||
   d.size!==66736822)throw Error('INVALID_V13_IDENTITY');
console.log(d.sha256);console.log(d.size);console.log(d.signerSha256);
NODE
mapfile -t identity < "$scratch/identity"
hash="${identity[0]}"; size="${identity[1]}"; signer="${identity[2]}"
api=https://gh30k50bvsc0o9298w9leivf.sin.prisma.build
apk=https://erp-android-download.gustavjung24.workers.dev/releases/13/erp-13.apk
curl --fail --silent --show-error --max-time 30 --head "$apk" > "$scratch/head"
node --input-type=module - "$scratch/head" "$hash" "$size" "$signer" <<'NODE'
import {readFileSync} from 'node:fs';
const [file,hash,size,signer]=process.argv.slice(2);
const raw=readFileSync(file,'utf8');
const h=new Map(raw.split(/\r?\n/).filter(x=>x.includes(':')).map(x=>{
 const at=x.indexOf(':');return [x.slice(0,at).toLowerCase(),x.slice(at+1).trim()];}));
if(!/^HTTP\/\S+ 200\b/m.test(raw)||h.get('content-length')!==size||
   h.get('x-erp-sha256')!==hash||h.get('x-erp-signer-sha256')!==signer)throw Error('V13_WORKER_IDENTITY_MISMATCH');
NODE
start=$((size - 16))
[[ "$start" -ge 0 ]] || fail APK_TOO_SMALL
status="$(curl --silent --show-error --max-time 30 -H "Range: bytes=$start-" -D "$scratch/range-head" -o "$scratch/range" -w '%{http_code}' "$apk")"
[[ "$status" == 206 ]] || fail WORKER_RANGE_STATUS
[[ "$(wc -c < "$scratch/range" | tr -d ' ')" == 16 ]] || fail WORKER_RANGE_LENGTH
tr -d '\r' < "$scratch/range-head" | grep -Fxiq "content-range: bytes $start-$((size - 1))/$size" || fail WORKER_CONTENT_RANGE
printf 'ERP_V13_WORKER_IDENTITY_AND_RANGE_PASS\n'
cd "$root/backend/deploy"
npx --no-install prisma project list --json > "$scratch/projects"
node --input-type=module - "$scratch/projects" <<'NODE'
import {readFileSync} from 'node:fs';
const d=JSON.parse(readFileSync(process.argv[2],'utf8'));
const rows=Array.isArray(d)?d:d.projects??d.data??[];
if(!Array.isArray(rows))throw Error('INVALID_PROJECT_LIST');
const targets=rows.filter(p=>p.name==='erp-backend');
if(targets.length!==1||targets[0].id!=='proj_ud3b1s5yn03vh0zp9cbs2upa')throw Error('ERP_BACKEND_PROJECT_NOT_VERIFIED');
console.log('ERP_V13_BACKEND_PROJECT_VERIFIED');
NODE
curl --fail --silent --show-error --max-time 30 "$api/health/live" > "$scratch/live"
curl --fail --silent --show-error --max-time 30 "$api/health/ready" > "$scratch/ready"
curl --fail --silent --show-error --max-time 30 "$api/health/release" > "$scratch/before"
node --input-type=module - "$scratch/live" "$scratch/ready" "$scratch/before" "$approved" <<'NODE'
import {readFileSync} from 'node:fs';
const [live,ready,before,sha]=process.argv.slice(2);
const read=p=>JSON.parse(readFileSync(p,'utf8'));
if(read(live).maintenance!==false||read(ready).status!=='ready')throw Error('BACKEND_NOT_READY');
if(!['77797accfee668d42f9e36ecbc60d55cbd47cfd9',sha].includes(read(before).releaseSha))throw Error('UNEXPECTED_RUNNING_BACKEND_SHA');
NODE
before="$(node --input-type=module - "$scratch/before" <<'NODE'
import {readFileSync} from 'node:fs';console.log(JSON.parse(readFileSync(process.argv[2],'utf8')).releaseSha);
NODE
)"
if [[ "$before" != "$approved" ]]; then
 cd "$root/backend"
 npm run typecheck
 npm run build:compute
 set +e
 (cd deploy && npx --no-install prisma deploy --entry ./module.ts --environment production)
 deploy_rc=$?
 set -e
 printf 'ERP_V13_DEPLOY_COMMAND_EXIT=%s\n' "$deploy_rc"
 # A failed/timeout command may have committed. Read runtime before any retry.
fi
curl --fail --silent --show-error --max-time 30 "$api/health/release" > "$scratch/after"
curl --fail --silent --show-error --max-time 30 "$api/health/ready" > "$scratch/ready-after"
node --input-type=module - "$scratch/after" "$scratch/ready-after" "$approved" <<'NODE'
import {readFileSync} from 'node:fs';
const [file,ready,sha]=process.argv.slice(2);
const r=JSON.parse(readFileSync(file,'utf8')),h=JSON.parse(readFileSync(ready,'utf8'));
if(r.releaseSha!==sha||h.status!=='ready')throw Error('READBACK_NOT_MATCHED_DO_NOT_BLINDLY_REDEPLOY');
console.log('ERP_V13_BACKEND_READY '+sha);
NODE
printf 'ERP_V13_CODESPACES_COMPLETE_NO_MIGRATION_NO_LATEST_CHANGE\n'
