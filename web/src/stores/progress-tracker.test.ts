import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { Progress, ProgressApi } from "../lib/playback-progress.ts";
import { trackProgress, type MediaLike } from "./progress-tracker.ts";

class FakeMedia extends EventTarget implements MediaLike {
  currentTime = 0;
  duration = Number.NaN;
  paused = true;

  /** Move the playhead and fire the event a real element would. */
  at(t: number, event: string): void {
    this.currentTime = t;
    this.dispatchEvent(new Event(event));
  }
}

function fakeApi(saved: Progress | null = null): ProgressApi & {
  write: ReturnType<typeof vi.fn<ProgressApi["write"]>>;
} {
  return {
    read: vi.fn(() => Promise.resolve(saved)),
    write: vi.fn<ProgressApi["write"]>(() => Promise.resolve()),
    list: vi.fn(),
  };
}

const NOW = 1_000;

/** Let the read/write promises settle (flush() needs real timers). */
async function flush(): Promise<void> {
  for (let i = 0; i < 5; i += 1) await Promise.resolve();
}
let media: FakeMedia;
let onError: ReturnType<typeof vi.fn<(error: unknown) => void>>;

beforeEach(() => {
  vi.useFakeTimers();
  media = new FakeMedia();
  onError = vi.fn<(error: unknown) => void>();
});
afterEach(() => {
  vi.useRealTimers();
});

function track(api: ProgressApi): () => void {
  return trackProgress(media, { api, path: "/v.mp4", onError, now: () => NOW });
}

describe("trackProgress resume", () => {
  it("seeks to the saved second once the duration is known", async () => {
    track(fakeApi({ positionSec: 61, durationSec: 600, updatedAt: 1 }));
    await flush();
    expect(media.currentTime).toBe(0);
    media.duration = 600;
    media.dispatchEvent(new Event("loadedmetadata"));
    expect(media.currentTime).toBe(61);
  });

  it("seeks at once when the metadata arrived before the read", async () => {
    media.duration = 600;
    track(fakeApi({ positionSec: 61, durationSec: 600, updatedAt: 1 }));
    await flush();
    expect(media.currentTime).toBe(61);
  });

  it("re-applies the resume after a source swap resets the playhead", async () => {
    media.duration = 600;
    track(fakeApi({ positionSec: 61, durationSec: 600, updatedAt: 1 }));
    await flush();
    // DASH swaps src to a MediaSource URL: the element empties, restarts at 0.
    media.at(0, "emptied");
    media.duration = Number.POSITIVE_INFINITY;
    media.dispatchEvent(new Event("durationchange"));
    expect(media.currentTime).toBe(0);
    media.duration = 600;
    media.dispatchEvent(new Event("durationchange"));
    expect(media.currentTime).toBe(61);
  });

  it("keeps a position played past the resume point across a swap", async () => {
    media.duration = 600;
    track(fakeApi({ positionSec: 61, durationSec: 600, updatedAt: 1 }));
    await flush();
    media.at(80, "timeupdate");
    media.at(0, "emptied");
    media.dispatchEvent(new Event("loadedmetadata"));
    expect(media.currentTime).toBe(80);
  });

  it("forgets the resume once the user seeks elsewhere", async () => {
    media.duration = 600;
    track(fakeApi({ positionSec: 61, durationSec: 600, updatedAt: 1 }));
    await flush();
    media.at(5, "seeked");
    media.dispatchEvent(new Event("loadedmetadata"));
    expect(media.currentTime).toBe(5);
  });

  it("starts at 0 when finished, absent, or after disposal", async () => {
    media.duration = 600;
    track(fakeApi({ finished: true, updatedAt: 1 }));
    await flush();
    expect(media.currentTime).toBe(0);
    const stop = track(fakeApi({ positionSec: 61, durationSec: 600, updatedAt: 1 }));
    stop();
    await flush();
    expect(media.currentTime).toBe(0);
  });
});

