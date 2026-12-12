<script lang="ts">
    import { type Snippet } from "svelte";

    import { WaypointCreateSchema } from "#lib/models/api/waypoint_schema.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { waypoint } from "#lib/stores/waypoint_store.ts";
    import { cloneDeep } from "#lib/util/deep_util.ts";
    import { icons } from "#lib/util/icon_util.ts";
    import { extractGPSCoordinates, type GPSCoordinates } from "#lib/util/exif_util.ts";
    import { validator } from "#lib/vendor/felte-validator-zod/index.ts";
    import { createForm } from "felte";
    import { _ } from "svelte-i18n";
    import { z } from "zod";
    import Button from "../base/button.svelte";
    import Combobox from "../base/combobox.svelte";
    import Modal from "../base/modal.svelte";
    import TextField from "../base/text_field.svelte";
    import Textarea from "../base/textarea.svelte";
    import PhotoPicker from "../photo/photo_picker.svelte";
    import { createModalPhotoSave } from "../photo/modal_photo_save.svelte.ts";
    import type { Waypoint } from "#lib/models/waypoint.ts";

    interface Props {
        children?: Snippet<[any]>;
        onsave?: (waypoint: Waypoint, isCurrent: () => boolean) => boolean | Promise<boolean> | void;
    }

    let { children, onsave }: Props = $props();

    let modal: Modal;
    let photoPicker = $state.raw<PhotoPicker>();
    const photoSave = createModalPhotoSave(() => modal?.isOpen() ?? false);

    export function openModal() {
        photoSave.open();
        modal.openModal();
    }

    export function closeModal() {
        photoSave.close();
        modal.closeModal();
    }

    const ClientWaypointCreateSchema = WaypointCreateSchema.extend({
        _photos: z.array(z.instanceof(File)).optional(),
        photos: z.array(z.string()).optional(),
        _assetLinks: z.array(z.string()).optional(),
    });

    const { form, errors, data, setFields, handleSubmit } = createForm<
        z.infer<typeof ClientWaypointCreateSchema>
    >({
        initialValues: $waypoint,
        extend: validator({ schema: ClientWaypointCreateSchema }),
        onSubmit: async (form, { event }) => {
            const isCurrent = photoSave.getSubmitGuard(event);
            if (!isCurrent?.()) return;
            const shouldClose = await onsave?.(form, isCurrent);

            if (shouldClose !== false && isCurrent()) {
                closeModal();
            }
        },
        transform: (values: unknown) => {
            const v = values as any;
            return {
                ...v,
                lat: parseFloat(v.lat),
                lon: parseFloat(v.lon),
            };
        },
    });

    $effect(() => {
        const { _photos, ...fields } = $waypoint;
        // Keep pending upload identities while isolating the modal's selection.
        setFields({ ...cloneDeep(fields), _photos: _photos?.slice() });
    });

    let filteredIcons = $derived(
        ($data.icon?.length ?? 0) > 2
            ? icons
                  .filter((i) =>
                      i
                          .replaceAll("-", " ")
                          .includes($data.icon?.toLowerCase() ?? ""),
                  )
                  .map((i) => ({
                      text: i.replaceAll("-", " "),
                      value: i,
                      icon: i,
                  }))
            : [],
    );

    async function getCoordinatesFromPhoto(src: string, existingCoordinates?: GPSCoordinates) {
        const session = photoSave.session;
        if (!session?.isCurrent()) return;
        const coordinates = existingCoordinates ?? await extractGPSCoordinates(src);
        if (!session.isCurrent()) return;
        if (coordinates) {
            setFields("lat", coordinates.lat);
            setFields("lon", coordinates.lon);
        } else {
            show_toast({
                text: $_("no-gps-data-in-image"),
                icon: "close",
                type: "error",
            });
        }
    }

    const children_render = $derived(children);
</script>

<Modal
    id="waypoint-modal"
    size="md:min-w-2xl"
    title={$data.id ? $_("edit-waypoint") : $_("add-waypoint")}
    bind:this={modal}
    onclose={photoSave.onClose}
>
    {#snippet children()}
        {@render children_render?.({ openModal })}
    {/snippet}
    {#snippet content()}
        <form id="waypoint-form" class="modal-content space-y-4" use:form
            onsubmitcapture={(event) => photoSave.submit(event, photoPicker, handleSubmit)}>
            <div class="flex gap-4">
                <div class="basis-2/3">
                    <TextField
                        name="name"
                        label={$_("name")}
                        error={$errors.name}
                    ></TextField>
                </div>

                <Combobox
                    name="icon"
                    icon={$data.icon}
                    bind:value={$data.icon}
                    items={filteredIcons}
                    label={$_("icon")}
                ></Combobox>
            </div>

            <Textarea
                name="description"
                label={$_("description")}
                error={$errors.description}
            ></Textarea>
            <div class="flex gap-4">
                <TextField name="lat" label={$_("latitude")} error={$errors.lat}
                ></TextField>
                <TextField
                    name="lon"
                    label={$_("longitude")}
                    error={$errors.lat}
                ></TextField>
            </div>
            <div>
                <label
                    for="waypoint-photo-input"
                    class="text-sm font-medium pb-1"
                >
                    {$_("photos")}
                </label>
                {#if photoSave.session}
                    {#key photoSave.session}
                        <PhotoPicker
                            id="waypoint-photo-input"
                            parent={$data}
                            bind:this={photoPicker}
                            modalSession={photoSave.session}
                            onexif={getCoordinatesFromPhoto}
                            bind:photos={() => $data.photos ?? [], (value) => $data.photos = value}
                            bind:photoFiles={$data._photos}
                            showThumbnailControls={false}
                            showExifControls={true}
                        ></PhotoPicker>
                    {/key}
                {/if}
            </div>
        </form>
    {/snippet}
    {#snippet footer()}
        <div class="flex items-center gap-4">
            <button class="btn-secondary" onclick={closeModal}
                >{$_("cancel")}</button
            >
            <Button primary type="submit" form="waypoint-form" loading={photoSave.saving}
                aria-label={$_("save")} aria-busy={photoSave.saving}>
                {$_("save")}
            </Button>
        </div>
    {/snippet}
</Modal>
