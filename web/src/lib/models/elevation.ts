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
  terrain: boolean;
  file_heights: boolean;
}

export interface ElevationCorrectRequest {
  collection: ElevationCollection;
  id: string;
  direction: ElevationDirection;
}

export interface ElevationPreview {
  elevation_gain: number;
  elevation_loss: number;
  terrain: boolean;
  file_heights: boolean;
  /** Absent for a preview of unsaved bytes. */
  id?: string;
}

export interface ElevationPreviewRequest {
  collection: ElevationCollection;
  id: string;
  direction: ElevationDirection;
}
