export type ListMapTrail = {
    id: string;
    listIds: string[];
    lat: number;
    lon: number;
    polyline?: string;
};

export type ListMapPreview = { trails: ListMapTrail[]; omittedLists: boolean };

export type ListMapOverview = ListMapPreview & {
    bounds: [number, number, number, number] | null;
    hits: { id: string; name: string; author_name: string; iri?: string }[];
};
