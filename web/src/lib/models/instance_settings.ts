export interface InstanceTexts {
    headline?: string;
    intro?: string;
    announcement?: string;
}

/** Instance-wide texts and links, set by the administrator in PocketBase. */
export interface InstanceSettings extends InstanceTexts {
    name?: string;
    /** HTML. Loaded only on the landing page, see routes/+page.server.ts. */
    about?: string;
    imprint_url?: string;
    privacy_url?: string;
    terms_url?: string;
    contact_url?: string;
    hide_app_section?: boolean;
    hide_hosting_note?: boolean;
    translations?: Record<string, InstanceTexts> | null;
}
