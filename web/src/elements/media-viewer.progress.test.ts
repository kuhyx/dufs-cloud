import { afterEach, describe, it, expect, vi } from "vitest";
import { fireEvent } from "@testing-library/dom";
import type { ProgressApi } from "../lib/playback-progress.ts";
import { WARN_MS } from "./media-viewer.ts";
import { installDashFakes } from "../test/dash-player-fixtures.ts";
import { open, query, resetViewer } from "../test/viewer-fixtures.ts";

vi.mock("jassub", async () => ({
  default: (await import("../test/fake-jassub.ts")).FakeJassub,
}));

installDashFakes();

afterEach(() => {
  resetViewer();
  vi.restoreAllMocks();
});

function fakeApi(write: ProgressApi["write"] = () => Promise.resolve()) {
  return {
    read: vi.fn<ProgressApi["read"]>(() => Promise.resolve(null)),
    write: vi.fn<ProgressApi["write"]>(write),
    list: vi.fn<ProgressApi["list"]>(),
  };
}

/** Give a jsdom media element a playhead the tracker can read. */
function playhead(selector: string, currentTime: number): HTMLMediaElement {
  const el = query(selector) as HTMLMediaElement;
  Object.defineProperty(el, "currentTime", { value: currentTime, writable: true });
  Object.defineProperty(el, "duration", { value: 600 });
  return el;
}

async function settle(): Promise<void> {
  for (let i = 0; i < 5; i += 1) await Promise.resolve();
}

describe("media-viewer progress", () => {
  it("tracks a video under its original path and saves on close", async () => {
    const api = fakeApi();
    const { viewer } = open("clip.mp4", { progressApi: api });
    expect(viewer.progressApi).toBe(api);
    expect(api.read).toHaveBeenCalledWith("/clip.mp4");
    await settle();
    playhead(".viewer-video", 42);
    viewer.remove();
    expect(api.write).toHaveBeenCalledWith("/clip.mp4", expect.objectContaining({ positionSec: 42 }));
  });

  it("tracks audio too", () => {
    const api = fakeApi();
    open("song.mp3", { progressApi: api });
    expect(api.read).toHaveBeenCalledWith("/song.mp3");
  });

  it("leaves images and untracked viewers alone", () => {
    const api = fakeApi();
    open("a.jpg", { progressApi: api });
    resetViewer();
    open("clip.mp4");
    expect(api.read).not.toHaveBeenCalled();
  });

  it("flashes one warning glyph per failed save and keeps playing", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => undefined);
    const api = fakeApi(() => Promise.reject(new Error("403")));
    open("clip.mp4", { progressApi: api });
    await settle();
    const video = playhead(".viewer-video", 30);
    fireEvent(video, new Event("pause"));
    await settle();
    video.currentTime = 31;
    fireEvent(video, new Event("pause"));
    await settle();
    const glyphs = document.querySelectorAll(".progress-warn");
    expect(glyphs).toHaveLength(1);
    expect(glyphs[0]).toHaveAttribute("aria-hidden", "true");
    expect(warn).toHaveBeenCalledWith("progress save failed", new Error("403"));
    expect(query(".viewer-video")).toBe(video);
    await new Promise((resolve) => {
      setTimeout(resolve, WARN_MS);
    });
    expect(query(".progress-warn")).toBeNull();
    // The close-time save in afterEach must not warn after the spy is gone.
    api.write.mockResolvedValue(undefined);
  });
});
