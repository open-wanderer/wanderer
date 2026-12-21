import { trailFromMeasurement } from "#lib/models/gpx_measurement.ts";
import type { Trail, TrailSearchResult } from "#lib/models/trail.ts";
import { measureGpx } from "#lib/server/gpx_measure.ts";
import { withParseSlot } from "#lib/server/parse_slot.ts";
import { categories_index } from "#lib/stores/category_store.ts";
import { searchLocationReverse } from "#lib/stores/search_store.ts";
import { trails_create } from "#lib/stores/trail_store.ts";
import { handleError } from "#lib/util/api_util.ts";
import { categoryForActivityType } from "#lib/util/category_util.ts";
import { fromUpload } from "#lib/util/gpx_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { MeilisearchApiError, type Meilisearch } from "meilisearch";
import { ClientResponseError } from "pocketbase";

/**
 * @swagger
 * /api/v1/trail/upload:
 *   put:
 *     summary: Upload a track file as trail
 *     description: Converts the uploaded file to GPX and has the server measure it without the elevation correction (distance, duration, start point, the file's own elevation gain and loss, bounding box and the file's waypoints). Duplicates are trails starting within 100 m whose distance differs by less than 50 m and, when the file carries elevation, whose gain and loss differ by less than 50 m, or, for a file with elevation, trails within the same start and distance whose gain and loss were updated with terrain data. Then creates the trail, which is indexed in search. A supplied grade is stored; difficulty is not inferred from the file. Saving the trail computes gain and loss from Valhalla elevation data for a file without elevation when the server has VALHALLA_URL set, with one Valhalla request per file. The category is taken from the track's GPX type when it matches a category's name, short name or translated name (ignoring case, accents, "_" and "-"), or else a common activity name for it such as cycling for Biking. The name is the name stored in the file, else the name field without its file extension, else trail followed by the upload time.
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
 *                 description: Used as the trail name when the file carries none; a file extension is dropped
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
 *         description: Bad Request - Invalid, empty or pointless file, a duplicate trail, or an invalid difficulty. A file the server rejects carries its validation_gpx_* code under detail.data.gpx.code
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

        const { gpxFile } = await withParseSlot(async () => {
            const { gpxData, gpxFile } = await fromUpload(data.get("file") as Blob)

            if (!gpxData.length) {
                throw new ClientResponseError({ status: 400, response: { message: "Empty file" } })
            }
            return { gpxFile };
        });

        const name = data.get("name");
        const measurement = await measureGpx(event, gpxFile, {
            collection: "trails",
            filename: typeof name === "string" && name.length ? name : undefined,
        });
        if (measurement.point_count === 0) {
            throw new ClientResponseError({ status: 400, response: { message: "No track points" } })
        }
        let trail = trailFromMeasurement(measurement);
        if (difficulty !== "") {
            trail.difficulty = difficulty;
        }

        const ignoreDuplicates = data.get("ignoreDuplicates") === "true"
        if (!ignoreDuplicates) {
            let duplicate: TrailSearchResult | null = null;
            try {
                duplicate = await findDuplicate(event.locals.msUnfiltered, trail, measurement.has_elevation)
            } catch (e: any) {
                throw new ClientResponseError({ status: 500, response: { message: "Error checking for duplicates" } })
            }
            if (duplicate !== null) {
                throw new ClientResponseError({ status: 400, response: { message: `Duplicate trail`, id: duplicate.id, name: duplicate.name, domain: `${duplicate.author_name}${duplicate.domain ? '@' + duplicate.domain : ''}` }, })
            }
        }

        // After the duplicate check, so rejected duplicates do not load the categories.
        const activityType = measurement.activity_type;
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

const DUPLICATE_FIELDS = ["id", "name", "author_name", "domain"];

async function findDuplicate(
    ms: Meilisearch,
    t1: Trail,
    hasElevation: boolean,
) {
    const distance = t1.distance ?? 0;
    const elevationGain = t1.elevation_gain ?? 0;
    const elevationLoss = t1.elevation_loss ?? 0;
    // Filter before limiting so any matching, tenant-visible trail suffices.
    // The 100 m radius follows Meilisearch's inclusive geo boundary; the
    // distance and elevation differences remain strictly less than 50 m.
    // A preview without elevation carries 0 gain/loss while the stored trail
    // carries terrain numbers, so only start point and distance are compared then.
    const locationFilter = [
        `_geoRadius(${t1.lat ?? 0}, ${t1.lon ?? 0}, 100)`,
        `distance > ${distance - 50} AND distance < ${distance + 50}`,
    ];
    const strict = await ms.index("trails").search<TrailSearchResult>("", {
        filter: [
            ...locationFilter,
            ...(hasElevation ? [
                `elevation_gain > ${elevationGain - 50} AND elevation_gain < ${elevationGain + 50}`,
                `elevation_loss > ${elevationLoss - 50} AND elevation_loss < ${elevationLoss + 50}`,
            ] : []),
        ],
        attributesToRetrieve: DUPLICATE_FIELDS,
        limit: 1,
    });
    if (strict.hits[0]) {
        return strict.hits[0];
    }
    if (!hasElevation) {
        return null;
    }

    // A trail corrected with terrain data no longer has the file's numbers, so it is matched
    // on start point and distance alone.
    try {
        const corrected = await ms.index("trails").search<TrailSearchResult>("", {
            filter: [...locationFilter, "elevation_dem = true"],
            attributesToRetrieve: DUPLICATE_FIELDS,
            limit: 1,
        });
        return corrected.hits[0] ?? null;
    } catch (e) {
        // An index whose settings do not list elevation_dem yet has no corrected trails.
        if (e instanceof MeilisearchApiError && e.cause?.code === "invalid_search_filter") {
            return null;
        }
        throw e;
    }
}
