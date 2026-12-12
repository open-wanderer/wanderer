import { get } from "svelte/store";
import { _, addMessages, init, locale } from "svelte-i18n";
import { beforeAll, describe, expect, it } from "vitest";
import de from "#lib/i18n/locales/de.json";
import en from "#lib/i18n/locales/en.json";
import { APIError } from "#lib/util/api_util.ts";
import { gpxErrorMessage, isGpxRejection } from "./gpx_error";

function codeError(code: string, status = 400) {
  return new APIError(status, "Failed to measure.", {
    data: { gpx: { code, message: "rejected" } },
  });
}

describe("gpxErrorMessage", () => {
  it.each([
    ["validation_gpx_truncated", "error-gpx-truncated"],
    ["validation_gpx_malformed", "error-gpx-malformed"],
    ["validation_gpx_too_large", "error-gpx-too-large"],
    ["validation_gpx_too_complex", "error-gpx-too-complex"],
  ])("maps %s to %s", (code, key) => {
    expect(gpxErrorMessage(codeError(code), "error-reading-file")).toBe(key);
  });

  it("only counts the code under detail.data.gpx", () => {
    const withoutDataLevel = new APIError(400, "Failed to measure.", {
      gpx: { code: "validation_gpx_truncated" },
    });
    expect(gpxErrorMessage(withoutDataLevel, "error-reading-file")).toBe(
      "error-reading-file",
    );
  });

  it("maps a busy refusal to the busy message", () => {
    expect(gpxErrorMessage(new APIError(503, "server_busy"), "error-reading-file")).toBe(
      "error-server-busy",
    );
  });

  it("keeps the fallback for a 503 or 400 that is not the busy refusal", () => {
    for (const error of [
      new APIError(503, "Service Unavailable"),
      new APIError(400, "server_busy"),
    ]) {
      expect(gpxErrorMessage(error, "error-reading-file")).toBe("error-reading-file");
    }
  });

  it("keeps the fallback for every other failure", () => {
    for (const error of [
      codeError("validation_other"),
      codeError("validation_gpx_truncated", 500),
      codeError("validation_gpx_truncated", 503),
      new APIError(400, "Failed", undefined),
      new TypeError("Failed to fetch"),
      new Error("boom"),
      null,
      undefined,
    ]) {
      expect(gpxErrorMessage(error, "error-saving-trail")).toBe(
        "error-saving-trail",
      );
    }
  });
});

describe("gpx error messages in English", () => {
  beforeAll(() => {
    addMessages("en", en);
    init({ fallbackLocale: "en", initialLocale: "en" });
    locale.set("en");
  });

  it.each([
    ["error-gpx-truncated", "The GPX file is incomplete. Export it again and try once more."],
    ["error-gpx-malformed", "The GPX file could not be read."],
    ["error-gpx-too-large", "The GPX file is too large."],
    ["error-gpx-too-complex", "The GPX track is too complex to process."],
    ["error-server-busy", "The server is busy. Please try again in a moment."],
  ])("resolves %s", (key, text) => {
    expect(key in en).toBe(true);
    expect(get(_)(key)).toBe(text);
  });

  it("has the busy message in German", () => {
    expect(de["error-server-busy"]).toBe(
      "Der Server ist gerade ausgelastet. Bitte versuche es gleich noch einmal.",
    );
  });
});

describe("isGpxRejection", () => {
  it("is true for a validation_gpx code and for a body over the limit", () => {
    expect(isGpxRejection(codeError("validation_gpx_malformed"))).toBe(true);
    expect(isGpxRejection(new APIError(413, "request_body_too_large"))).toBe(true);
  });

  it("is false for failures that say nothing about the file", () => {
    expect(isGpxRejection(new APIError(503, "server_busy"))).toBe(false);
    expect(isGpxRejection(new APIError(500, "boom"))).toBe(false);
    expect(isGpxRejection(new APIError(400, "Bad", { data: { name: { code: "x" } } }))).toBe(false);
    expect(isGpxRejection(codeError("validation_gpx_malformed", 500))).toBe(false);
    expect(isGpxRejection(new TypeError("Failed to fetch"))).toBe(false);
  });
});
