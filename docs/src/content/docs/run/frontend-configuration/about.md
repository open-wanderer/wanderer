---
title: Edit the "About" section
description: How to edit the "About" section
---

Visitors who are not logged in see an _About_ section on the landing page of <span class="-tracking-[0.075em]">wanderer</span>. Use it to tell them about your instance.

1. Open the PocketBase dashboard, for example `http://localhost:8090/_/`, and log in as a superuser.
2. Open the `instance_settings` collection and edit the existing record.
3. Write your text in the `about` field and save.

The text appears the next time the landing page is loaded. No restart is needed.

You can use headings, lists, links, tables, images, bold and italic text. Colors, font sizes and alignment are not kept, so that the text stays readable in the light and dark theme. Visitors usually cannot reach your PocketBase dashboard, so insert images by a public URL instead of picking them from a collection.

The other landing page settings are described in [Landing page and footer](/run/frontend-configuration/instance-settings).

## Moving from `about.md`

:::caution
Overriding `about.md` is deprecated and will be removed in a future release.
:::

Earlier versions read the text from a Markdown file mounted at `/app/build/client/md/about.md`. <span class="-tracking-[0.075em]">wanderer</span> only uses that file while the `about` field is empty, and may show the default text instead of yours.

1. Copy your text into the `about` field. The editor does not convert Markdown, so apply the formatting there or paste the rendered text.
2. Remove the `about.md` line from the `volumes` section of the `web` service in your `docker-compose.yml`.
3. Run `docker compose up -d`.
