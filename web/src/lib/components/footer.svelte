<script lang="ts">
    import type { InstanceSettings } from "#lib/models/instance_settings.ts";
    import LogoTextLightWithVersion from "./logo/logo_text_light_with_version.svelte";
    import { _ } from "svelte-i18n";

    interface Props {
        instance?: InstanceSettings;
    }

    let { instance }: Props = $props();

    const instanceLinks = $derived(
        [
            { label: "imprint", href: instance?.imprint_url },
            { label: "privacy-policy", href: instance?.privacy_url },
            { label: "terms-of-service", href: instance?.terms_url },
            { label: "contact", href: instance?.contact_url },
        ].filter((link) => link.href),
    );
</script>

<footer
    class="app-footer bg-footer-background text-white w-full grid grid-cols-2 md:grid-cols-3 lg:grid-cols-4 gap-y-8 gap-x-12 p-12 mt-12 rounded-t-3xl"
>
    <div class="col-span-2 md:col-span-1">
        <LogoTextLightWithVersion></LogoTextLightWithVersion>
    </div>
    <div>
        <h5 class="font-semibold">Resources</h5>
        <ul class="mt-4 text-sm">
            <li>
                <a href="https://wanderer.to/run/installation/quick/"
                    >{$_("documentation")}</a
                >
            </li>
            <li>
                <a href="https://wanderer.to/api-reference"
                    >{$_("api-documentation")}</a
                >
            </li>
            <li><a href="https://pocketbase.io/">PocketBase</a></li>
            <li><a href="https://www.meilisearch.com/">meilisearch</a></li>
        </ul>
    </div>
    <div>
        <h5 class="font-semibold">wanderer</h5>
        <ul class="mt-4 text-sm">
            <li>
                <a href="https://wanderer.to">{$_("about")}</a>
            </li>
            <li>
                <a href="https://wanderer.to/#features">{$_("features")}</a>
            </li>
            <li>
                <a href="https://wanderer.to/changelog/"
                    >{$_("changelog")}</a
                >
            </li>
            <li>
                <a href="https://github.com/open-wanderer/wanderer/blob/main/LICENSE"
                    >{$_("license")}</a
                >
            </li>
        </ul>
    </div>
    <div>
        <h5 class="font-semibold">Community</h5>
        <ul class="mt-4 text-sm">
            <li><a href="https://github.com/open-wanderer/wanderer">GitHub</a></li>
            <li>
                <a href="https://github.com/open-wanderer/wanderer/issues">Issues</a>
            </li>
            <li>
                <a href="https://github.com/open-wanderer/wanderer/pulls"
                    >{$_("contribute")}</a
                >
            </li>
        </ul>
    </div>
    {#if instanceLinks.length}
        <nav
            class="col-span-full border-t border-white/20 pt-6 text-sm"
            aria-label={$_("legal-and-contact")}
        >
            <ul class="instance-links flex flex-wrap gap-x-6 gap-y-2">
                {#each instanceLinks as link (link.label)}
                    <li><a href={link.href}>{$_(link.label)}</a></li>
                {/each}
            </ul>
        </nav>
    {/if}
</footer>

<style>
    footer ul:not(.instance-links) li:not(:last-child) {
        margin-bottom: 4px;
    }
</style>
