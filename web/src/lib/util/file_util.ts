
export function getFileURL(record: { [key: string]: any; }, filename?: string, thumb?: string) {
    if (!filename) {
        return "";
    }
    if (isURL(filename)) {
        return filename;
    }

    const params = new URLSearchParams();
    if (thumb && !isVideoURL(filename)) {
        params.set("thumb", thumb);
    }
    if (record.expand?.share) {
        params.set("share", record.expand.share);
    }
    const query = params.size ? `?${params}` : "";
    return `/api/v1/files/${record.collectionId}/${record.id}/${filename}${query}`;
}

/** Lets {@link getFileURL} reach the files of records opened through a share link. */
export function attachShareToken(records: { expand?: { share?: string } }[], share: string) {
    for (const record of records) {
        record.expand = { ...record.expand, share };
    }
}

export function isURL(value: string) {
    let url
    try {
        url = new URL(value);
    } catch (_) {
        return false;
    }

    return url.protocol === "http:" || url.protocol === "https:";
}

export function readAsDataURLAsync(file: File) {
    return new Promise<string>((resolve, reject) => {
        var fr = new FileReader();
        fr.onload = () => {
            resolve(fr.result as string);
        };
        fr.onerror = reject;
        fr.readAsDataURL(file);
    });
}

const videoExtensions = /\.(mp4|webm|ogg|ogv)$/i;

export function isVideoURL(url: string) {
    if (url.startsWith("data")) {
        return url.startsWith("data:video")
    }
    // Match the extension rather than a substring, so a photo whose name merely
    // contains "ogg" or "mp4" (doggo.jpg) is not mistaken for a video.
    const path = url.split(/[?#]/, 1)[0];
    return videoExtensions.test(path)
}

export function saveAs(data: Blob, fileName: string) {
    var a = document.createElement("a") as HTMLAnchorElement;
    a.setAttribute("style", "display: none");
    document.body.appendChild(a);
    const url = window.URL.createObjectURL(data);
    a.href = url;
    a.download = fileName;
    a.click();
    window.URL.revokeObjectURL(url);
};

function buildFormData(
    formData: FormData,
    data: any,
    parentKey?: string,
    exclude: string[] = []
) {
    if (data === null || data === undefined) {
        return;
    }

    // Handle arrays
    if (Array.isArray(data)) {
        if (data.length === 0) {
            // Add an explicit empty entry for empty arrays
            formData.append(parentKey!, '');
            return;
        }

        data.forEach((value, index) => {
            const key = parentKey ? `${parentKey}` : String(index);
            buildFormData(formData, value, key, exclude);
        });
    }

    // Handle objects (but not Date, File, Blob)
    else if (
        typeof data === 'object' &&
        !(data instanceof Date) &&
        !(data instanceof File) &&
        !(data instanceof Blob)
    ) {
        Object.keys(data).forEach((key) => {
            if (exclude.includes(key)) {
                return;
            }
            const value = data[key];
            const newKey = parentKey ? `${parentKey}.${key}` : key;
            buildFormData(formData, value, newKey, exclude);
        });
    }

    // Handle primitives and special types
    else {
        const value =
            data instanceof Date
                ? data.toISOString()
                : data == null
                    ? ''
                    : data;

        formData.append(parentKey!, value);
    }
}

export function objectToFormData(data: Object, exclude?: string[]) {
    const formData = new FormData();

    buildFormData(formData, data, undefined, exclude);

    return formData;
}