import { inflateSync } from 'node:zlib';

// The unencrypted, classic objects/streams emitted by jsPDF in these tests.
// Use the declared stream length so binary image or Flate bytes stay intact.
export function readJsPdf(bytes: Buffer) {
    const raw = bytes.toString('latin1');
    const objects = new Map([...raw.matchAll(/^(\d+) 0 obj\n([\s\S]*?)\nendobj$/gm)]
        .map(([, id, body]) => [Number(id), body] as const));
    const get = (id: number) => {
        const body = objects.get(id);
        if (body === undefined) throw new Error(`Missing jsPDF object ${id}`);
        return body;
    };
    const reference = (dictionary: string, name: string) => {
        const match = dictionary.match(new RegExp(`/${name} (\\d+) 0 R\\b`));
        if (!match) throw new Error(`Missing /${name} reference`);
        return Number(match[1]);
    };
    const stream = (id: number) => {
        const body = get(id);
        const start = body.indexOf('\nstream\n') + '\nstream\n'.length;
        const header = body.slice(0, start);
        const length = Number(header.match(/\/Length (\d+)\b/)?.[1]);
        if (start < 8 || !Number.isFinite(length)) throw new Error(`Invalid jsPDF stream ${id}`);
        const data = Buffer.from(body.slice(start, start + length), 'latin1');
        return (header.includes('/FlateDecode') ? inflateSync(data) : data).toString('latin1');
    };
    return {
        version: raw.match(/^%PDF-([\d.]+)/)?.[1],
        objects,
        get,
        reference,
        pageStreams: [...objects.values()].filter(body => /^<<\s*\/Type \/Page\b/.test(body))
            .map(page => ({ page, content: stream(reference(page, 'Contents')) })),
    };
}
