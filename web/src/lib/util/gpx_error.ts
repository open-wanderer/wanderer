import { APIError } from "#lib/util/api_util.ts";

/**
 * Maps the server's GPX refusal codes (validation_gpx_*, from
 * db/services/gpxmeasure FieldError) and its busy refusal (server_busy, from
 * the Go preview and from the SvelteKit parse slot) to an i18n key. Anything
 * else keeps the caller's fallback key.
 */
export function gpxErrorMessage(error: unknown, fallback: string): string {
  if (
    error instanceof APIError &&
    error.status === 503 &&
    error.message === "server_busy"
  ) {
    return "error-server-busy";
  }

  if (error instanceof APIError && error.status === 400) {
    const data = record(record(error.detail)?.data);
    const gpx = record(data?.gpx);

    switch (gpx?.code) {
      case "validation_gpx_truncated":
        return "error-gpx-truncated";
      case "validation_gpx_malformed":
        return "error-gpx-malformed";
      case "validation_gpx_too_large":
        return "error-gpx-too-large";
      case "validation_gpx_too_complex":
        return "error-gpx-too-complex";
    }
  }

  return fallback;
}

/**
 * Reports whether the server refused the file itself: a validation_gpx_* code
 * or a body over the size limit. Any other failure (busy, offline, a 5xx) says
 * nothing about the file.
 */
export function isGpxRejection(error: unknown): boolean {
  if (!(error instanceof APIError)) {
    return false;
  }
  if (error.status === 413) {
    return true;
  }
  const code = record(record(record(error.detail)?.data)?.gpx)?.code;
  return (
    error.status === 400 &&
    typeof code === "string" &&
    code.startsWith("validation_gpx_")
  );
}

function record(value: unknown): Record<string, unknown> | undefined {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;
}
