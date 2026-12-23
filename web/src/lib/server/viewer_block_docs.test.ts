import { expect, it } from "vitest";
import { generateSpec } from "../../../node_modules/sveltekit-openapi-generator/dist/generator.js";
import { openapiOptions } from "../../../openapi.config.js";

const { outputPath, ...options } = openapiOptions("1.0.0");
const spec = generateSpec({ rootDir: process.cwd(), ...options, failOnErrors: true });

type Schema = {
    required?: string[];
    properties?: Record<string, { $ref?: string; allOf?: { $ref?: string }[]; description?: string }>;
};

function schema(name: string): Schema {
    const found = spec.components?.schemas?.[name] as Schema | undefined;
    if (!found) throw new Error(`Missing schema ${name}`);
    return found;
}

it("documents the viewer's block", () => {
    const block = schema("ViewerBlock");
    expect(block.required).toEqual(expect.arrayContaining(["id", "created"]));
    expect(Object.keys(block.properties ?? {})).toEqual(expect.arrayContaining(["id", "created"]));
});

it.each(["Trail", "List", "SummitLog", "Comment"])(
    "%s has an optional viewer_block that references ViewerBlock",
    (name) => {
        const record = schema(name);
        const property = record.properties?.viewer_block;
        expect(property).toBeDefined();
        const refs = [property?.$ref, ...(property?.allOf ?? []).map((part) => part.$ref)];
        expect(refs).toContain("#/components/schemas/ViewerBlock");
        expect(record.required ?? []).not.toContain("viewer_block");
    },
);

it("describes the field as visible to the blocker only and never null", () => {
    const description = JSON.stringify(spec.components?.schemas?.Trail);
    expect(description).toMatch(/blocked the author/i);
    expect(description).toMatch(/never null/i);
});

it("documents the closed answer of a blocked remote profile", () => {
    for (const path of ["trails", "lists", "feed", "stats"]) {
        const route = spec.paths?.[`/api/v1/profile/{handle}/${path}`];
        const operation = JSON.stringify(route?.get ?? route?.post);
        expect(operation).toMatch(/remote profile the viewer blocked/i);
        expect(operation).toMatch(/show_blocked/);
    }
    expect(JSON.stringify(spec.paths?.["/api/v1/profile/{handle}"]?.get)).toMatch(/viewer_block/);
});
