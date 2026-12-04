// The registry uses block mappings and sequences for Flatpak sources. Keep
// their parsing shared by the audit and rebuild selection.
import { dirname, isAbsolute, resolve, sep } from 'node:path';

function yamlScalar(raw) {
  const value = raw.trim();
  if (value.startsWith("'")) {
    const quoted = /^'((?:[^']|'')*)'(?:\s+#.*)?$/.exec(value);
    if (quoted) return quoted[1].replace(/''/g, "'");
  } else if (value.startsWith('"')) {
    const quoted = /^("(?:[^"\\]|\\.)*")(?:\s+#.*)?$/.exec(value);
    if (quoted) {
      try { return JSON.parse(quoted[1]); } catch { return quoted[1].slice(1, -1); }
    }
  }
  const plain = value.replace(/(^|\s+)#.*$/, '');
  return /^(?:~|null)$/.test(plain) ? '' : plain;
}

export function manifestName(descriptor) {
  let inBuild = false;
  for (const raw of descriptor.split('\n')) {
    if (!raw.trim() || raw.trimStart().startsWith('#')) continue;
    if (!/^\s/.test(raw)) inBuild = /^build:\s*(?:#.*)?$/.test(raw);
    if (!inBuild) continue;
    const field = /^\s+manifest:\s+(.+)$/.exec(raw);
    if (field) return yamlScalar(field[1]);
  }
  return '';
}

export function readManifestSources(text) {
  const sources = [];
  let blockIndent = -1;
  let itemIndent = -1;
  let keyIndent = -1;
  let source;
  for (const raw of text.split('\n')) {
    const line = raw.trim();
    if (!line || line.startsWith('#')) continue;
    const indent = raw.length - raw.trimStart().length;
    const item = /^-\s+/.exec(line);

    if (indent < blockIndent || (indent === blockIndent && !item)) {
      blockIndent = -1;
    }
    const header = /^sources:\s*(.*)$/.exec(item ? line.slice(item[0].length) : line);
    if (blockIndent === -1 && header && yamlScalar(header[1]) === '') {
      blockIndent = indent + (item?.[0].length ?? 0);
      itemIndent = -1;
      continue;
    }
    if (blockIndent === -1) continue;

    if (item && (itemIndent === -1 || indent === itemIndent)) {
      itemIndent = indent;
      keyIndent = indent + item[0].length;
      source = { type: '', keys: {} };
      sources.push(source);
    } else if (item || !source || indent !== keyIndent) {
      continue;
    }
    const entry = /^([\w-]+):(?:\s+(.*)|$)/.exec(item ? line.slice(item[0].length) : line);
    if (!entry) continue;
    const [, key, value = ''] = entry;
    source.keys[key] = yamlScalar(value);
    if (key === 'type') source.type = source.keys[key];
  }
  return sources;
}

export function sharedSources(manifest, sources, sharedDir) {
  const sharedRoot = resolve(sharedDir);
  return sources.flatMap(({ type, keys }) => {
    if (!keys.path || isAbsolute(keys.path)) return [];
    const path = resolve(dirname(manifest), keys.path);
    if (path.startsWith(sharedRoot + sep) || (path === sharedRoot && type === 'dir')) {
      return [{ path, directory: type === 'dir' }];
    }
    return [];
  });
}
