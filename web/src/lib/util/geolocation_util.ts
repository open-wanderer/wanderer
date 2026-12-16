import type { NearbyTrailsSource, Settings } from "#lib/models/settings.ts";

export type GeoPoint = { lat: number; lon: number };

export type NearbyOrigin = GeoPoint & {
    /** The chosen place's name; absent for the device's own location. */
    name?: string;
};

export type LocationPermission = PermissionState | "unsupported";

/** The browser's geolocation permission, without asking for it. */
export async function locationPermission(): Promise<LocationPermission> {
    if (typeof navigator === "undefined" || !navigator.geolocation) {
        return "unsupported";
    }
    if (!navigator.permissions?.query) {
        // Without the Permissions API the state is unknown; treat it as not
        // yet granted so that nothing triggers a prompt on its own.
        return "prompt";
    }
    try {
        const status = await navigator.permissions.query({ name: "geolocation" });
        return status.state;
    } catch {
        return "prompt";
    }
}

/**
 * Reports the geolocation permission now and whenever the user changes it in
 * the browser. Returns a function that stops listening.
 */
export async function watchLocationPermission(
    callback: (permission: LocationPermission) => void,
): Promise<() => void> {
    let status: PermissionStatus | undefined;
    if (typeof navigator !== "undefined" && navigator.geolocation && navigator.permissions?.query) {
        try {
            status = await navigator.permissions.query({ name: "geolocation" });
        } catch {
            status = undefined;
        }
    }
    if (!status) {
        callback(await locationPermission());
        return () => {};
    }
    const current = status;
    const onChange = () => callback(current.state);
    callback(current.state);
    current.addEventListener("change", onChange);
    return () => current.removeEventListener("change", onChange);
}

/**
 * The device's approximate position. Asks for permission when it has not
 * been decided yet, so call it only in response to the user's own action or
 * once permission is granted.
 */
export function devicePosition(): Promise<GeoPoint> {
    return new Promise((resolve, reject) => {
        if (typeof navigator === "undefined" || !navigator.geolocation) {
            reject(new Error("geolocation is not supported"));
            return;
        }
        navigator.geolocation.getCurrentPosition(
            (position) => resolve({ lat: position.coords.latitude, lon: position.coords.longitude }),
            reject,
            { enableHighAccuracy: false, timeout: 10_000, maximumAge: 30 * 60_000 },
        );
    });
}

export function nearbyTrailsSource(settings: Settings | null | undefined): NearbyTrailsSource {
    return settings?.privacy?.nearby ?? "off";
}

/**
 * Where the home page looks for trails near the user. The device's location
 * is used only when permission was already granted, and the chosen place is
 * the fallback. Null when the setting is off or no location is available.
 */
export async function nearbyOrigin(settings: Settings | null | undefined): Promise<NearbyOrigin | null> {
    const source = nearbyTrailsSource(settings);
    if (source === "off") {
        return null;
    }
    if (source === "device" && (await locationPermission()) === "granted") {
        try {
            return await devicePosition();
        } catch {
            // Fall back to the chosen place below.
        }
    }
    const place = settings?.location;
    return place ? { lat: place.lat, lon: place.lon, name: place.name } : null;
}
