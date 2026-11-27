import { afterEach, describe, expect, it, vi } from "vitest";
import { flush } from "../test/store-helpers.ts";
import { entry, fileAt } from "../test/client-fixtures.ts";
import { fire, mountGallery } from "../test/gallery-harness.ts";
import { DEFAULT_FILTER } from "../lib/filter-sort.ts";
import { installDashFakes } from "../test/dash-player-fixtures.ts";
import "./all.ts";

vi.mock("jassub", async () => ({
  default: (await import("../test/fake-jassub.ts")).FakeJassub,
}));

installDashFakes();

/** Narrow a lookup that the test needs to exist. */
function present<T>(value: T | null | undefined): T {
  if (value === null || value === undefined) throw new Error("missing element");
  return value;
}

afterEach(() => {
  vi.unstubAllGlobals();
  document.body.replaceChildren();
});

const SAVED = '{"positionSec":30,"durationSec":60,"updatedAt":1}';

function listing(path: string) {
  if (path === "/.progress") return Promise.resolve([fileAt("/.progress/clip.mp4.json")]);
  if (path === "/") return Promise.resolve([entry("Media", "dir"), fileAt("/clip.mp4"), fileAt("/pic.jpg")]);
  return Promise.resolve([fileAt(`${path}/clip.mp4`)]);
}

describe("gallery progress markers", () => {
  it("marks the folder's started files and refreshes when the viewer closes", async () => {
    const fetchImpl = vi.fn(() => Promise.resolve(new Response(SAVED)));
    vi.stubGlobal("fetch", fetchImpl);
    const list = vi.fn(listing);
    const g = await mountGallery({ list });
    await flush();
    const clip = (): Element | null | undefined =>
      [...g.main.querySelectorAll("li")].find((li) => li.textContent.includes("clip.mp4"));
    expect(clip()?.querySelector(".progress-bar > span")).toHaveAttribute("style", "width: 50%");
    expect(list.mock.calls.filter(([p]) => p === "/.progress")).toHaveLength(1);

    present(clip()?.querySelector<HTMLElement>(".tile-main")).click();
    await flush();
    const viewer = g.kid("gallery-viewer") as HTMLElement & Record<string, unknown>;
    expect(viewer.progressApi).not.toBeNull();
    expect(g.el.querySelector("media-viewer")).not.toBeNull();
    fire(viewer, "index-change", -1);
    await flush();
    expect(list.mock.calls.filter(([p]) => p === "/.progress")).toHaveLength(2);
  });

  it("shows no markers in search and filter results", async () => {
    vi.stubGlobal("fetch", vi.fn(() => Promise.resolve(new Response(SAVED))));
    const g = await mountGallery({ list: vi.fn(listing) });
    const bar = g.kid("filter-bar") as HTMLElement;
    fire(bar, "activate");
    fire(bar, "filter", { ...DEFAULT_FILTER, query: "clip" });
    await flush();
    await flush();
    const groups = g.kid("result-groups") as HTMLElement;
    expect(groups.querySelectorAll("li").length).toBeGreaterThan(0);
    expect(g.el.querySelector(".progress-bar, .done-badge")).toBeNull();
  });
});
