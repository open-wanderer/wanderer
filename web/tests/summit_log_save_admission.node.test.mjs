import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import test from "node:test";
import { fileURLToPath } from "node:url";

// Keep the standalone Node entry point, but run the same mounted Svelte and
// real Felte tests as the regular Vitest suite instead of extracting private
// variable declarations. The retry suite also exercises File identity, photo
// receipt replay and stale-create preservation through the mounted panel.
test("summit-log save admission, dismissal, completion and photo retry contracts", context => {
    const web = fileURLToPath(new URL("../", import.meta.url));
    const result = spawnSync(process.execPath, [
        "node_modules/vitest/vitest.mjs", "run", "--project", "browser", "--maxWorkers=2",
        "src/lib/components/summit_log/save_admission.browser.test.ts",
        "src/lib/components/summit_log/save_retry.browser.test.ts",
    ], { cwd: web, encoding: "utf8" });
    if (result.error) throw result.error;
    assert.equal(result.status, 0, [result.signal, result.stdout, result.stderr].filter(Boolean).join("\n"));
    if (result.stdout.trim()) context.diagnostic(result.stdout.trim());
});
