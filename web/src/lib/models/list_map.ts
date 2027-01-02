export type ListMapTrail = {
    id: string;
    listIds: string[];
    lat: number;
    lon: number;
    polyline?: string;
};

export type ListMapCluster = { lat: number; lon: number; count: number; expansionZoom: number };
export type ListMapPreview = {
    trails: ListMapTrail[];
    omittedLists: boolean;
    clusters?: ListMapCluster[];
    mappedListIds?: string[];
    clusterZoom?: number;
};

export const initialListFit = { padding: 36, maxZoom: 14 };
export type ListMapView = { zoom: number } | { fit: [number, number] };

export type ListMapOverview = ListMapPreview & {
    bounds: [number, number, number, number] | null;
    hits: { id: string; name: string; author_name: string; iri?: string }[];
};
