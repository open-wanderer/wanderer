import { describe, expect, it } from "vitest";
import GPX from "#lib/models/gpx/gpx.ts";
import { Trail } from "#lib/models/trail.ts";
import { Waypoint } from "#lib/models/waypoint.ts";
import { SummitLog } from "#lib/models/summit_log.ts";
import { copyTrailEditorValues, initialTrailFormValues, preserveExistingWaypointDistances, sameTrailEditorFields, snapshotTrailEditorFields } from "./trail_editor_util";

describe("initialTrailFormValues", () => {
    it.each([false, true])("preserves an existing trail's public value of %s", (isPublic) => {
        const saved = new Trail("Saved", { id: "trail0000000001", public: isPublic });

        const form = initialTrailFormValues(saved, { public: !isPublic, category: "" });

        expect(form.public).toBe(isPublic);
        expect(saved.public).toBe(isPublic);
    });

    it.each([false, true])("uses the privacy default of %s for a new trail", (isPublic) => {
        const trail = new Trail("New", { public: !isPublic });

        const form = initialTrailFormValues(trail, { public: isPublic, category: "" });

        expect(form.public).toBe(isPublic);
        expect(trail.public).toBe(!isPublic);
    });

    it.each([
        { category: "existing", fallback: "fallback", expected: "existing" },
        { category: undefined, fallback: "fallback", expected: "fallback" },
        { category: "", fallback: "fallback", expected: "fallback" },
        { category: undefined, fallback: "", expected: "" },
    ])("initializes category $category with fallback $fallback as $expected", ({ category, fallback, expected }) => {
        const trail = new Trail("Trail");
        trail.category = category;

        const form = initialTrailFormValues(trail, { public: false, category: fallback });

        expect(form.category).toBe(expected);
        expect(trail.category).toBe(category);
    });

    it.each([
        [undefined, ""],
        ["", ""],
        ["existing", "existing"],
    ])("normalizes subcategory %s to %s", (subcategory, expected) => {
        const trail = new Trail("Trail");
        trail.subcategory = subcategory;

        const form = initialTrailFormValues(trail, { public: false, category: "" });

        expect(form.subcategory).toBe(expected);
        expect(trail.subcategory).toBe(subcategory);
    });

    it.each([
        [undefined, undefined],
        ["", undefined],
        ["2026-11-23", "2026-11-23"],
        ["2026-11-23 14:30:00.000Z", "2026-11-23"],
        ["2026-11-23T23:30:00-08:00", "2026-11-23"],
    ])("normalizes completion date %s to %s", (completedAt, expected) => {
        const trail = new Trail("Trail", { completed_at: completedAt });

        const form = initialTrailFormValues(trail, { public: false, category: "" });

        expect(form.completed_at).toBe(expected);
        expect(trail.completed_at).toBe(completedAt);
    });

    it("isolates initial photo and waypoint arrays while preserving files and GPX methods", () => {
        const file = new File(["photo"], "photo.jpg");
        const waypoint = new Waypoint(47, 8);
        waypoint.photos = ["waypoint-photo"];
        waypoint._photos = [file];
        const saved = new Trail("Saved", {
            id: "trail0000000001",
            photos: ["first.jpg", "second.jpg"],
            waypoints: [waypoint],
        });
        saved.expand!.gpx = new GPX({});

        const form = initialTrailFormValues(saved, { public: false, category: "" });
        const formWaypoint = form.expand!.waypoints_via_trail![0];
        expect(formWaypoint).toBeInstanceOf(Waypoint);
        expect(formWaypoint._photos).not.toBe(waypoint._photos);
        expect(formWaypoint._photos![0]).toBe(file);

        form.photos!.splice(0, 1);
        formWaypoint.photos!.splice(0, 1);
        formWaypoint._photos!.splice(0, 1);
        form.expand!.waypoints_via_trail!.splice(0, 1);

        expect(form.photos).toEqual(["second.jpg"]);
        expect(saved.photos).toEqual(["first.jpg", "second.jpg"]);
        expect(saved.expand!.waypoints_via_trail).toEqual([waypoint]);
        expect(waypoint.photos).toEqual(["waypoint-photo"]);
        expect(waypoint._photos).toEqual([file]);
        expect(form.expand!.gpx).toBeInstanceOf(GPX);
        expect(form.expand!.gpx).not.toBe(saved.expand!.gpx);
        expect(typeof form.expand!.gpx!.getTotals).toBe("function");
    });
});

