import type { InstanceSettings, InstanceTexts } from "#lib/models/instance_settings.ts";

export const ANNOUNCEMENT_COOKIE = "dismissed_announcement";

/** The text in the visitor's language, else the untranslated one, else "". */
export function instanceText(
    instance: InstanceSettings | undefined,
    key: keyof InstanceTexts,
    locale: string | null | undefined,
): string {
    const language = locale?.split("-")[0].toLowerCase() ?? "";
    const translated: unknown = instance?.translations?.[language]?.[key];
    return (
        (typeof translated === "string" && translated.trim()) ||
        instance?.[key]?.trim() ||
        ""
    );
}

/** Empty without the untranslated text, so clearing that hides every language. */
export function announcementText(
    instance: InstanceSettings | undefined,
    locale: string | null | undefined,
): string {
    return instance?.announcement?.trim()
        ? instanceText(instance, "announcement", locale)
        : "";
}

/** Changes with the announcement, so a dismissed banner returns for new text. */
export function announcementId(instance: InstanceSettings | undefined): string {
    const texts = [
        instance?.announcement,
        ...Object.entries(instance?.translations ?? {}).map(
            ([language, t]) => language + t?.announcement,
        ),
    ].join("\n");
    let hash = 5381;
    for (let i = 0; i < texts.length; i++) {
        hash = (hash * 33) ^ texts.charCodeAt(i);
    }
    return (hash >>> 0).toString(36);
}
