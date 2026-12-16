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
 * public trails each has. Only people with a public trail are suggested, and
 * accounts set to private are left out.
 */
export async function peopleSuggestions(pb: Client, viewerActor: string, limit = 3): Promise<PersonSuggestion[]> {
    // follows_via_followee.follower != me holds for every follow row, so it
    // also keeps people nobody follows.
    const candidates = await pb.collection(Collection.activitypub_actors).getList<Actor>(1, CANDIDATES, {
        filter: pb.filter(
            'is_local = true && actor_type = "person" && id != {:me} && trails_via_author.public ?= true' +
                " && follows_via_followee.follower != {:me}",
            { me: viewerActor },
        ),
        sort: "@random",
        fields: "id,user,preferred_username,username,domain,icon,iri,summary,follower_count",
        skipTotal: true,
        requestKey: null,
    });

    const users = candidates.items.map((actor) => actor.user).filter((id): id is string => !!id);
    if (users.length === 0) {
        return [];
    }

    // Only superusers may filter through @collection, so the account privacy
    // is read from the publicly listable users_anonymous view in a second step.
    const params = Object.fromEntries(users.map((id, i) => [`u${i}`, id]));
    const publicUsers = await pb.collection(Collection.users_anonymous).getFullList({
        filter: pb.filter(`private = false && (${users.map((_, i) => `id = {:u${i}}`).join(" || ")})`, params),
        fields: "id",
        requestKey: null,
    });
    const visible = new Set(publicUsers.map((u) => u.id));

    const picked = candidates.items.filter((actor) => actor.user && visible.has(actor.user)).slice(0, limit);
    return Promise.all(
        picked.map(async (actor) => {
            const trails = await pb.collection(Collection.trails).getList(1, 1, {
                filter: pb.filter("author = {:author} && public = true", { author: actor.id }),
                fields: "id",
                requestKey: null,
            });
            return { actor, publicTrails: trails.totalItems };
        }),
    );
}
