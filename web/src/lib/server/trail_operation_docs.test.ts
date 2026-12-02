import { expect, it } from "vitest";
import { generateSpec } from "../../../node_modules/sveltekit-openapi-generator/dist/generator.js";
import { openapiOptions } from "../../../openapi.config.js";
import { TrailCreateSchema, TrailUpdateSchema } from "#lib/models/api/trail_schema.ts";

const { outputPath, ...options } = openapiOptions("1.0.0");
const spec = generateSpec({ rootDir: process.cwd(), ...options, failOnErrors: true });

it("documents trail writes and the successful GPX upload status", () => {
    expect(spec.paths?.["/api/v1/trail/{id}"]?.post).toMatchObject({
        summary: "Update a trail",
        responses: { "200": { description: "Updated trail" } },
    });
    expect(spec.paths?.["/api/v1/trail/{id}"]?.delete).toMatchObject({
        summary: "Delete a trail",
        responses: { "200": { description: "Deleted trail" } },
    });
    const upload = spec.paths?.["/api/v1/trail/upload"]?.put;
    expect(upload?.responses?.["200"]).toMatchObject({
        content: { "application/json": { schema: { $ref: "#/components/schemas/Trail" } } },
    });
    expect(upload?.responses).not.toHaveProperty("201");
    expect(upload?.responses?.["400"]).toMatchObject({
        description: expect.stringMatching(/invalid difficulty/i),
    });
    const body = upload?.requestBody;
    if (!body || !("content" in body)) throw new Error("Missing upload request body");
    const schema = body.content["multipart/form-data"]?.schema;
    expect(schema).toMatchObject({
        required: ["file"],
        properties: {
            difficulty: {
                type: "string", enum: ["easy", "moderate", "difficult", ""],
                description: expect.stringMatching(/omit.*ungraded/i),
            },
        },
    });
});

it("matches required JSON update fields without requiring them on multipart routes", () => {
    type InputSchema = { $ref?: string; required?: string[]; allOf?: InputSchema[] };
    function requiredFields(schema: InputSchema): string[] {
        const referenced = schema.$ref
            ? spec.components?.schemas?.[schema.$ref.split("/").at(-1)!]
            : undefined;
        return [
            ...(schema.required ?? []),
            ...(referenced ? requiredFields(referenced) : []),
            ...(schema.allOf ?? []).flatMap(requiredFields),
        ];
    }
    function requestInput(path: string, contentType: string): InputSchema {
        const body = spec.paths?.[path]?.post?.requestBody;
        if (!body || !("content" in body)) throw new Error(`Missing request body for ${path}`);
        const schema = body.content[contentType]?.schema;
        if (!schema) throw new Error(`Missing ${contentType} schema for ${path}`);
        return schema;
    }

    const input = requestInput("/api/v1/trail/{id}", "application/json");
    const runtimeRequired = Object.entries(TrailUpdateSchema.shape)
        .filter(([, field]) => !field.isOptional())
        .map(([name]) => name);
    expect([...new Set(requiredFields(input))].sort()).toEqual(runtimeRequired.sort());

    for (const path of ["/api/v1/trail/{id}/file", "/api/v1/trail/form/{id}"]) {
        const multipartInput = requestInput(path, "multipart/form-data");
        expect(multipartInput).toEqual({ $ref: "#/components/schemas/TrailUpdateInput" });
        expect(requiredFields(multipartInput)).not.toContain("name");
    }
});

it.each([
    ["Trail", /empty string.*ungraded/i],
    ["TrailCreateInput", /ungraded.*JSON.*omitted/i],
    ["TrailUpdateInput", /multipart.*clear.*JSON.*does not clear/i],
])("documents blank difficulty in %s", (name, description) => {
    expect(spec.components?.schemas?.[name]).toMatchObject({
        properties: {
            difficulty: { type: "string", enum: ["easy", "moderate", "difficult", ""], description: expect.stringMatching(description) },
        },
    });
});

it("accepts blank difficulty in JSON but omits it from the PocketBase write", () => {
    const input = { name: "Ungraded trail", difficulty: "" };
    const created = TrailCreateSchema.parse({ ...input, author: "000000000000000", public: false, completed: false });
    const updated = TrailUpdateSchema.parse(input);
    expect(JSON.parse(JSON.stringify(created))).not.toHaveProperty("difficulty");
    expect(JSON.parse(JSON.stringify(updated))).toEqual({ name: input.name });
});
