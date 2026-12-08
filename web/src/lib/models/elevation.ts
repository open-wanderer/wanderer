export type ElevationCollection = "trails" | "summit_logs";

/** "dem": terrain heights; "file": the heights of the stored GPX file. */
export type ElevationDirection = "dem" | "file";

export interface ElevationRecordState {
  correctable: boolean;
  terrain: boolean;
  file_heights: boolean;
}

export interface ElevationStateResponse {
  terrain_available: boolean;
  /** Ids the caller may not see are missing. */
  records: Record<string, ElevationRecordState>;
}

export interface ElevationCorrection {
  id: string;
  elevation_gain: number;
  elevation_loss: number;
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
