# T5-D — Production migration 0030 (Codespaces, operator only)

Target: `gustavjung24-ops/ERP` main, exact SHA approved by owner,
Prisma `erp-backend` project `proj_ud3b1s5yn03vh0zp9cbs2upa`,
**ERP-DB** `db_jg2bl98hzi1jm06lwo0i4rqx`. Do NOT use the `erp-demo` DB.

## Scope
- Baseline **0029** already installed and checksum matched, post state **0030**.
- Introduces 8 append-only delivery/COD tables and 18 T5-D triggers,
  TRIP fulfillment mode and canonical inventory RETURN/AR/payment guards.
- No direct SQL migration through Prisma connector, no automatic deploy/migrate.
- New branch/PR has to pass 7/7 CI + exact-head Codex before synchronization.

## Manual release order
1. Pull exact primary main in **primary** Codespaces, clean tracked tree,
   read-back remote/branch/SHA and the provider's current schema history.
   Untracked `backend/package-lock.json` and `backend/deploy/package-lock.json`
   are the only operator worktree exceptions.
2. Run **read-only preflight** from `/workspaces/ERP/backend`:
   `ERP_APPROVED_SHA="$(git rev-parse HEAD)" npm run db:migrate:t5d:codespaces -- --check`.
   The operator checks session identity, private forwarded process challenge,
   actual GitHub primary main SHA, 29 checksums and existing schema/data.
   It mints and revokes an ephemeral provider database credential; no schema writes.
3. **Separate exact owner approval** after plan and backup/rehearsal review.
   Approval must name ERP-DB, migration 0030 and release SHA.
4. To apply, operator requires protected environment
   `ERP_T5D_MIGRATION_APPROVAL=OWNER_APPROVED_T5D_0030_ERP_DB`,
   `ERP_TARGET_PROJECT_ID`, `ERP_TARGET_DATABASE_ID` and
   `ERP_APPROVED_SHA`, AWS S3 credentials/HTTPS endpoint, age recipient
   and actual recovery identity. **Do not paste values into chat.**
5. Set live backend in READ_ONLY/maintenance first, then run:
   `npm run db:migrate:t5d:codespaces -- --apply` in authenticated
   primary Codespaces. Migration script creates encrypted backup,
   uploads to durable private S3, reads back/hash-validates/decrypts,
   restores to isolated PostgreSQL 17 and rehearses *only* 0030;
   rechecks precommit source, applies after evidence and reconciles rows.
6. Deploy backend Compute manually in Codespaces only after DB migration
   (using the existing proven backend deployment workflow). Read back
   `/health/release`, `/health/ready`. Then manually deploy Vercel
   project `erp` Production **only**; verify exact SHA and real UAT.
7. Android APK/R2 publication requires its own signing, versioning, and
   OTA gates; do not advertise a new APK until independently verified.

CI fresh database/restore exercise is not a production backup.
Never expose passwords, keys, dump, receipts or PII; no auto rollback/restore.
