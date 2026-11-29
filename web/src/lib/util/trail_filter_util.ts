import type { TrailFilter } from "#lib/models/trail.ts";
import type { Subcategory } from "#lib/models/subcategory.ts";

const NO_SUBCATEGORY_FILTER_PREFIX = "__no_subcategory__:";
export const POCKETBASE_RECORD_ID_PATTERN = /^[a-z0-9]{15}$/;

export const trailDifficultyOptions = [
    { text: "easy", value: 0 },
    { text: "moderate", value: 1 },
    { text: "difficult", value: 2 },
    { text: "no-difficulty", value: null },
] as const;

type TrailDifficultyFilter = Pick<TrailFilter, "difficulty" | "includeUnrated">;

export function selectedTrailDifficultyOptions({ difficulty, includeUnrated }: TrailDifficultyFilter) {
    const selected = trailDifficultyOptions.filter(({ value }) =>
        value === null ? includeUnrated === true : difficulty.includes(value),
    );
    // Legacy "all known" was the default, not a rated-only selection.
    return includeUnrated === undefined && selected.length === trailDifficultyOptions.length - 1
        ? []
        : selected;
}

export function activeTrailDifficultyOptions(filter: TrailDifficultyFilter) {
    const selected = selectedTrailDifficultyOptions(filter);
    return selected.length === trailDifficultyOptions.length ? [] : selected;
}

export function isPocketBaseRecordId(value: string): boolean {
    return POCKETBASE_RECORD_ID_PATTERN.test(value);
}

export function noSubcategoryFilterValue(categoryId: string): string {
    return `${NO_SUBCATEGORY_FILTER_PREFIX}${categoryId}`;
}

export function noSubcategoryFilterCategory(value: string): string | undefined {
    return value.startsWith(NO_SUBCATEGORY_FILTER_PREFIX)
        ? value.substring(NO_SUBCATEGORY_FILTER_PREFIX.length)
        : undefined;
}

export type CategoryFilterSelection = {
    category: string[];
    subcategory?: string[];
};

export function buildPocketBaseCategoryFilter(
    filter: CategoryFilterSelection,
    availableSubcategories: Subcategory[],
    fieldPrefix = "",
): string {
    const categoryField = fieldPrefix
        ? `${fieldPrefix}.category`
        : "category";
    const subcategoryField = fieldPrefix
        ? `${fieldPrefix}.subcategory`
        : "subcategory";
    const selectedSubcategoryIds = filter.subcategory ?? [];
    const selectedNoSubcategoryCategoryIds = selectedSubcategoryIds
        .map(noSubcategoryFilterCategory)
        .filter(
            (category): category is string =>
                category !== undefined && isPocketBaseRecordId(category),
        );
    const selectedRealSubcategoryIds = selectedSubcategoryIds.filter(
        (id) =>
            noSubcategoryFilterCategory(id) === undefined &&
            isPocketBaseRecordId(id),
    );
    const categoriesWithSubcategoryFilter = new Set(
        availableSubcategories
            .filter((subcategory) =>
                selectedRealSubcategoryIds.includes(subcategory.id),
            )
            .map((subcategory) => subcategory.category),
    );
    for (const categoryId of selectedNoSubcategoryCategoryIds) {
        categoriesWithSubcategoryFilter.add(categoryId);
    }

    const broadCategoryIds = filter.category.filter(
        (categoryId) =>
            isPocketBaseRecordId(categoryId) &&
            !categoriesWithSubcategoryFilter.has(categoryId),
    );
    const clauses: string[] = [];

    if (broadCategoryIds.length > 0) {
        clauses.push(
            `${categoryField}!=null&&'${broadCategoryIds.join(",")}'~${categoryField}`,
        );
    }
    if (selectedRealSubcategoryIds.length > 0) {
        clauses.push(
            `${subcategoryField}!=null&&'${selectedRealSubcategoryIds.join(",")}'~${subcategoryField}`,
        );
    }
    clauses.push(
        ...selectedNoSubcategoryCategoryIds.map(
            (categoryId) =>
                `${categoryField}='${categoryId}'&&${subcategoryField}=''`,
        ),
    );

    return clauses.length > 0
        ? `(${clauses.map((clause) => `(${clause})`).join("||")})`
        : "";
}

/** Convert a UTC calendar day into an inclusive start or exclusive end in seconds. */
export function trailFilterDateBoundary(
    value?: string,
    nextDay = false,
): number | undefined {
    if (!value || !/^\d{4}-\d{2}-\d{2}$/.test(value)) {
        return undefined;
    }

    // Date-only trail values are stored at UTC midnight.
    const calendarDate = new Date(`${value}T00:00:00Z`);
    if (
        !Number.isFinite(calendarDate.getTime()) ||
        calendarDate.toISOString().split("T")[0] !== value
    ) {
        return undefined;
    }
    return calendarDate.getTime() / 1000 + (nextDay ? 86400 : 0);
}

const TRAIL_SORT_OPTIONS = new Set([
    "relevance",
    "name",
    "distance",
    "duration",
    "difficulty",
    "elevation_gain",
    "elevation_loss",
    "like_count",
    "created",
    "date",
]);

function limitToRange(value: number, min: number, max: number): number {
    return Math.min(Math.max(value, min), max);
}

