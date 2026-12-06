import { readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

export const root = process.env.OMNI_AUDIT_ROOT ?? fileURLToPath(new URL('../', import.meta.url));
export function* files(dir = '') {
  for (const entry of readdirSync(join(root, dir), { withFileTypes: true })) {
    if (entry.name === '.git' || (entry.isDirectory() && ['node_modules', '.build', '__pycache__', '.dev', 'Pods', 'build', 'DerivedData'].includes(entry.name))) continue;
    const path = dir ? `${dir}/${entry.name}` : entry.name;
    if (entry.isSymbolicLink()) throw new Error(`Refusing to traverse symbolic link: ${path}`);
    if (entry.isDirectory()) yield* files(path);
    else if (entry.isFile()) yield path;
  }
}
export function read(path) { return readFileSync(join(root, path)); }
