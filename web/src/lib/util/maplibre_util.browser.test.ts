import { Trail } from "#lib/models/trail.ts";
import { Popup } from "maplibre-gl";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, expect, it, vi } from "vitest";
import { createOverpassPopup, createPopupFromTrail } from "./maplibre_util";

vi.mock("$app/state", () => ({ page: { data: {} } }));
vi.mock("$app/env", () => ({ browser: false }));

beforeAll(() => {
    addMessages("en", { easy: "Easy", moderate: "Moderate", difficult: "Difficult" });
    init({ initialLocale: "en", fallbackLocale: "en" });
});
afterEach(() => vi.restoreAllMocks());

it.each([
    { difficulty: undefined, location: "", label: undefined },
    { difficulty: undefined, location: "Bern", label: undefined },
    { difficulty: "", location: "", label: undefined },
    { difficulty: "", location: "Bern", label: undefined },
    { difficulty: "easy", location: "", label: "Easy" },
    { difficulty: "moderate", location: "Bern", label: "Moderate" },
    { difficulty: "difficult", location: "Bern", label: "Difficult" },
])("shows only available popup details (difficulty '$difficulty', location '$location')", ({ difficulty, location, label }) => {
    const content = vi.spyOn(Popup.prototype, "setDOMContent");
    const trail = new Trail("Ridge", { id: "trail0000000001", location });
    trail.difficulty = difficulty as Trail["difficulty"]; // Also exercise PocketBase's empty string.
    trail.expand!.author = {
        username: "hiker", preferred_username: "hiker", iri: "", inbox: "",
        is_local: true, public_key: "", last_fetched: "",
    };
    createPopupFromTrail(trail);

    const node = content.mock.lastCall?.[0] as HTMLElement;
    expect(node.querySelector("h5 .fa-gauge")?.parentElement?.textContent).toBe(label);
    expect(node.querySelector("h5 .fa-location-dot")?.parentElement?.textContent).toBe(location || undefined);
    expect(node.querySelectorAll("h5")).toHaveLength(Number(Boolean(label)) + Number(Boolean(location)));
    expect(node.textContent).not.toContain("?");
});

it.each([
    { kind: "a JSON string", tags: JSON.stringify({ name: "Spring", natural: "spring" }) },
    { kind: "an object", tags: { name: "Spring", natural: "spring" } },
])("builds a POI popup when its tags are $kind", ({ tags }) => {
    const feature: GeoJSON.Feature = { type: "Feature", geometry: { type: "Point", coordinates: [7, 46] }, properties: { tags } };
    const node = createOverpassPopup(feature, [7, 46]);

    expect(node.querySelector("h1")?.textContent).toBe("Spring");
    expect(node.textContent).toContain("natural");
});
