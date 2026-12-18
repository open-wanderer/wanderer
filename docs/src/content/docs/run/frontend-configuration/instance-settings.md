---
title: Landing page and footer
description: How to set the instance name, welcome texts, announcement banner and footer links
---

You can adapt the landing page, the footer and an announcement banner to your <span class="-tracking-[0.075em]">wanderer</span> instance. The settings live in PocketBase and apply the next time a page is loaded. No restart is needed.

1. Open the PocketBase dashboard, for example `http://localhost:8090/_/`, and log in as a superuser.
2. Open the `instance_settings` collection.
3. Edit the existing record. There is only one, and it cannot be duplicated.

Every field is optional. An empty field keeps the default. Everything you enter is public, also on a private instance.

| Field | Description |
| ----- | ----------- |
| `name` | Name of your instance. It replaces "wanderer" in the welcome headline and your domain in the about heading. |
| `headline` | Replaces the whole welcome headline. |
| `intro` | Replaces the text below the headline. |
| `about` | Text of the _About_ section on the landing page. See [Edit the "About" section](/run/frontend-configuration/about). |
| `announcement` | Banner at the top of every page, for example for maintenance or events. See [Announcement](#announcement). |
| `imprint_url`, `privacy_url`, `terms_url`, `contact_url` | Links in the footer of every page. They must start with `https://`, `http://` or `mailto:`. |
| `hide_app_section` | Removes the mobile app section from the landing page. |
| `hide_hosting_note` | Removes the "Run your own" note from the landing page. |
| `translations` | Texts in other languages. See [Translations](#translations). |

## Announcement

The banner supports Markdown emphasis and links, for example `Maintenance on **Sunday**. [Details](https://example.org)`.

Visitors can dismiss the banner. It stays hidden in their browser until you change the text. To remove it for everyone, clear the field. This also hides its translations, so you can keep them for the next time.

## Translations

`headline`, `intro` and `announcement` can be translated. Use base locale codes such as `de`, `en` or `fr` as keys, not region-specific ones such as `de-CH`:

```json
{
  "de": {
    "headline": "Wandern im Allgäu",
    "intro": "Die Touren unseres Vereins.",
    "announcement": "Wartung am **Sonntag**."
  }
}
```

Visitors whose language has no translation see the text from the regular field.
