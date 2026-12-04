import { execFile } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { dirname, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { manifestName, readManifestSources, sharedSources } from './manifest-sources.mjs';

const [head] = process.argv.slice(2);
const root = fileURLToPath(new URL('..', import.meta.url));
const git = promisify(execFile);
const gitOptions = { cwd: root, maxBuffer: 32 * 1024 * 1024 };
const changed = new Set(readFileSync(0, 'utf8').split('\0').filter(Boolean)
  .map((path) => resolve(root, path)));
const shared = join(root, 'registry/_shared');

const { stdout: tree } = await git('git', ['ls-tree', '-r', '-z', '--end-of-options', head, '--', 'registry/'], gitOptions);
const descriptors = [];
const blobs = new Map();
const links = new Map();
for (const entry of tree.split('\0').filter(Boolean)) {
  const tab = entry.indexOf('\t');
  const [mode, type, oid] = entry.slice(0, tab).split(' ');
  if (type !== 'blob') continue;
  const path = resolve(root, entry.slice(tab + 1));
  blobs.set(path, oid);
  if (/^registry\/[^/]+\/flatpark\.yml$/.test(relative(root, path)) && dirname(path) !== shared) {
    descriptors.push(path);
  }
  if (mode === '120000' && path.startsWith(shared + sep)) links.set(path, oid);
}

// Retrieve the selected blobs in one Git call. Their byte counts delimit the
// contents, which can contain newlines or lack a final newline.
async function readBlobs(oids) {
  const ids = [...new Set(oids)];
  if (ids.length === 0) return new Map();
  const batch = git('git', ['cat-file', '--batch'], { ...gitOptions, encoding: 'buffer' });
  batch.child.stdin.end(ids.join('\n') + '\n');
  const { stdout } = await batch;
  const contents = new Map();
  let offset = 0;
  for (const id of ids) {
    const newline = stdout.indexOf(10, offset);
    const [oid, type, size] = stdout.toString('ascii', offset, newline).split(' ');
    if (oid !== id || type !== 'blob') throw new Error(`Cannot read Git blob ${id}`);
    const end = newline + 1 + Number(size);
    contents.set(id, stdout.toString('utf8', newline + 1, end));
    offset = end + 1;
  }
  return contents;
}

const metadata = await readBlobs([...descriptors.map((path) => blobs.get(path)), ...links.values()]);
const apps = [];
for (const descriptor of descriptors) {
  const dir = dirname(descriptor);
  const name = manifestName(metadata.get(blobs.get(descriptor)));
  const manifest = join(dir, name);
  if (name && blobs.has(manifest)) apps.push({ id: relative(join(root, 'registry'), dir), manifest });
}
const manifests = await readBlobs(apps.map(({ manifest }) => blobs.get(manifest)));

function sharedSourceChanged({ path, directory }) {
  const visited = new Set();
  while (path === shared || path.startsWith(shared + sep)) {
    if (changed.has(path) || (directory && [...changed].some((file) => file.startsWith(path + sep)))) return true;
    const parts = relative(shared, path).split(sep);
    let prefix = shared;
    let index = 0;
    for (; index < parts.length; index++) {
      prefix = join(prefix, parts[index]);
      if (changed.has(prefix)) return true;
      if (links.has(prefix)) break;
    }
    if (!links.has(prefix) || visited.has(prefix)) return false;
    visited.add(prefix);
    path = resolve(dirname(prefix), metadata.get(links.get(prefix)), ...parts.slice(index + 1));
  }
  return false;
}

for (const { id, manifest } of apps) {
  const sources = readManifestSources(manifests.get(blobs.get(manifest)));
  if (sharedSources(manifest, sources, shared).some(sharedSourceChanged)) console.log(id);
}
