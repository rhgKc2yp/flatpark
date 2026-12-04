import { readFileSync, readdirSync } from 'node:fs';
import { join, resolve, sep } from 'node:path';
import { manifestName, readManifestSources, sharedSources } from './manifest-sources.mjs';

const [root, registry] = process.argv.slice(2);
const changed = new Set(readFileSync(0, 'utf8').split('\0').filter(Boolean)
  .map((path) => resolve(root, path)));

const shared = join(registry, '_shared');
for (const entry of readdirSync(registry, { withFileTypes: true })) {
  if (!entry.isDirectory() || entry.name === '_shared') continue;
  const dir = join(registry, entry.name);
  try {
    const name = manifestName(readFileSync(join(dir, 'flatpark.yml'), 'utf8'));
    if (!name) continue;
    const manifest = join(dir, name);
    const sources = readManifestSources(readFileSync(manifest, 'utf8'));
    if (sharedSources(manifest, sources, shared).some(({ path, directory }) =>
      changed.has(path) || (directory && [...changed].some((file) => file.startsWith(path + sep))))) {
      console.log(entry.name);
    }
  } catch (error) {
    // Missing descriptors and manifests are checked by the normal app audit.
    if (error.code !== 'ENOENT') throw error;
  }
}
