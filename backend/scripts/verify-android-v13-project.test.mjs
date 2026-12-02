import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { verifyProject } from './verify-android-v13-project.mjs';

const target = { id: 'proj_ud3b1s5yn03vh0zp9cbs2upa', name: 'erp-backend' };
const other = { id: 'proj_pwslnwunjhej56sspu3q7wl2', name: 'erp-sales' };
const envelope = result => ({ kind: 'result', envelope: { ok: true, result } });
const json = JSON.stringify;
test('Prisma 8 single result envelope verifies exact project', () => {
  for (const result of [[other, target], { projects: [target] }, { data: [target] }])
    assert.doesNotThrow(() => verifyProject(json(envelope(result))));
});
test('Prisma 8 NDJSON progress and final successful result', () => {
  const output = [{ kind: 'step-started' }, { kind: 'step-finished' }, envelope([other, target])].map(json).join('\n');
  assert.doesNotThrow(() => verifyProject(output));
});
// Documented Prisma CLI list contract: result.context/items/count, not data/projects.
const platformList = items => ({ context: { workspace: 'fixture-workspace' }, items, count: items.length });
test('Prisma 8 documented project.list items/count envelope', () => {
  const result = envelope(platformList([{ ...other, status: null }, { ...target, status: 'active' }]));
  result.envelope.commandId = 'project.list';
  assert.doesNotThrow(() => verifyProject(json(result)));
  assert.doesNotThrow(() => verifyProject([{ kind: 'step-started' }, { kind: 'step-finished' }, result].map(json).join('\n')));
});
test('reject incomplete, ambiguous or malformed items lists', () => {
  for (const items of [[], [other], [target, { ...target, name: 'alias' }], [target, { ...target, id: other.id }]])
    assert.throws(() => verifyProject(json(envelope(platformList(items)))), /ERP_BACKEND_PROJECT_NOT_VERIFIED/);
  for (const result of [
    { ...platformList([target]), count: 2 },
    { items: [target] },
    { ...platformList([target]), count: '1' },
    { ...platformList([target]), data: [target] },
    { ...platformList([target]), projects: [target] },
    { ...platformList([target]), items: {} },
    platformList([{ id: target.id }]),
  ]) assert.throws(() => verifyProject(json(envelope(result))), /INVALID_PROJECT_LIST/);
});
test('legacy CLI shapes and strict project identity', () => {
  for (const result of [[target], { projects: [target] }, { data: [target] }])
    assert.doesNotThrow(() => verifyProject(json(result)));
  for (const result of [[], [other], [{ ...target, id: other.id }], [target, { ...target, id: other.id }], [target, target]])
    assert.throws(() => verifyProject(json(envelope(result))), /ERP_BACKEND_PROJECT_NOT_VERIFIED/);
});
test('reject duplicate approved ID under a different project name', () => {
  const alias = { ...target, name: 'unexpected-project' };
  for (const rows of [[target, alias], [alias, target], [alias, other]])
    assert.throws(() => verifyProject(json(envelope(rows))), /ERP_BACKEND_PROJECT_NOT_VERIFIED/);
});
test('invalid or failed CLI results never verify', () => {
  for (const output of [
    '', 'not JSON', json({}), json(envelope({})),
    json(envelope([null, target])),
    json({ kind: 'result', envelope: { ok: false, result: [target] } }),
    json({ kind: 'step-finished', envelope: { ok: true, result: [target] } }),
    [envelope([target]), envelope([other])].map(json).join('\n'),
    [envelope([target]), { kind: 'step-finished' }].map(json).join('\n'),
    [json({ kind: 'step-started' }), 'corrupted', json(envelope([target]))].join('\n'),
  ]) assert.throws(() => verifyProject(output));
});
test('operator entrypoint emits verification marker only on success', () => {
  const dir = mkdtempSync(join(tmpdir(), 'erp-v13-project-'));
  try {
    const file = join(dir, 'projects.json');
    const script = fileURLToPath(new URL('./verify-android-v13-project.mjs', import.meta.url));
    writeFileSync(file, json(envelope(platformList([target]))));
    let result = spawnSync(process.execPath, [script, file], { encoding: 'utf8' });
    assert.equal(result.status, 0);
    assert.equal(result.stdout.trim(), 'ERP_V13_BACKEND_PROJECT_VERIFIED');
    writeFileSync(file, json(envelope(platformList([other]))));
    result = spawnSync(process.execPath, [script, file], { encoding: 'utf8' });
    assert.notEqual(result.status, 0);
    assert.equal(result.stdout, '');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
