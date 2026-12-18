import type { InstanceSettings } from "#lib/models/instance_settings.ts";
import { connectedInstanceDomains } from "#lib/server/feed_timeline.ts";
import { marked } from "marked";
import type { PageServerLoad } from "./$types";

// about.md is deprecated in favor of the about field. It still supplies the
// default text and existing overrides while the field is empty.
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
    if (locals.user) {
        let connected = false;
        try {
            connected = (await connectedInstanceDomains(locals.pb)).length > 0;
        } catch (e) {
            console.warn("Failed to look up connected instances", e);
        }
        return { about: "", connected };
    }

    let about = "";
    try {
        const instance = await locals.pb
            .collection("instance_settings")
            .getOne<InstanceSettings>("instancesetting", {
                fields: "about",
                requestKey: null,
                signal: AbortSignal.timeout(3000),
            });
        about = instance.about?.trim() ?? "";
    } catch (e) {
        console.warn("Failed to load the about text", e);
    }
    return { about: about || (await about_md_show(fetch)), connected: false };
};
