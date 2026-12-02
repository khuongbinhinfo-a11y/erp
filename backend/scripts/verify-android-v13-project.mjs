import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

// Prisma 8 platform CLI JSON output is a result envelope, optionally preceded
// by newline-delimited progress events. Older CLI output was a bare list.
function projectList(raw) {
  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch {
    const lines = raw.trim().split(/\r?\n/).filter(line => line.trim());
    let events;
    try {
      events = lines.map(line => JSON.parse(line));
    } catch {
      throw Error('INVALID_PROJECT_LIST_JSON');
    }
    if (events.length < 2 || events.some(event => !event || typeof event !== 'object' || Array.isArray(event)))
      throw Error('INVALID_PROJECT_LIST_EVENTS');
    const results = events.filter(event => event.kind === 'result');
    if (results.length !== 1 || events.at(-1) !== results[0] ||
        events.slice(0, -1).some(event => !['step-started', 'step-finished'].includes(event.kind)))
      throw Error('INVALID_PROJECT_LIST_EVENTS');
    parsed = results[0];
  }
  if (parsed && typeof parsed === 'object' && !Array.isArray(parsed) &&
      ('kind' in parsed || 'envelope' in parsed)) {
    if (parsed.kind !== 'result' || parsed.envelope?.ok !== true)
      throw Error('PRISMA_PROJECT_LIST_NOT_SUCCESSFUL');
    parsed = parsed.envelope.result;
  }
  // Platform list commands return { context, items, count } in envelope.result.
  // See prisma/prisma-cli/docs/product/output-conventions.md, "Shared Patterns".
  let rows;
  if (parsed && typeof parsed === 'object' && !Array.isArray(parsed) && Object.hasOwn(parsed, 'items')) {
    if (!Array.isArray(parsed.items) || !Number.isSafeInteger(parsed.count) ||
        parsed.count !== parsed.items.length || Object.hasOwn(parsed, 'projects') ||
        Object.hasOwn(parsed, 'data'))
      throw Error('INVALID_PROJECT_LIST');
    rows = parsed.items;
  } else {
    rows = Array.isArray(parsed) ? parsed : parsed?.projects ?? parsed?.data;
  }
  if (!Array.isArray(rows) || rows.some(row => !row || typeof row.name !== 'string' || typeof row.id !== 'string'))
    throw Error('INVALID_PROJECT_LIST');
  return rows;
}

export function verifyProject(raw) {
  const rows = projectList(raw);
  const targets = rows.filter(project => project.name === 'erp-backend');
  const ids = rows.filter(project => project.id === 'proj_ud3b1s5yn03vh0zp9cbs2upa');
  if (targets.length !== 1 || ids.length !== 1 || targets[0] !== ids[0])
    throw Error('ERP_BACKEND_PROJECT_NOT_VERIFIED');
}

// Only emit the verification marker, never raw CLI response or credentials.
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  verifyProject(readFileSync(process.argv[2], 'utf8'));
  console.log('ERP_V13_BACKEND_PROJECT_VERIFIED');
}
