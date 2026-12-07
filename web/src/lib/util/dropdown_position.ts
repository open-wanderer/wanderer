export interface DropdownRect {
    top: number;
    bottom: number;
    left: number;
    right: number;
}

export interface DropdownPlacementInput {
    toggle: DropdownRect;
    menu: { width: number; height: number };
    viewport: { width: number; height: number };
    /** Viewport position of the containing block of a fixed element (0, 0 when the viewport is the containing block). */
    origin: { x: number; y: number };
    gap?: number;
    padding?: number;
}

export interface DropdownPlacement {
    top: number;
    left: number;
    maxHeight: number | null;
    upward: boolean;
}

const MIN_BOUNDED_HEIGHT = 80;

/**
 * Places a menu next to its toggle inside the viewport: right-aligned to the toggle,
 * below it when it fits, above when only that fits, otherwise on the side with more
 * room with a bounded height. The result is relative to the containing block's origin.
 */
export function placeDropdownMenu(input: DropdownPlacementInput): DropdownPlacement {
    const { toggle, menu, viewport, origin } = input;
    const gap = input.gap ?? 8;
    const padding = input.padding ?? 8;

    const spaceBelow = viewport.height - toggle.bottom - gap - padding;
    const spaceAbove = toggle.top - gap - padding;

    let upward: boolean;
    let maxHeight: number | null = null;
    if (menu.height <= spaceBelow) {
        upward = false;
    } else if (menu.height <= spaceAbove) {
        upward = true;
    } else {
        upward = spaceAbove > spaceBelow;
        maxHeight = Math.max(MIN_BOUNDED_HEIGHT, upward ? spaceAbove : spaceBelow);
    }

    const height = maxHeight === null ? menu.height : Math.min(menu.height, maxHeight);
    const viewportTop = upward ? toggle.top - gap - height : toggle.bottom + gap;

    const rightAligned = toggle.right - menu.width;
    const viewportLeft = Math.max(padding, Math.min(rightAligned, viewport.width - padding - menu.width));

    return {
        top: viewportTop - origin.y,
        left: viewportLeft - origin.x,
        maxHeight,
        upward,
    };
}
