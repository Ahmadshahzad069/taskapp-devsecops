// Build step for the static frontend: copies public/ to dist/ and stamps
// the release version so the UI can show which image is running.
import { cpSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';

const version = process.env.APP_VERSION || 'dev';

rmSync('dist', { recursive: true, force: true });
mkdirSync('dist', { recursive: true });
cpSync('public', 'dist', { recursive: true });
writeFileSync(
  'dist/version.json',
  `${JSON.stringify({ service: 'web', version, builtAt: new Date().toISOString() })}\n`,
);

console.log(`built web ${version} into dist/`);
