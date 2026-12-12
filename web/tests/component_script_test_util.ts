import fs from "node:fs";
import { parse } from "svelte/compiler";
import ts from "typescript";

// Run functions from trusted local component sources with small doubles for their UI dependencies.
export function componentFunctions<T>(path: string | URL, names: string[], context: Record<string, unknown>): T {
    const source = fs.readFileSync(path, "utf8");
    const content = parse(source, { modern: true }).instance?.content;
    if (!content) throw new Error("Component instance script not found");
    // ESTree's Program type does not declare the compiler's source offsets.
    if (!("start" in content) || typeof content.start !== "number" ||
        !("end" in content) || typeof content.end !== "number") {
        throw new Error("Component instance script source range not found");
    }
    // Svelte strips a leading BOM before reporting offsets.
    const bomOffset = source.startsWith("\uFEFF") ? 1 : 0;
    const script = source.slice(content.start + bomOffset, content.end + bomOffset);
    if (!script) throw new Error("Component instance script is empty");
    const parsed = ts.createSourceFile("component.ts", script, ts.ScriptTarget.Latest, true);
    const functions = parsed.statements.filter((statement) =>
        (ts.isFunctionDeclaration(statement) && !!statement.name && names.includes(statement.name.text)) ||
        (ts.isVariableStatement(statement) && statement.declarationList.declarations.some((declaration) =>
            (ts.isIdentifier(declaration.name) && names.includes(declaration.name.text)) ||
            (ts.isObjectBindingPattern(declaration.name) && declaration.name.elements.some((element) =>
                ts.isIdentifier(element.name) && names.includes(element.name.text))))),
    );
    if (functions.length !== names.length) throw new Error("Component function not found");
    const compiled = ts.transpileModule(functions.map((declaration) => declaration.getText(parsed)).join("\n"), {
        compilerOptions: { target: ts.ScriptTarget.ESNext },
    }).outputText;
    return new Function(...Object.keys(context), `${compiled}\nreturn { ${names.join(", ")} };`)(...Object.values(context)) as T;
}