function getNumber(value: unknown, fallback: number): number;
function getNumber(value: unknown, fallback?: number): number | undefined;
function getNumber(value: unknown, fallback?: number): number | undefined {
    return typeof value === "number" ? value : fallback;
}

function getNumberInRange(
    value: unknown,
    fallback: number,
    min: number,
    max: number,
): number {
    return limitToRange(getNumber(value, fallback), min, max);
}

function asRecord(value: unknown): Record<string, unknown> {
    return value !== null && typeof value === "object"
        ? (value as Record<string, unknown>)
        : {};
}

function getString(value: unknown, fallback: string): string;
function getString(value: unknown, fallback?: string): string | undefined;
function getString(value: unknown, fallback?: string): string | undefined {
    return typeof value === "string" ? value : fallback;
}

function getStringArray(value: unknown, fallback: string[]): string[] {
    return Array.isArray(value)
        ? value.filter((item): item is string => typeof item === "string")
        : fallback;
}

function toDifficulty(value: unknown): 0 | 1 | 2 | undefined {
    const match = trailDifficultyOptions.find((option) =>
        option.value !== null && (option.value === value || option.text === value),
    );
    return match?.value ?? undefined;
}

function parseDifficulty(
    value: unknown,
    fallback: (0 | 1 | 2)[],
): (0 | 1 | 2)[] {
    if (!Array.isArray(value)) {
        return fallback;
    }

    const parsed = value
        .map(toDifficulty)
        .filter((d): d is 0 | 1 | 2 => d !== undefined);

    return parsed.length || value.length === 0 ? [...new Set(parsed)] : fallback;
}

function getBoolean(value: unknown, fallback?: boolean): boolean | undefined {
    return typeof value === "boolean" ? value : fallback;
}

export function sanitizeTrailFilter(
    candidate: unknown,
    defaultFilter: TrailFilter,
): TrailFilter {
    const source = asRecord(candidate);
    const near = asRecord(source.near);
    const includeUnrated = getBoolean(source.includeUnrated, defaultFilter.includeUnrated);

    const restored: TrailFilter = {
        ...defaultFilter,
        q: getString(source.q, defaultFilter.q),
        category: getStringArray(source.category, defaultFilter.category),
        subcategory: getStringArray(source.subcategory, defaultFilter.subcategory),
        tags: getStringArray(source.tags, defaultFilter.tags),
        difficulty: parseDifficulty(source.difficulty, defaultFilter.difficulty),
        ...(includeUnrated === undefined ? {} : { includeUnrated }),
        author: getString(source.author, defaultFilter.author),
        public: getBoolean(source.public, defaultFilter.public),
        shared: getBoolean(source.shared, defaultFilter.shared),
        private: getBoolean(source.private, defaultFilter.private),
        near: {
            lat: getNumber(near.lat, defaultFilter.near.lat),
            lon: getNumber(near.lon, defaultFilter.near.lon),
            name: getString(near.name, defaultFilter.near.name),
            radius: Math.max(1, getNumber(near.radius, defaultFilter.near.radius)),
        },
        distanceLimit: defaultFilter.distanceLimit,
        elevationGainLimit: defaultFilter.elevationGainLimit,
        elevationLossLimit: defaultFilter.elevationLossLimit,
        distanceMin: getNumberInRange(
            source.distanceMin,
            defaultFilter.distanceMin,
            0,
            defaultFilter.distanceLimit,
        ),
        distanceMax: getNumberInRange(
            source.distanceMax,
            defaultFilter.distanceMax,
            0,
            defaultFilter.distanceLimit,
        ),
        elevationGainMin: getNumberInRange(
            source.elevationGainMin,
            defaultFilter.elevationGainMin,
            0,
            defaultFilter.elevationGainLimit,
        ),
        elevationGainMax: getNumberInRange(
            source.elevationGainMax,
            defaultFilter.elevationGainMax,
            0,
            defaultFilter.elevationGainLimit,
        ),
        elevationLossMin: getNumberInRange(
            source.elevationLossMin,
            defaultFilter.elevationLossMin,
            0,
            defaultFilter.elevationLossLimit,
        ),
        elevationLossMax: getNumberInRange(
            source.elevationLossMax,
            defaultFilter.elevationLossMax,
            0,
            defaultFilter.elevationLossLimit,
        ),
        startDate: getString(source.startDate, defaultFilter.startDate),
        endDate: getString(source.endDate, defaultFilter.endDate),
        completed: getBoolean(source.completed, defaultFilter.completed),
        liked: getBoolean(source.liked, defaultFilter.liked),
        sort:
            typeof source.sort === "string" && TRAIL_SORT_OPTIONS.has(source.sort)
                ? (source.sort as TrailFilter["sort"])
                : defaultFilter.sort,
        sortOrder: source.sortOrder === "-" ? "-" : "+",
    };

    if (restored.distanceMin > restored.distanceMax) {
        restored.distanceMin = restored.distanceMax;
    }
    if (restored.elevationGainMin > restored.elevationGainMax) {
        restored.elevationGainMin = restored.elevationGainMax;
    }
    if (restored.elevationLossMin > restored.elevationLossMax) {
        restored.elevationLossMin = restored.elevationLossMax;
    }

    return restored;
}
