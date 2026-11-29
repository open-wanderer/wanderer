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
        const delimiter = '\nstream\n';
        const headerEnd = body.indexOf(delimiter);
        const header = body.slice(0, headerEnd);
        const start = headerEnd + delimiter.length;
        const storedBytes = Number(header.match(/\/Length (\d+)\b/)?.[1]);
        if (headerEnd < 0 || !Number.isFinite(storedBytes) || !body.startsWith('\nendstream', start + storedBytes)) {
            throw new Error(`Invalid jsPDF stream ${id}`);
        }
        const filter = header.match(/\/Filter \/(\w+)\b/)?.[1];
        const data = Buffer.from(body.slice(start, start + storedBytes), 'latin1');
        const content = (filter === 'FlateDecode' ? inflateSync(data) : data).toString('latin1');
        return { content, filter, storedBytes };
    };
    return {
        version: raw.match(/^%PDF-([\d.]+)/)?.[1],
        objects,
        get,
        reference,
        pageStreams: [...objects.values()].filter(body => /^<<\s*\/Type \/Page\b/.test(body))
            .map(page => ({ page, ...stream(reference(page, 'Contents')) })),
    };
}
