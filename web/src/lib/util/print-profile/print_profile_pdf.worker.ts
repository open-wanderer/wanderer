import { PDFDocument } from "pdf-lib";
import krillaUrl from "./generated/print_profile_krilla.wasm?url";
import type { EmbedProfileReply, EmbedProfileRequest } from "./print_profile_pdf.ts";

const fontUrl = "/fonts/IBMPlexSans/IBMPlexSans-Regular.ttf";
const pointsPerMm = 72 / 25.4;

interface KrillaExports {
    memory: WebAssembly.Memory;
    input_ptr(slot: number, length: number): number;
    convert(): number;
    output_ptr(): number;
    output_len(): number;
}

async function fetchBytes(url: string) {
    const response = await fetch(url);
    if (!response.ok) throw new Error(`Could not load print profile asset (${response.status}): ${url}`);
    return new Uint8Array(await response.arrayBuffer());
}

async function loadRenderer() {
    const [result, font] = await Promise.all([
        fetchBytes(krillaUrl).then((bytes) => WebAssembly.instantiate(bytes)),
        fetchBytes(fontUrl),
    ]);
    return { wasm: result.instance.exports as unknown as KrillaExports, font };
}

let renderer: ReturnType<typeof loadRenderer> | undefined;

async function renderSvg(svg: string) {
    const { wasm, font } = await (renderer ??= loadRenderer().catch((error) => {
        renderer = undefined;
        throw error;
    }));
    [new TextEncoder().encode(svg), font].forEach((bytes, slot) => {
        const offset = wasm.input_ptr(slot, bytes.length);
        // Use a fresh memory view: each allocation and the conversion may grow memory.
        new Uint8Array(wasm.memory.buffer, offset, bytes.length).set(bytes);
    });
    const ok = wasm.convert();
    const output = new Uint8Array(wasm.memory.buffer, wasm.output_ptr(), wasm.output_len());
    if (!ok) throw new Error(new TextDecoder().decode(output));
    return output.slice();
}

self.onmessage = async ({ data: { basePdf, profile } }: MessageEvent<EmbedProfileRequest>) => {
    try {
        const profilePdf = await renderSvg(profile.svg);
        // Keep the jsPDF content intact. The public PDF-lib API appends the vector form above it.
        const doc = await PDFDocument.load(basePdf, { updateMetadata: false });
        const [form] = await doc.embedPdf(profilePdf, [0]);
        const page = doc.getPage(0);
        page.drawPage(form, {
            x: profile.leftMm * pointsPerMm,
            y: page.getHeight() - (profile.topMm + profile.heightMm) * pointsPerMm,
            width: profile.widthMm * pointsPerMm,
            height: profile.heightMm * pointsPerMm,
        });
        const bytes = await doc.save({ useObjectStreams: false, updateFieldAppearances: false });
        const pdf = bytes.buffer instanceof ArrayBuffer && bytes.byteOffset === 0 && bytes.length === bytes.buffer.byteLength
            ? bytes.buffer
            : new Uint8Array(bytes).buffer;
        self.postMessage({ pdf } satisfies EmbedProfileReply, { transfer: [pdf] });
    } catch (error) {
        if (error instanceof WebAssembly.RuntimeError) {
            // A trap can leave the Rust instance in a state that cannot be reused.
            renderer = undefined;
        }
        self.postMessage({ error: String(error) } satisfies EmbedProfileReply);
    }
};
