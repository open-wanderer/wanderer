import { describe, expect, it } from "vitest";
import { createLatestRequest } from "./latest_request";

function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (reason: unknown) => void;
  const promise = new Promise<T>((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

describe("createLatestRequest", () => {
  it("keeps a lone request current", () => {
    const guard = createLatestRequest();
    const isCurrent = guard.begin();
    expect(isCurrent()).toBe(true);
  });

  it("makes the earlier request stale once a later one begins", () => {
    const guard = createLatestRequest();
    const first = guard.begin();
    const second = guard.begin();
    expect(first()).toBe(false);
    expect(second()).toBe(true);
  });

  it("makes a pending request stale after invalidate", () => {
    const guard = createLatestRequest();
    const pending = guard.begin();
    guard.invalidate();
    expect(pending()).toBe(false);
  });

  it("is current again for a begin after invalidate", () => {
    const guard = createLatestRequest();
    const before = guard.begin();
    guard.invalidate();
    const after = guard.begin();
    expect(before()).toBe(false);
    expect(after()).toBe(true);
  });

  it("does not let two guards affect each other", () => {
    const a = createLatestRequest();
    const b = createLatestRequest();
    const fromA = a.begin();
    b.begin();
    b.invalidate();
    expect(fromA()).toBe(true);
  });

  describe("overlapping async handlers", () => {
    function makeHandler(guard: ReturnType<typeof createLatestRequest>) {
      const state = { value: "initial" };
      async function select(
        measure: Promise<string>,
      ): Promise<void> {
        const isCurrent = guard.begin();
        try {
          const result = await measure;
          if (!isCurrent()) return;
          state.value = result;
        } catch {
          if (!isCurrent()) return;
          state.value = "cleared";
        }
      }
      return { state, select };
    }

    it("ends with the later selection when the earlier one resolves last", async () => {
      const { state, select } = makeHandler(createLatestRequest());
      const a = deferred<string>();
      const b = deferred<string>();

      const first = select(a.promise);
      const second = select(b.promise);
      b.resolve("B");
      await second;
      a.resolve("A");
      await first;

      expect(state.value).toBe("B");
    });

    it("keeps the later value when the earlier selection fails after it", async () => {
      const { state, select } = makeHandler(createLatestRequest());
      const a = deferred<string>();
      const b = deferred<string>();

      const first = select(a.promise);
      const second = select(b.promise);
      b.resolve("B");
      await second;
      a.reject(new Error("late failure"));
      await first;

      expect(state.value).toBe("B");
    });

    it("still applies the failure of the latest selection", async () => {
      const { state, select } = makeHandler(createLatestRequest());
      const a = deferred<string>();

      const first = select(a.promise);
      a.reject(new Error("boom"));
      await first;

      expect(state.value).toBe("cleared");
    });

    it("drops a result that arrives after invalidate", async () => {
      const guard = createLatestRequest();
      const { state, select } = makeHandler(guard);
      const a = deferred<string>();

      const first = select(a.promise);
      guard.invalidate();
      a.resolve("A");
      await first;

      expect(state.value).toBe("initial");
    });

    function makeTwoStageHandler(guard: ReturnType<typeof createLatestRequest>) {
      const state = { value: "initial", location: "initial location" };
      async function select(
        measure: Promise<string>,
        lookup: () => Promise<string | null>,
      ): Promise<void> {
        const isCurrent = guard.begin();
        try {
          const result = await measure;
          if (!isCurrent()) return;
          state.value = result;
        } catch {
          if (!isCurrent()) return;
          state.value = "cleared";
        }
        try {
          const place = await lookup();
          if (place && isCurrent()) {
            state.location = place;
          }
        } catch {
          // the editor logs this with console.warn and carries on
        }
      }
      return { state, select };
    }

    it("drops the trailing lookup of an earlier selection once a later one applied its own", async () => {
      const { state, select } = makeTwoStageHandler(createLatestRequest());
      const aMeasure = deferred<string>();
      const aLookup = deferred<string | null>();
      const reached = deferred<void>();

      const first = select(aMeasure.promise, () => {
        reached.resolve();
        return aLookup.promise;
      });
      aMeasure.resolve("A");
      await reached.promise;

      await select(Promise.resolve("B"), () => Promise.resolve("place B"));
      aLookup.resolve("place A");
      await first;

      expect(state.value).toBe("B");
      expect(state.location).toBe("place B");
    });

    it("keeps the applied fields when the trailing lookup fails", async () => {
      const { state, select } = makeTwoStageHandler(createLatestRequest());

      await expect(
        select(Promise.resolve("A"), () =>
          Promise.reject(new Error("geocoder down")),
        ),
      ).resolves.toBeUndefined();

      expect(state.value).toBe("A");
      expect(state.location).toBe("initial location");
    });
  });
});
