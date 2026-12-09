/** Fit a positive-sized rendered profile box (including axes), in millimetres. */
export function fitPdfElevationProfile(
    profile: { top: number; width: number; height: number },
    originalSeparatorY: number,
    footerLimitY: number,
) {
    const gap = 5;
    // Keep the existing separator as the minimum. If space is tight, shrink
    // the profile proportionally instead of pushing the footer farther down.
    const maxHeight = Math.max(originalSeparatorY, footerLimitY) - gap - profile.top;
    const height = Math.min(profile.height, Math.max(0, maxHeight));
    return {
        width: profile.width * (height / profile.height),
        height,
        separatorY: height > 0
            ? Math.max(originalSeparatorY, profile.top + height + gap)
            : originalSeparatorY,
    };
}
