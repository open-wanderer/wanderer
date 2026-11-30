import { existsSync } from 'node:fs';

const wasm = new URL('../../src/lib/util/print-profile/generated/print_profile_krilla.wasm', import.meta.url);
if (!existsSync(wasm)) {
  console.error(
    'Print profile WASM is missing. Install Rustup (https://rustup.rs/) if needed, ' +
    'then run `npm run build:print-profile-wasm` from web/.',
  );
  process.exitCode = 1;
}