describe("trackProgress saves", () => {
  it("saves every 10 s while playing, skipping unchanged positions", async () => {
    const api = fakeApi();
    track(api);
    await flush();
    media.duration = 600;
    media.paused = false;
    media.currentTime = 30;
    vi.advanceTimersByTime(10_000);
    expect(api.write).toHaveBeenLastCalledWith("/v.mp4", { positionSec: 30, durationSec: 600, updatedAt: NOW });
    vi.advanceTimersByTime(10_000);
    expect(api.write).toHaveBeenCalledTimes(1);
    media.paused = true;
    media.currentTime = 50;
    vi.advanceTimersByTime(10_000);
    expect(api.write).toHaveBeenCalledTimes(1);
  });

  it("saves on pause, seek, end, hidden tab, pagehide and dispose", async () => {
    const api = fakeApi();
    const stop = track(api);
    await flush();
    media.duration = 600;
    media.at(20, "pause");
    media.at(30, "seeked");
    media.at(40, "pause");
    Object.defineProperty(document, "visibilityState", { value: "hidden", configurable: true });
    media.currentTime = 50;
    document.dispatchEvent(new Event("visibilitychange"));
    Object.defineProperty(document, "visibilityState", { value: "visible", configurable: true });
    media.currentTime = 55;
    document.dispatchEvent(new Event("visibilitychange"));
    media.currentTime = 60;
    window.dispatchEvent(new Event("pagehide"));
    media.currentTime = 70;
    stop();
    const positions = api.write.mock.calls.map(([, p]) => ("positionSec" in p ? p.positionSec : "done"));
    expect(positions).toEqual([20, 30, 40, 50, 60, 70]);
    media.at(80, "pause");
    window.dispatchEvent(new Event("pagehide"));
    vi.advanceTimersByTime(30_000);
    expect(api.write).toHaveBeenCalledTimes(6);
  });

  it("writes finished at the end and nothing under 10 s", async () => {
    const api = fakeApi();
    track(api);
    await flush();
    media.duration = 600;
    media.at(9, "pause");
    expect(api.write).not.toHaveBeenCalled();
    media.at(600, "ended");
    expect(api.write).toHaveBeenCalledWith("/v.mp4", { finished: true, updatedAt: NOW });
    media.at(600, "pause");
    expect(api.write).toHaveBeenCalledTimes(1);
  });

  it("does not echo the resume position back as a save", async () => {
    const api = fakeApi({ positionSec: 61, durationSec: 600, updatedAt: 1 });
    media.duration = 600;
    track(api);
    await flush();
    media.dispatchEvent(new Event("seeked"));
    expect(api.write).not.toHaveBeenCalled();
  });

  it("reports a failed save and retries the same position later", async () => {
    const api = fakeApi();
    api.write.mockRejectedValueOnce(new Error("PUT → 403"));
    track(api);
    await flush();
    media.duration = 600;
    media.at(30, "pause");
    await flush();
    expect(onError).toHaveBeenCalledWith(new Error("PUT → 403"));
    media.at(30, "pause");
    expect(api.write).toHaveBeenCalledTimes(2);
  });
});

describe("trackProgress edges", () => {
  it("leaves a playhead already at the resume point alone", async () => {
    media.duration = 600;
    track(fakeApi({ positionSec: 61, durationSec: 600, updatedAt: 1 }));
    await flush();
    media.currentTime = 61.5;
    media.dispatchEvent(new Event("loadedmetadata"));
    expect(media.currentTime).toBe(61.5);
    // A backwards timeupdate (before the resume point) keeps both marks.
    media.at(40, "timeupdate");
    media.at(0, "emptied");
    media.dispatchEvent(new Event("loadedmetadata"));
    expect(media.currentTime).toBe(61);
  });

  it("stamps saves with the wall clock by default and stops only once", async () => {
    const api = fakeApi();
    const stop = trackProgress(media, { api, path: "/v.mp4", onError });
    await flush();
    media.duration = 600;
    media.currentTime = 30;
    stop();
    stop();
    expect(api.write).toHaveBeenCalledTimes(1);
    expect(api.write.mock.calls[0]?.[1]).toEqual({ positionSec: 30, durationSec: 600, updatedAt: Date.now() });
  });
});

