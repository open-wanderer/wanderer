import type { Actor } from "#lib/models/activitypub/actor.ts";
import { Collection } from "#lib/util/api_util.ts";
import type Client from "pocketbase";

export type PersonSuggestion = {
    actor: Actor;
    publicTrails: number;
};

const CANDIDATES = 30;

/**
 * People on this instance the viewer does not follow yet, with the number of
 * public trails each has. Only people with public trails the viewer can see
 * are suggested, which leaves out empty accounts and blocked authors.
 */
export async function peopleSuggestions(pb: Client, viewerActor: string, limit = 3): Promise<PersonSuggestion[]> {
    const follows = await pb.collection(Collection.follows).getFullList({
        filter: pb.filter("follower = {:me}", { me: viewerActor }),
        fields: "followee",
        requestKey: null,
    });
    const excluded = new Set([viewerActor, ...follows.map((f) => f.followee as string)]);

    const candidates = await pb.collection(Collection.activitypub_actors).getList<Actor>(1, CANDIDATES, {
        filter: 'is_local = true && actor_type = "person"',
        sort: "@random",
        fields: "id,preferred_username,username,domain,icon,iri,summary,follower_count",
        requestKey: null,
    });

    const suggestions: PersonSuggestion[] = [];
    for (const actor of candidates.items) {
        if (suggestions.length >= limit) {
            break;
        }
        if (excluded.has(actor.id!)) {
            continue;
        }
        const trails = await pb.collection(Collection.trails).getList(1, 1, {
            filter: pb.filter("author = {:author} && public = true", { author: actor.id }),
            fields: "id",
            requestKey: null,
        });
        if (trails.totalItems > 0) {
            suggestions.push({ actor, publicTrails: trails.totalItems });
        }
    }
    return suggestions;
}
