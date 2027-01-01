export type ListMapTrail = {
    id: string;
    listIds: string[];
    lat: number;
    lon: number;
    polyline?: string;
};

export type ListMapPreview = { trails: ListMapTrail[]; omittedLists: boolean };
