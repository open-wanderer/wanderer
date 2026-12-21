<script lang="ts">
    import { refreshAll } from "$app/navigation";
    import { page } from "$app/state";
    import MetaTags from "#lib/components/base/meta_tags.svelte";
    import "#lib/components/home/feed_theme.css";
    import SideRow, { thumbURL } from "#lib/components/home/side_row.svelte";
    import SideSection from "#lib/components/home/side_section.svelte";
    import ProfileShareModal from "#lib/components/profile/profile_share_modal.svelte";
    import type { List } from "#lib/models/list.ts";
    import { follows_create, follows_delete } from "#lib/stores/follow_store.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import { _, locale } from "svelte-i18n";

    let { data, children } = $props();

    let profileShareModal: ProfileShareModal | undefined = $state();

    let followLoading: boolean = $state(false);

    let base = $derived(`/profile/${page.params.handle}`);
    let tabs = $derived([
        { label: $_("timeline"), href: base },
        { label: $_("trail", { values: { n: 2 } }), href: `${base}/trails` },
        { label: $_("list", { values: { n: 2 } }), href: `${base}/lists` },
        { label: $_("statistics"), href: `${base}/stats` },
    ]);

    let avatar = $derived(
        data.profile.icon ||
            `https://api.dicebear.com/7.x/initials/svg?seed=${data.profile.preferredUsername}&backgroundType=gradientLinear`,
    );

    let joined = $derived(
        data.profile.createdAt
            ? new Date(data.profile.createdAt as string).toLocaleDateString($locale ?? undefined, {
                  month: "long",
                  year: "numeric",
                  timeZone: "UTC",
              })
            : "",
    );

    let lists = $derived(data.lists as List[]);

    async function follow() {
        if (!$currentUser) {
            return;
        }
        followLoading = true;
        try {
            if (data.follow) {
                await follows_delete(data.follow);
            } else {
                await follows_create(data.profile.id);
            }
            await refreshAll();
        } finally {
            followLoading = false;
        }
    }
</script>

<MetaTags
    title={`${data.profile.username ?? $_("profile")} | wanderer`}
    openGraph={{
        title: data.profile.username,
        description: data.profile.bio,
        url: `${page.url.origin}/profile/@${data.profile.preferredUsername}`,
        type: "profile",
        profile: {
            username: data.profile.preferredUsername,
        },
        images: [{ url: avatar }],
    }}
/>

