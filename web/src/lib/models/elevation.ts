export type ElevationCollection = "trails" | "summit_logs";

/** "dem": terrain heights; "file": the heights of the stored GPX file. */
export type ElevationDirection = "dem" | "file";

/** The elevation fields of a stored trail or summit log, as records and search hits carry them. */
export interface ElevationFields {
  gpx?: string;
  elevation_dem?: boolean;
  file_has_elevation?: boolean;
}

/** What the current user can do with the elevation of one record. */
export interface ElevationRecordState {
  correctable: boolean;
  terrain: boolean;
  file_heights: boolean;
}

export interface ElevationState {
  terrain_available: boolean;
  /** Records the user cannot correct may be missing. */
  records: Record<string, ElevationRecordState>;
}

export interface ElevationCorrection {
  id: string;
  elevation_gain: number;
  elevation_loss: number;
  elevation_dem: boolean;
  file_has_elevation: boolean;
}

export interface ElevationCorrectRequest {
  collection: ElevationCollection;
  id: string;
  direction: ElevationDirection;
}

export interface ElevationPreview {
  id: string;
  elevation_gain: number;
  elevation_loss: number;
  terrain: boolean;
  file_heights: boolean;
}

/** The terrain gain and loss of unsaved GPX bytes. */
export interface ElevationBytesPreview {
  elevation_gain: number;
  elevation_loss: number;
}

export interface ElevationPreviewRequest {
  collection: ElevationCollection;
  id: string;
  direction: ElevationDirection;
}
