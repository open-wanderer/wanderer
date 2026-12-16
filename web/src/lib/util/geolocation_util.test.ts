import { afterEach, describe, expect, it, vi } from "vitest";
import type { Settings } from "#lib/models/settings.ts";
import { locationPermission, nearbyOrigin, watchLocationPermission } from "./geolocation_util";

const place = { name: "Innsbruck", lat: 47.26, lon: 11.39 };

function settings(nearby: "off" | "device" | "location" | undefined, location = place): Settings {
    return {
        privacy: { account: "public", trails: "public", lists: "public", nearby },
        location,
    } as Settings;
}

function stubBrowser(state: PermissionState) {
    const getCurrentPosition = vi.fn((ok: PositionCallback) =>
        ok({ coords: { latitude: 1, longitude: 2 } } as GeolocationPosition),
    );
    vi.stubGlobal("navigator", {
        geolocation: { getCurrentPosition },
        permissions: { query: vi.fn(async () => ({ state })) },
    });
    return getCurrentPosition;
}

afterEach(() => {
    vi.unstubAllGlobals();
});

describe("nearbyOrigin", () => {
    it("is null when the setting is off or missing", async () => {
        const locate = stubBrowser("granted");
        expect(await nearbyOrigin(settings("off"))).toBeNull();
        expect(await nearbyOrigin(settings(undefined))).toBeNull();
        expect(locate).not.toHaveBeenCalled();
    });

    it("uses the device when permission is granted", async () => {
        stubBrowser("granted");
        expect(await nearbyOrigin(settings("device"))).toEqual({ lat: 1, lon: 2 });
    });

    it("never asks for permission and falls back to the chosen place", async () => {
        for (const state of ["prompt", "denied"] as const) {
            const locate = stubBrowser(state);
            expect(await nearbyOrigin(settings("device"))).toEqual(place);
            expect(locate).not.toHaveBeenCalled();
        }
    });

    it("uses the chosen place without touching the device", async () => {
        const locate = stubBrowser("granted");
        expect(await nearbyOrigin(settings("location"))).toEqual(place);
        expect(locate).not.toHaveBeenCalled();
    });

    it("is null when nothing is available", async () => {
        stubBrowser("denied");
        expect(await nearbyOrigin(settings("device", null as never))).toBeNull();
    });

    it("falls back to the chosen place when the device cannot locate itself", async () => {
        const getCurrentPosition = vi.fn((_ok: PositionCallback, fail?: PositionErrorCallback | null) =>
            fail?.({ code: 3, message: "timeout" } as GeolocationPositionError),
        );
        vi.stubGlobal("navigator", {
            geolocation: { getCurrentPosition },
            permissions: { query: vi.fn(async () => ({ state: "granted" })) },
        });
        expect(await nearbyOrigin(settings("device"))).toEqual(place);
        expect(getCurrentPosition).toHaveBeenCalledOnce();
    });
});

describe("locationPermission", () => {
    it("is unsupported without geolocation", async () => {
        vi.stubGlobal("navigator", {});
        expect(await locationPermission()).toBe("unsupported");
    });

    it("treats a missing or failing Permissions API as not yet granted", async () => {
        vi.stubGlobal("navigator", { geolocation: { getCurrentPosition: vi.fn() } });
        expect(await locationPermission()).toBe("prompt");
        vi.stubGlobal("navigator", {
            geolocation: { getCurrentPosition: vi.fn() },
            permissions: { query: vi.fn(async () => { throw new TypeError("unsupported name"); }) },
        });
        expect(await locationPermission()).toBe("prompt");
    });
});

describe("watchLocationPermission", () => {
    it("reports the current state and later changes until stopped", async () => {
        const status = new EventTarget() as EventTarget & { state: PermissionState };
        status.state = "prompt";
        vi.stubGlobal("navigator", {
            geolocation: { getCurrentPosition: vi.fn() },
            permissions: { query: vi.fn(async () => status) },
        });
        const seen: string[] = [];
        const stop = await watchLocationPermission((state) => seen.push(state));
        status.state = "granted";
        status.dispatchEvent(new Event("change"));
        stop();
        status.state = "denied";
        status.dispatchEvent(new Event("change"));
        expect(seen).toEqual(["prompt", "granted"]);
    });

    it("reports once without the Permissions API", async () => {
        vi.stubGlobal("navigator", {});
        const seen: string[] = [];
        const stop = await watchLocationPermission((state) => seen.push(state));
        stop();
        expect(seen).toEqual(["unsupported"]);
    });
});