<div class="profile feed-theme">
    <aside class="profile-side">
        <div class="profile-identity">
            <img class="profile-avatar" src={avatar} alt="" />
            <div class="profile-identity-text">
                <h1 class="profile-name">{data.profile.username ?? "?"}</h1>
                <p class="profile-handle">{data.profile.acct}</p>
            </div>
        </div>
        {#if joined}
            <p class="profile-joined">{$_("joined")} {joined}</p>
        {/if}

        {#if data.profile.error}
            <p class="profile-warning" role="status">
                <i class="fa fa-triangle-exclamation" aria-hidden="true"></i>
                {$_("profile-remote-cached", { values: { handle: data.profile.acct } })}
            </p>
        {/if}

        <dl class="profile-counts">
            <a
                href="/profile/{data.profile.acct}/users/followers"
                aria-current={page.url.pathname.endsWith("/users/followers") ? "page" : undefined}
            >
                <dt>{$_("followers")}</dt>
                <dd>{data.profile.followers}</dd>
            </a>
            <a
                href="/profile/{data.profile.acct}/users/following"
                aria-current={page.url.pathname.endsWith("/users/following") ? "page" : undefined}
            >
                <dt>{$_("following")}</dt>
                <dd>{data.profile.following}</dd>
            </a>
        </dl>

        {#if data.isOwnProfile}
            <div class="profile-actions">
                <button class="feed-btn" type="button" onclick={() => profileShareModal?.openModal()}>
                    <i class="fa fa-share-nodes" aria-hidden="true"></i>{$_("share-profile")}
                </button>
                <a class="feed-btn" href="/settings/profile">
                    <i class="fa fa-gear" aria-hidden="true"></i>{$_("settings")}
                </a>
            </div>
        {:else if $currentUser}
            <div class="profile-actions">
                <button
                    class="feed-btn"
                    class:primary={!data.follow}
                    type="button"
                    disabled={followLoading}
                    aria-busy={followLoading}
                    onclick={follow}
                >
                    {#if data.follow}
                        <i class="fa fa-check" aria-hidden="true"></i>{data.follow.status == "accepted"
                            ? $_("following")
                            : $_("follow-request-pending")}
                    {:else}
                        {$_("follow")}
                    {/if}
                </button>
            </div>
        {/if}

        <SideSection id="profile-about" title={$_("about")}>
            {#if data.profile.bio?.length}
                <div class="profile-bio">{@html sanitizeHTML(data.profile.bio)}</div>
            {:else if data.isOwnProfile}
                <a class="side-link" href="/settings/profile">{$_("add-bio")}</a>
            {:else}
                <p class="side-note">
                    {$_("empty-bio", { values: { username: data.profile.preferredUsername } })}
                </p>
            {/if}
        </SideSection>

        <SideSection id="profile-lists" title={$_("list", { values: { n: 2 } })}>
            {#if lists.length}
                <ul class="side-list">
                    {#each lists as list (list.id)}
                        <li>
                            <SideRow
                                href="/lists/{page.params.handle}/{list.id}"
                                title={list.name}
                                meta="{list.trails?.length ?? 0} {$_('trail', { values: { n: list.trails?.length ?? 0 } })}"
                                image={thumbURL({ collectionId: "lists", id: list.id }, list.avatar)}
                                placeholder={{ icon: "fa-list-ul" }}
                            ></SideRow>
                        </li>
                    {/each}
                </ul>
                <a class="side-link" href="{base}/lists">{$_("show-all")}</a>
            {:else if data.isOwnProfile}
                <a class="side-link" href="/lists/edit/new">{$_("new-list")}</a>
            {:else}
                <p class="side-note">
                    {$_("empty-lists", { values: { username: data.profile.preferredUsername } })}
                </p>
            {/if}
        </SideSection>
    </aside>

    <div class="profile-main">
        <nav class="feed-tabs profile-tabs" aria-label={$_("profile")}>
            {#each tabs as tab (tab.href)}
                <a href={tab.href} aria-current={page.url.pathname === tab.href ? "page" : undefined}>{tab.label}</a>
            {/each}
        </nav>
        {@render children?.()}
    </div>
</div>

{#if data.isOwnProfile}
    <ProfileShareModal bind:this={profileShareModal}></ProfileShareModal>
{/if}

<style>
    /* On narrow screens the profile comes before the page content. */
    .profile {
        width: min(80rem, 100% - 1.5rem);
        margin-inline: auto;
        padding: 2.5rem 0 4rem;
        display: grid;
        grid-template-columns: minmax(0, 1fr);
        grid-template-areas: "side" "main";
        gap: 2.5rem;
        color: var(--home-text);
    }

    .profile-side {
        grid-area: side;
        display: grid;
        grid-template-columns: minmax(0, 1fr);
        gap: 1.5rem;
        align-content: start;
        min-width: 0;
    }

    .profile-main {
        grid-area: main;
        min-width: 0;
    }

    @media (min-width: 640px) {
        .profile {
            width: min(80rem, 100% - 3rem);
        }
    }

    @media (min-width: 1024px) {
        .profile {
            grid-template-columns: minmax(0, 1fr) 18.75rem;
            grid-template-areas: "main side";
            gap: 4.5rem;
        }

        .profile-side {
            position: sticky;
            top: 7.5rem;
            align-self: start;
        }
    }

    .profile-identity {
        display: flex;
        align-items: center;
        gap: 1rem;
    }

    .profile-identity-text {
        min-width: 0;
    }

    .profile-avatar {
        flex: none;
        width: 4rem;
        height: 4rem;
        border-radius: 9999px;
        object-fit: cover;
        background: var(--home-band);
    }

    .profile-name {
        font-size: 1.5rem;
        font-weight: 700;
        letter-spacing: -0.02em;
        line-height: 1.15;
        overflow-wrap: anywhere;
    }

    .profile-handle,
    .profile-joined {
        color: var(--home-fog);
        font-size: 0.875rem;
        overflow-wrap: anywhere;
    }

    .profile-handle {
        margin-top: 0.25rem;
    }

    .profile-joined {
        margin-top: -0.75rem;
    }

    .profile-warning {
        display: flex;
        gap: 0.5rem;
        align-items: baseline;
        padding: 0.625rem 0.75rem;
        border: 1px solid var(--home-line);
        border-radius: 0.5rem;
        font-size: 0.8125rem;
        color: var(--home-fog);
    }

    .profile-counts {
        display: flex;
        gap: 1.5rem;
        font-variant-numeric: tabular-nums;
    }

    .profile-counts a {
        display: flex;
        flex-direction: column-reverse;
        color: var(--home-text);
    }

    .profile-counts dd {
        font-size: 1.125rem;
        font-weight: 600;
        line-height: 1.2;
    }

    .profile-counts dt {
        font-size: 0.75rem;
        color: var(--home-fog);
    }

    .profile-counts a:hover dt,
    .profile-counts a[aria-current="page"] dt {
        color: var(--home-text);
        text-decoration: underline;
        text-underline-offset: 0.2em;
    }

    .profile-counts a:focus-visible {
        outline: 2px solid var(--home-text);
        outline-offset: 2px;
        border-radius: 0.25rem;
    }

    .profile-actions {
        display: flex;
        flex-wrap: wrap;
        gap: 0.5rem;
    }

    .profile-actions > :global(*) {
        flex: 1 1 8rem;
    }

    .profile-bio {
        font-size: 0.875rem;
        line-height: 1.6;
        overflow-wrap: anywhere;
    }

    .profile-bio :global(p + p) {
        margin-top: 0.5rem;
    }

    .profile-bio :global(a) {
        text-decoration: underline;
        text-underline-offset: 0.2em;
    }

    .profile-tabs {
        margin-bottom: 1.5rem;
    }
</style>
