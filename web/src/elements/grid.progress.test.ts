import { afterEach, describe, expect, it } from "vitest";
import type { Progress } from "../lib/playback-progress.ts";
import { fileAt, makeClient, entry } from "../test/client-fixtures.ts";
import "./grid.ts";

/** Narrow a lookup that the test needs to exist. */
function present<T>(value: T | null | undefined): T {
  if (value === null || value === undefined) throw new Error("missing element");
  return value;
}

afterEach(() => {
  document.body.replaceChildren();
});

function mount(progress: ReadonlyMap<string, Progress>) {
  const grid = document.createElement("cloud-grid");
  grid.client = makeClient();
  grid.entries = [fileAt("/a.mp4"), fileAt("/b.mp3"), fileAt("/c.mp4"), fileAt("/d.mp4"), entry("Dir", "dir")];
  grid.progress = progress;
  document.body.append(grid);
  return grid;
}

const tileOf = (name: string): HTMLLIElement =>
  present([...document.querySelectorAll("li")].find((li) => li.textContent.includes(name)));

describe("cloud-grid progress markers", () => {
  it("draws a bar filled to the watched fraction, or a done glyph", () => {
    const grid = mount(
      new Map<string, Progress>([
        ["/a.mp4", { positionSec: 30, durationSec: 60, updatedAt: 1 }],
        ["/b.mp3", { finished: true, updatedAt: 1 }],
        ["/c.mp4", { positionSec: 30, durationSec: 0, updatedAt: 1 }],
      ]),
    );
    const bar = tileOf("a.mp4").querySelector(".progress-bar");
    expect(bar).toHaveAttribute("aria-hidden", "true");
    expect(bar?.firstElementChild).toHaveAttribute("style", "width: 50%");
    expect(tileOf("a.mp4").querySelector(".done-badge")).toBeNull();
    const done = tileOf("b.mp3").querySelector(".tile-preview .done-badge");
    expect(done).toHaveTextContent("✓");
    expect(tileOf("b.mp3").querySelector(".progress-bar")).toBeNull();
    for (const name of ["c.mp4", "d.mp4", "Dir"]) {
      expect(tileOf(name).querySelector(".progress-bar, .done-badge")).toBeNull();
    }
    expect(grid.progress.size).toBe(3);
  });

  it("updates in place and clears when the progress goes away", () => {
    const grid = mount(new Map([["/a.mp4", { positionSec: 30, durationSec: 60, updatedAt: 1 }]]));
    const bar = tileOf("a.mp4").querySelector(".progress-bar");
    grid.selected = new Set(["/a.mp4"]);
    expect(tileOf("a.mp4").querySelector(".progress-bar")).toBe(bar);
    grid.progress = new Map([["/a.mp4", { positionSec: 90, durationSec: 60, updatedAt: 2 }]]);
    expect(tileOf("a.mp4").querySelectorAll(".progress-bar")).toHaveLength(1);
    expect(tileOf("a.mp4").querySelector(".progress-bar > span")).toHaveAttribute("style", "width: 100%");
    grid.progress = new Map([["/a.mp4", { finished: true, updatedAt: 3 }]]);
    expect(tileOf("a.mp4").querySelector(".progress-bar")).toBeNull();
    expect(tileOf("a.mp4").querySelector(".done-badge")).not.toBeNull();
    grid.progress = new Map();
    expect(tileOf("a.mp4").querySelector(".progress-bar, .done-badge")).toBeNull();
    expect(tileOf("a.mp4").dataset.progress).toBeUndefined();
  });
});
