<script lang="ts">
    import { afterNavigate } from "$app/navigation";
    import { page } from "$app/state";
    import type { DropdownItem } from "#lib/components/base/dropdown.svelte";
    import ProfileBlockActions from "#lib/components/profile/profile_block_actions.svelte";
    import ProfileShareModal from "#lib/components/profile/profile_share_modal.svelte";
    import SuspendedNotice from "#lib/components/suspended_notice.svelte";
    import { provideProfileReveal } from "#lib/util/profile_blocked.ts";
    import { _ } from "svelte-i18n";
    import MetaTags from "#lib/components/base/meta_tags.svelte";

    let { data, children } = $props();

    let profileShareModal: ProfileShareModal | undefined = $state();

    // Whether the current tab shows the blocked user's content. It only lives
    // for this visit: a navigation resets it and nothing is stored.
    let revealed = $state(false);
    provideProfileReveal((value) => (revealed = value));
    afterNavigate(() => {
        revealed = false;
    });
    $effect(() => {
        if (!data.block) revealed = false;
    });

    const showDetails = $derived(!data.block || revealed);

    const profileLinks: DropdownItem[] = $derived([
        {
            text: $_("profile"),
            value: `/profile/${page.params.handle}`,
            icon: "user",
        },
        {
            text: $_("trail", { values: { n: 2 } }),
            value: `/profile/${page.params.handle}/trails`,
            icon: "route",
        },
        {
            text: $_("statistics"),
            value: `/profile/${page.params.handle}/stats`,
            icon: "chart-pie",
        },
    ]);

    let activeIndex = $derived(
        profileLinks.findIndex((l) => l.value === page.url.pathname),
    );
</script>

{#if data.profile.suspended}
    <MetaTags title={`${$_("account-suspended")} | wanderer`} />
    <div class="max-w-6xl mx-4 md:mx-auto mt-8">
        <SuspendedNotice handle={page.params.handle ?? ""} />
    </div>
{:else}
    <MetaTags
        title={`${$_("profile")} | wanderer`}
        openGraph={{
            title: data.profile.username,
            description: data.profile.bio,
            url: `${page.url.origin}/profile/@${data.profile.preferredUsername}`,
            type: "profile",
            profile: {
                username: data.profile.preferredUsername,
            },
            images: [
                {
                    url:
                        data.profile.icon ||
                        `https://api.dicebear.com/7.x/initials/svg?seed=${data.profile.preferredUsername}&backgroundType=gradientLinear`,
                },
            ],
        }}
    />

    <div
        class="grid grid-cols-1 md:grid-cols-[356px_minmax(0,_1fr)] gap-6 max-w-6xl mx-4 md:mx-auto items-start"
    >
        <div class="border border-input-border rounded-xl md:sticky top-8 md:ml-6">
            {#if data.profile}
                <div class="flex items-center gap-x-6 px-6 mt-6">
                    <img
                        class="rounded-full w-16 aspect-square overflow-hidden shrink-0"
                        src={data.profile.icon ||
                            `https://api.dicebear.com/7.x/initials/svg?seed=${data.profile.preferredUsername}&backgroundType=gradientLinear`}
                        alt="avatar"
                    />
                    <div>
                        <h4
                            id="profile-name-heading"
                            tabindex="-1"
                            class="text-2xl font-semibold col-start-2"
                        >
                            {data.profile.username ?? "?"}
                        </h4>
                        <p class="text-sm text-gray-500 mb-4 break-all">
                            {data.profile.acct}
                        </p>
                    </div>
                </div>
            {/if}
            {#if showDetails}
                <div class="px-6 mb-4">
                    <p class="text-sm">
                        <span class="text-gray-500">{$_("joined")}:</span>
                        {new Date(data.profile.createdAt ?? "").toLocaleDateString(
                            undefined,
                            {
                                month: "2-digit",
                                day: "2-digit",
                                year: "numeric",
                                timeZone: "UTC",
                            },
                        )}
                    </p>
                </div>
            {/if}
            {#if data.profile.error}
                <p class="px-6 py-4 text-xs bg-red-200">
                    <span class="font-semibold">{data.profile.acct}</span> could not
                    be fetched from the remote server. Showing cached data.
                </p>
            {/if}
            <hr class="border-input-border" class:mb-4={showDetails} />
            {#if showDetails}
                <div class="flex gap-x-6 items-center text-sm px-6">
                    <a
                        class:font-bold={page.url.pathname.endsWith("followers")}
                        href="/profile/{data.profile.acct}/users/followers"
                    >
                        <p class="font-semibold">{data.profile.followers}</p>
                        <p>{$_("followers")}</p>
                    </a>
                    <a
                        class:font-bold={page.url.pathname.endsWith("following")}
                        href="/profile/{data.profile.acct}/users/following"
                    >
                        <p class="font-semibold">{data.profile.following}</p>
                        <p>{$_("following")}</p>
                    </a>
                </div>
            {/if}
            <ProfileBlockActions
                profile={data.profile}
                follow={data.follow}
                block={data.block}
                user={data.user}
                isOwnProfile={data.isOwnProfile}
                reportable={data.actor?.actor_type !== "instance"}
            />

            <hr class="mt-4 border-input-border" />

            <div class="mt-6 mb-4">
                {#each profileLinks as link, i}
                    <a
                        class="block mx-4 px-4 py-3 my-1 cursor-pointer hover:bg-menu-item-background-hover focus:bg-menu-item-background-focus transition-colors rounded-md"
                        class:bg-menu-item-background-hover={i == activeIndex}
                        href={link.value}
                        ><i class="fa fa-{link.icon} mr-2"></i>{link.text}</a
                    >
                {/each}
            </div>
            {#if data.isOwnProfile}
                <div class="px-4 mb-4 flex flex-col gap-2">
                    <button
                        class="btn-secondary basis-full"
                        onclick={() => profileShareModal?.openModal()}
                        >{$_("share-profile")}</button
                    >
                    <a
                        class="btn-secondary text-center basis-full"
                        href="/settings/profile">{$_("settings")}</a
                    >
                </div>
                <ProfileShareModal bind:this={profileShareModal}
                ></ProfileShareModal>
            {/if}
        </div>
        <div class="md:mr-6">
            {@render children?.()}
        </div>
    </div>
{/if}
