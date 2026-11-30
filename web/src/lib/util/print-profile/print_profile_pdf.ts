export interface PrintProfilePlacement {
    svg: string;
    leftMm: number;
    topMm: number;
    widthMm: number;
    heightMm: number;
}

export interface EmbedProfileRequest {
    basePdf: ArrayBuffer;
    profile: PrintProfilePlacement;
}

export type EmbedProfileReply = { pdf: ArrayBuffer } | { error: string };

export function snapshotPrintProfile(svg: SVGSVGElement | undefined) {
    if (!svg?.isConnected) throw new Error("The print elevation profile SVG is not available");
    const { width, height } = svg.getBoundingClientRect();
    const aspectRatio = width / height;
    if (!Number.isFinite(aspectRatio) || aspectRatio <= 0) {
        throw new Error("Invalid print elevation profile dimensions");
    }
    return {
        svg: new XMLSerializer().serializeToString(svg),
        aspectRatio,
    };
}

/** One export at a time. Retain the compiled WASM only while this print page is mounted. */
export class PrintProfilePdf {
    private worker?: Worker;
    private pending?: { resolve: (pdf: ArrayBuffer) => void; reject: (error: Error) => void };

    embed(basePdf: ArrayBuffer, profile: PrintProfilePlacement): Promise<ArrayBuffer> {
        if (this.pending) throw new Error("A profile export is already in progress");
        if (!this.worker) {
            this.worker = new Worker(new URL("./print_profile_pdf.worker.ts", import.meta.url), { type: "module" });
            this.worker.onmessage = ({ data }: MessageEvent<EmbedProfileReply>) => {
                const pending = this.pending;
                this.pending = undefined;
                if ("error" in data) pending?.reject(new Error(data.error));
                else pending?.resolve(data.pdf);
            };
            this.worker.onerror = (event) => {
                event.preventDefault();
                this.dispose(new Error(event.message || "Could not start the profile PDF worker"));
            };
            this.worker.onmessageerror = () => this.dispose(new Error("Invalid profile PDF worker response"));
        }
        const worker = this.worker;
        return new Promise((resolve, reject) => {
            this.pending = { resolve, reject };
            try {
                worker.postMessage({ basePdf, profile } satisfies EmbedProfileRequest, [basePdf]);
            } catch (error) {
                this.pending = undefined;
                reject(error);
            }
        });
    }

    dispose(error = new Error("Profile PDF export cancelled")) {
        this.worker?.terminate();
        this.worker = undefined;
        this.pending?.reject(error);
        this.pending = undefined;
    }
}

export function downloadPrintPdf(pdf: ArrayBuffer, name: string) {
    const url = URL.createObjectURL(new Blob([pdf], { type: "application/pdf" }));
    const link = document.createElement("a");
    link.href = url;
    link.download = name;
    document.body.appendChild(link);
    link.click();
    link.remove();
    // Keep the blob alive until the browser has accepted the download.
    setTimeout(() => URL.revokeObjectURL(url), 40000);
}
