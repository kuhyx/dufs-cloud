import { describe, expect, it, vi } from "vitest";
import type { Progress, ProgressApi } from "../lib/playback-progress.ts";
import { createProgressMarkers } from "./progress-markers.ts";
import { deferred, flush } from "../test/store-helpers.ts";

type Markers = ReadonlyMap<string, Progress>;

function marks(path: string): Markers {
  return new Map([[`${path}/a.mp4`, { finished: true, updatedAt: 1 }]]);
}

function api(list: ProgressApi["list"]): ProgressApi {
  return { read: vi.fn(), write: vi.fn(), list: vi.fn(list) };
}

describe("createProgressMarkers", () => {
  it("loads once per folder and again when the viewer closes", async () => {
    const progress = api((dir) => Promise.resolve(marks(dir)));
    const onChange = vi.fn<(m: Markers) => void>();
    const markers = createProgressMarkers(progress, onChange);
    markers.update("/A", false);
    markers.update("/A", false);
    await flush();
    expect(progress.list).toHaveBeenCalledTimes(1);
    expect(onChange).toHaveBeenLastCalledWith(marks("/A"));
    markers.update("/A", true);
    markers.update("/A", true);
    expect(progress.list).toHaveBeenCalledTimes(1);
    markers.update("/A", false);
    await flush();
    expect(progress.list).toHaveBeenCalledTimes(2);
    markers.update("/B", false);
    expect(onChange).toHaveBeenLastCalledWith(new Map());
    await flush();
    expect(onChange).toHaveBeenLastCalledWith(marks("/B"));
  });

  it("drops a stale folder's answer and anything after dispose", async () => {
    const slow = deferred<Markers>();
    const lists = [slow.promise, Promise.resolve(marks("/B"))];
    const progress = api(() => lists.shift() ?? Promise.resolve(new Map()));
    const onChange = vi.fn<(m: Markers) => void>();
    const markers = createProgressMarkers(progress, onChange);
    markers.update("/A", false);
    markers.update("/B", false);
    await flush();
    slow.resolve(marks("/A"));
    await flush();
    expect(onChange).toHaveBeenLastCalledWith(marks("/B"));
    markers.update("/C", false);
    markers.dispose();
    await flush();
    expect(onChange).toHaveBeenLastCalledWith(new Map());
  });
});