describe("copyTrailEditorValues", () => {
    it("isolates editable arrays while preserving files and GPX methods", () => {
        const file = new File(["photo"], "photo.jpg");
        const waypoint = new Waypoint(47, 8);
        waypoint.photos = ["waypoint-photo"];
        waypoint._photos = [file];
        const saved = new Trail("Saved", { photos: ["trail-photo"], waypoints: [waypoint] });
        saved.expand!.gpx = new GPX({});
        const form = copyTrailEditorValues(saved);

        form.photos!.splice(0, 1);
        form.expand!.waypoints_via_trail![0].photos!.splice(0, 1);
        form.expand!.waypoints_via_trail!.splice(0, 1);

        expect(saved.photos).toEqual(["trail-photo"]);
        expect(saved.expand!.waypoints_via_trail).toHaveLength(1);
        expect(waypoint.photos).toEqual(["waypoint-photo"]);
        expect(copyTrailEditorValues(waypoint)._photos![0]).toBe(file);
        expect(form.expand!.gpx).toBeInstanceOf(GPX);
        expect(form.expand!.gpx).not.toBe(saved.expand!.gpx);
        expect(typeof form.expand!.gpx!.getTotals).toBe("function");
    });
});

describe("trail editor save snapshot", () => {
    it("ignores Felte bookkeeping, map handles, and the top-level photo picker", () => {
        const cyclic: Record<string, unknown> = {};
        cyclic.inner = cyclic;
        const waypoint = Object.assign(new Waypoint(47, 8), { key: "felte-key", marker: cyclic });
        const draft = new Trail("Draft");
        draft.expand!.waypoints_via_trail = [waypoint as unknown as Waypoint];
        const initial = snapshotTrailEditorFields(draft);
        const twin = copyTrailEditorValues(draft);
        expect(twin.expand!.waypoints_via_trail![0].marker).toBe(cyclic);
        Object.assign(twin.expand!.waypoints_via_trail![0], { key: "new-key", marker: undefined, unused: undefined });
        twin.photos = ["picker item"];
        twin.thumbnail = 1;
        expect(sameTrailEditorFields(initial, snapshotTrailEditorFields(twin))).toBe(true);
    });

    it("detects privacy and an in-place waypoint edit in the actual draft", () => {
        const waypoint = new Waypoint(47, 8);
        const draft = new Trail("Draft", { public: false, waypoints: [waypoint] });
        const initial = snapshotTrailEditorFields(draft);
        draft.public = true;
        expect(sameTrailEditorFields(initial, snapshotTrailEditorFields(draft))).toBe(false);
        draft.public = false;
        waypoint.lat = 46;
        expect(sameTrailEditorFields(initial, snapshotTrailEditorFields(draft))).toBe(false);
    });

    it("detects child additions and a replacement File even with the same name and size", () => {
        const file = new File(["one"], "same.jpg");
        const child = new SummitLog("2026-12-01");
        child._photos = [file];
        const draft = new Trail("Draft");
        const empty = snapshotTrailEditorFields(draft);
        draft.expand!.summit_logs_via_trail!.push(child);
        const initial = snapshotTrailEditorFields(draft);
        expect(sameTrailEditorFields(empty, initial)).toBe(false);
        expect(sameTrailEditorFields(initial, snapshotTrailEditorFields(copyTrailEditorValues(draft)))).toBe(true);
        child._photos[0] = new File(["two"], file.name);
        expect(sameTrailEditorFields(initial, snapshotTrailEditorFields(draft))).toBe(false);
    });
});

describe("preserveExistingWaypointDistances", () => {
    it.each([650, undefined])("carries the live hint %s without replacing confirmed fields", (distance) => {
        const file = new File(["pending"], "pending.jpg");
        const acknowledged = Object.assign(new Waypoint(47, 8), {
            id: "existing", name: "Server name", distance_from_start: 100,
            photos: ["linked.jpg"], _photos: [file], _assetLinks: ["link-id"],
        });
        const live = Object.assign(new Waypoint(47, 8), {
            id: "existing", name: "Unsaved name", distance_from_start: distance,
            photos: ["older.jpg"], _photos: [],
        });
        const keptFiles = acknowledged._photos;
        const keptLinks = acknowledged._assetLinks;
        const keptPhotos = acknowledged.photos;

        preserveExistingWaypointDistances([acknowledged], [live], ["existing"]);

        expect(acknowledged).toMatchObject({ id: "existing", name: "Server name", distance_from_start: distance });
        expect(acknowledged.photos).toBe(keptPhotos);
        expect(acknowledged._photos).toBe(keptFiles);
        expect(acknowledged._photos?.[0]).toBe(file);
        expect(acknowledged._assetLinks).toBe(keptLinks);
    });

    it("ignores new, missing, ambiguous and moved matches", () => {
        const point = (id?: string, distance = 100, lat = 47) => ({ id, lat, lon: 8, distance_from_start: distance });
        const result = [point("new"), point("absentDraft"), point("duplicateSaved"), point("duplicateResult"),
            point("duplicateResult"), point("duplicateDraft"), point("moved"), point()];
        const live = [point("new", 200), point("duplicateSaved", 200), point("duplicateResult", 200),
            point("duplicateDraft", 200), point("duplicateDraft", 300), point("moved", 200, 48), point(undefined, 200)];
        const saved = ["absentDraft", "duplicateSaved", "duplicateSaved", "duplicateResult", "duplicateDraft", "moved", undefined];
        preserveExistingWaypointDistances(result, live, saved);
        expect(result.map((waypoint) => waypoint.distance_from_start)).toEqual(result.map(() => 100));
    });
});
