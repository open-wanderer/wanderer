import GPX from "#lib/models/gpx/gpx.ts";
import type { Trail, TrailSearchResult } from "#lib/models/trail.ts";
import { categories_index } from "#lib/stores/category_store.ts";
import { searchLocationReverse } from "#lib/stores/search_store.ts";
import { trails_create } from "#lib/stores/trail_store.ts";
import { elevationFetch, withParseSlot } from "#lib/server/parse_slot.ts";
import { handleError } from "#lib/util/api_util.ts";
import { categoryForActivityType } from "#lib/util/category_util.ts";
import { fromUpload, gpx2trail } from "#lib/util/gpx_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import type { Meilisearch } from "meilisearch";
import { ClientResponseError } from "pocketbase";

/**
 * @swagger
 * /api/v1/trail/upload:
 *   put:
 *     summary: Upload and parse GPX file as trail
 *     description: Uploads a GPX file, extracts trail data, checks for duplicates, and indexes the new trail in search. A supplied grade is stored; difficulty is not inferred from the file. The category is taken from the track's GPX <type> when it matches a category's name, short name or translated name (ignoring case, "_" and "-").
 *     tags:
 *       - Trails
 *     requestBody:
 *       required: true
 *       content:
 *         multipart/form-data:
 *           schema:
 *             type: object
 *             required: [file]
 *             properties:
 *               file:
 *                 type: string
 *                 format: binary
 *               name:
 *                 type: string
 *               ignoreDuplicates:
 *                 type: boolean
 *               difficulty:
 *                 type: string
 *                 enum: [easy, moderate, difficult, '']
 *                 description: Optional single text field. Omit it or send an empty string for an ungraded trail.
 *     responses:
 *       200:
 *         description: Trail created from GPX
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/Trail'
 *       400:
 *         description: Bad Request - invalid or empty GPX file, invalid multipart body, duplicate trail, or invalid difficulty
 *       401:
 *         description: Unauthorized
 *       413:
 *         description: The file is too large to parse
 *       500:
 *         description: Internal Server Error
 *       503:
 *         description: Too many files are waiting to be parsed
 */
export async function PUT(event: RequestEvent) {
    if (!event.locals.user) {
        return Response.json({ message: "Unauthorized" }, { status: 401 });
    }

    try {
        const data = await event.request.formData().catch((e) => {
            // The request hook's 413 reaches this point as an HttpError.
            if (e instanceof TypeError) {
                console.error(e);
                throw new ClientResponseError({ status: 400, response: { message: "Invalid multipart body" } });
            }
            throw e;
        });

        const difficulties = data.getAll("difficulty");
        const [difficulty = ""] = difficulties;
        if (difficulties.length > 1 || (difficulty !== "" && difficulty !== "easy" && difficulty !== "moderate" && difficulty !== "difficult")) {
            throw new ClientResponseError({
                status: 400,
                response: { message: "Invalid difficulty: expected a single text value (easy, moderate, difficult, or empty)" },
            });
        }

        const { gpxFile, parseResult } = await withParseSlot(async () => {
            const { gpxData, gpxFile } = await fromUpload(data.get("file") as Blob)

            if (!gpxData.length) {
                throw new ClientResponseError({ status: 400, response: { message: "Empty file" } })
            }
            let parseResult: { trail: Trail, gpx: GPX };
            try {
                parseResult = await gpx2trail(gpxData, data.get("name") as string | undefined, true, elevationFetch(event.fetch));
            } catch (e: any) {
                console.error(e)
                throw new ClientResponseError({ status: 400, response: { message: "Invalid file" } })
            }
            if (!parseResult.gpx.hasPositions()) {
                throw new ClientResponseError({ status: 400, response: { message: "No track points" } })
            }
            return { gpxFile, parseResult };
        });
        let trail = parseResult.trail;
        if (difficulty !== "") {
            trail.difficulty = difficulty;
        }

        const ignoreDuplicates = data.get("ignoreDuplicates") === "true"
        if (!ignoreDuplicates) {
            let duplicate: TrailSearchResult | null = null;
            try {
                duplicate = await findDuplicate(event.locals.ms, trail)
            } catch (e: any) {
                throw new ClientResponseError({ status: 500, response: { message: "Error checking for duplicates" } })
            }
            if (duplicate !== null) {
                throw new ClientResponseError({ status: 400, response: { message: `Duplicate trail`, id: duplicate.id, name: duplicate.name, domain: `${duplicate.author_name}${duplicate.domain ? '@' + duplicate.domain : ''}` }, })
            }
        }

        // After the duplicate check, so rejected duplicates do not load the categories.
        const activityType = gpxActivityType(parseResult.gpx);
        if (activityType && !trail.category) {
            try {
                trail.category = categoryForActivityType(activityType, await categories_index(event.fetch))?.id;
            } catch (e: any) {
                // The trail is still worth saving without a category.
                console.warn("Could not load categories to match the GPX type", e);
            }
        }

        if (trail.lat && trail.lon) {
            try {
                const location = await searchLocationReverse(
                    trail.lat,
                    trail.lon,
                    {},
                    event.fetch,
                )
                trail.location ??= location;
            } catch (e: any) {
                console.warn("Reverse geocoding failed during upload", e);
            }
        }

        trail.public = event.locals.settings.privacy?.trails == "public"

        // const log = new SummitLog(trail.date as string, {
        //     distance: trail.distance,
        //     elevation_gain: trail.elevation_gain,
        //     elevation_loss: trail.elevation_loss,
        //     duration: trail.duration ? trail.duration * 60 : undefined,
        // })
        // log.expand!.gpx_data = gpxData;
        // const fileName = (data.get("name") as string | null)?.length ? data.get("name") as string : "file"
        // log._gpx = new File([gpxFile], fileName);

        // trail.expand!.summit_logs?.push(log);


        try {
            trail = await trails_create(trail, [], gpxFile, event.fetch, event.locals.user);
        } catch (e: any) {
            console.error(e)
            return handleError(e)
        }
        return Response.json(trail);

    } catch (e: any) {
        return handleError(e)
    }
}

// The first track type that is plain text. A <type> with attributes, a
// repeated <type> or one with child elements is parsed as an object or array:
// such a file is not valid GPX, so it just gets no category.
function gpxActivityType(gpx: GPX): string | undefined {
    for (const track of gpx.trk ?? []) {
        const type: unknown = track.type;
        if (typeof type === "string" && type.trim()) {
            return type;
        }
    }
    return undefined;
}

async function findDuplicate(ms: Meilisearch, t1: Trail) {
    const distance = t1.distance ?? 0;
    const elevationGain = t1.elevation_gain ?? 0;
    const elevationLoss = t1.elevation_loss ?? 0;
    // Filter before limiting so any matching, tenant-visible trail suffices.
    // The 100 m radius follows Meilisearch's inclusive geo boundary; the
    // distance and elevation differences remain strictly less than 50 m.
    const response = await ms.index("trails").search<TrailSearchResult>("", {
        filter: [
            `_geoRadius(${t1.lat ?? 0}, ${t1.lon ?? 0}, 100)`,
            `distance > ${distance - 50} AND distance < ${distance + 50}`,
            `elevation_gain > ${elevationGain - 50} AND elevation_gain < ${elevationGain + 50}`,
            `elevation_loss > ${elevationLoss - 50} AND elevation_loss < ${elevationLoss + 50}`,
        ],
        attributesToRetrieve: ["id", "name", "author_name", "domain"],
        limit: 1,
    });
    return response.hits[0] ?? null;
}
