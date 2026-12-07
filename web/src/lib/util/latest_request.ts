export interface LatestRequest {
  /**
   * Starts a new request and returns a check that stays true only until a
   * later begin() or an invalidate().
   */
  begin(): () => boolean;
  /** Makes every pending request stale without starting a new one. */
  invalidate(): void;
}

/**
 * Guards an async handler that can be re-entered (a picker, a file input), so
 * only the latest call may write state. Call begin() before the first await
 * and check the returned function before every write, toast or clear that
 * follows an await.
 */
export function createLatestRequest(): LatestRequest {
  let latest = 0;

  return {
    begin(): () => boolean {
      const mine = ++latest;
      return (): boolean => mine === latest;
    },
    invalidate(): void {
      latest++;
    },
  };
}
