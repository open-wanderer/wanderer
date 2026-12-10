import { loadTrailWithBlock } from "#lib/util/trail_block_load.ts";
import type { Load } from "@sveltejs/kit";

export const load: Load = (event) => loadTrailWithBlock(event);
