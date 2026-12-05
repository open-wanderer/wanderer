import { get } from "svelte/store";
import { _ } from "svelte-i18n";

const mergeErrorCodes = new Set([
    "trail_merge_auth_required",
    "trail_merge_actor_not_found",
    "trail_merge_invalid_request",
    "trail_merge_unknown_suggest_mode",
    "trail_merge_missing_actor",
    "trail_merge_missing_trail_id",
    "trail_merge_same_source_target",
    "trail_merge_requires_multiple_trails",
    "trail_merge_missing_source_trail_id",
    "trail_merge_source_actor_mismatch",
    "trail_merge_source_not_found",
    "trail_merge_target_not_found",
    "trail_merge_not_allowed",
    "trail_merge_photo_transfer_failed",
]);

export function translateTrailMergeError(message: string): string {
    // PocketBase renders API messages as sentences, including a capital
    // letter and a trailing full stop. Resolve only known error codes.
    const code = message.trim().replace(/[.!]$/, "").toLowerCase();
    if (mergeErrorCodes.has(code)) {
        return get(_)(code);
    }

    return message;
}
