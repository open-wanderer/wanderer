import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, it } from "vitest";
import { componentFunctions } from "../../../tests/component_script_test_util.ts";

const nonInstanceScripts = [
    ["module script", '<script module>function selected() { return "module"; }</script>'],
    ["comment", '<!-- <script>function selected() { return "comment"; }</script> -->'],
] as const;
const instanceScript = '<script lang="ts">function selected(): string { return "instance"; }</script>';

function loadFixture(source: string) {
    const dir = mkdtempSync(join(tmpdir(), "component-script-test-"));
    try {
        const file = join(dir, "fixture.svelte");
        writeFileSync(file, source);
        return componentFunctions<{ selected: () => string | number }>(file, ["selected"], {});
    } finally {
        rmSync(dir, { recursive: true, force: true });
    }
}

it.each(nonInstanceScripts)("selects the TypeScript instance script after a %s", (_kind, prefix) => {
    expect(loadFixture(`${prefix}\n${instanceScript}`).selected()).toBe("instance");
});

it.each(nonInstanceScripts)("reports a missing instance script when there is only a %s", (_kind, source) => {
    expect(() => loadFixture(source)).toThrow("Component instance script not found");
});

it("extracts the instance script from a source with a leading UTF-8 BOM", () => {
    const source = '\uFEFF<script lang="ts">const selected = (): number => 42</script>';
    expect(loadFixture(source).selected()).toBe(42);
});
