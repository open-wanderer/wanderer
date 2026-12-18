import { describe, expect, it } from "vitest";
import { trailFromMeasurement, type GpxMeasurement } from "./gpx_measurement";

function measurement(overrides: Partial<GpxMeasurement> = {}): GpxMeasurement {
  return {
    name: "Morning Walk",
    description: "Along the river",
    date: "2024-05-01",
    lat: 47.1,
    lon: 11.2,
    distance: 1234.5,
    duration: 600,
    elevation_gain: 80,
    elevation_loss: 40,
    min_lat: 47.0,
    max_lat: 47.3,
    min_lon: 11.0,
    max_lon: 11.4,
    bounding_box_diagonal: 30000,
    point_count: 120,
    has_elevation: true,
    elevation_source: "file",
    waypoints: [],
    ...overrides,
  };
}

describe("trailFromMeasurement", () => {
  it("maps the measured fields onto the trail", () => {
    const trail = trailFromMeasurement(measurement());

    expect(trail.name).toBe("Morning Walk");
    expect(trail.description).toBe("Along the river");
    expect(trail.date).toBe("2024-05-01");
    expect(trail.lat).toBe(47.1);
    expect(trail.lon).toBe(11.2);
    expect(trail.distance).toBe(1234.5);
    expect(trail.duration).toBe(600);
    expect(trail.elevation_gain).toBe(80);
    expect(trail.elevation_loss).toBe(40);
    expect(trail.min_lat).toBe(47.0);
    expect(trail.max_lat).toBe(47.3);
    expect(trail.min_lon).toBe(11.0);
    expect(trail.max_lon).toBe(11.4);
  });

  it("falls back to a timestamped name for an unnamed file", () => {
    expect(trailFromMeasurement(measurement({ name: "" })).name).toMatch(/^trail-\d{4}-/);
  });

  it("leaves an empty date and an empty description undefined", () => {
    const trail = trailFromMeasurement(measurement({ date: "", description: "" }));

    expect(trail.date).toBeUndefined();
    expect(trail.description).toBeUndefined();
  });

  it("leaves the start and the bounding box undefined for a file without points", () => {
    const trail = trailFromMeasurement(measurement({ point_count: 0, lat: 0, lon: 0, min_lat: 0, max_lat: 0, min_lon: 0, max_lon: 0 }));

    expect(trail.lat).toBeUndefined();
    expect(trail.lon).toBeUndefined();
    expect(trail.min_lat).toBeUndefined();
    expect(trail.max_lat).toBeUndefined();
    expect(trail.min_lon).toBeUndefined();
    expect(trail.max_lon).toBeUndefined();
  });

  it("turns waypoints into Waypoint objects with ids, text and a known icon", () => {
    const trail = trailFromMeasurement(measurement({
      waypoints: [
        { lat: 47.1, lon: 11.2, name: "Hut", description: "Open in summer", icon: "mountain" },
        { lat: 47.2, lon: 11.3, name: "Spring", description: "", icon: "not-an-icon" },
      ],
    }));
    const [hut, spring] = trail.expand!.waypoints_via_trail!;

    expect(trail.expand!.waypoints_via_trail).toHaveLength(2);
    expect(hut.id).toHaveLength(15);
    expect(hut.lat).toBe(47.1);
    expect(hut.lon).toBe(11.2);
    expect(hut.name).toBe("Hut");
    expect(hut.description).toBe("Open in summer");
    expect(hut.icon).toBe("mountain");
    expect(spring.id).toHaveLength(15);
    expect(spring.id).not.toBe(hut.id);
    expect(spring.description).toBeUndefined();
    expect(spring.icon).toBe("circle");
  });
});
