import { marked } from "marked";
import type { PageServerLoad } from "./$types";

async function about_md_show(f: typeof fetch): Promise<string> {
    try {
        const r = await f("/md/about.md");
        return r.ok ? await marked.parse(await r.text()) : "";
    } catch (e) {
        console.warn(e);
        return "";
    }
}

export const load: PageServerLoad = async ({ locals, fetch }) => {
    return { about: locals.user ? "" : await about_md_show(fetch) };
};
