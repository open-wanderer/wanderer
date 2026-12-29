import type { Follow } from "#lib/models/follow.ts";
import type { Settings } from "#lib/models/settings.ts";
import type { Trail } from "#lib/models/trail.ts";
import { shuffled } from "#lib/util/array_util.ts";
import { nearbyOrigin, nearbyTrailsSource, type NearbyOrigin } from "#lib/util/geolocation_util.ts";
import { feed_people, type PersonSuggestion } from "./feed_store";
import { follows_create } from "./follow_store";
import { trails_nearby, trails_recommend } from "./trail_store";

export type Suggestion = PersonSuggestion & { follow?: Follow["status"] };

export type NearbyTrails = {
    trails: Trail[];
    origin: NearbyOrigin | null;
    /** True when no nearby trails were found and these are recommendations. */
    recommended: boolean;
};

const NEARBY_SHOWN = 3;
// The most liked nearby trails form the pool the shown ones are drawn from.
const NEARBY_POOL = 20;

/**
 * The home page's discovery sections. They are loaded once per page and kept
 * here, so that the sections can move or remount without loading again.
 */
export class HomeDiscovery {
    /** Null while loading. */
    people: Suggestion[] | null = $state(null);
    /** Null while loading. */
    nearby: NearbyTrails | null = $state(null);

    readonly nearbyEnabled: boolean;
    private readonly settings: Settings | null | undefined;
    private readonly actor: string;

    constructor(settings: Settings | null | undefined, actor: string) {
        this.settings = settings;
        this.actor = actor;
        this.nearbyEnabled = nearbyTrailsSource(settings) !== "off";
    }

    load() {
        feed_people().then(
            (people) => (this.people = people),
            (e) => {
                console.warn(e);
                this.people = [];
            },
        );
        if (this.nearbyEnabled) {
            this.loadNearby().then((nearby) => (this.nearby = nearby));
        }
    }

    private async loadNearby(): Promise<NearbyTrails> {
        let origin: NearbyOrigin | null = null;
        let trails: Trail[] = [];
        try {
            origin = await nearbyOrigin(this.settings);
            if (origin) {
                const pool = await trails_nearby(origin, NEARBY_POOL, undefined, this.actor || undefined);
                trails = shuffled(pool).slice(0, NEARBY_SHOWN);
            }
            if (trails.length === 0) {
                trails = (await trails_recommend(NEARBY_SHOWN)).slice(0, NEARBY_SHOWN);
                return { trails, origin, recommended: true };
            }
        } catch (e) {
            console.warn(e);
        }
        return { trails, origin, recommended: false };
    }

    async follow(person: Suggestion) {
        const follow = await follows_create(person.actor.id!);
        person.follow = follow.status;
    }
}
