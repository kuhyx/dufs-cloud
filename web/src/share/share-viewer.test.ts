import { beforeAll, describe, expect, it, vi } from "vitest";
import { stubDialog } from "../test/dialog-stub.ts";
import { flush } from "../test/store-helpers.ts";
import type { Place, ShareApi, SharedEntry, ShareInfo } from "./share-api.ts";
import { previewOf, ShareViewer } from "./share-viewer.ts";

const dir = (name: string): SharedEntry => ({ name, kind: "dir", size: 0, mtime: 0 });
const file = (name: string): SharedEntry => ({ name, kind: "file", size: 2048, mtime: 0 });

function fakeApi(info: ShareInfo | null, lists: Record<string, SharedEntry[]> = {}): ShareApi {
  const key = (p: Place): string => [p.index, ...p.rel].join("/");
  return {
    info: vi.fn(() => Promise.resolve(info)),
    list: vi.fn((p: Place) => Promise.resolve(lists[key(p)] ?? [])),
    rawUrl: (p, dl = false) => `/raw/${key(p)}${dl ? "?dl=1" : ""}`,
    thumbUrl: (p) => `/thumb/${key(p)}`,
    zipUrl: (p) => `/zip/${key(p)}`,
  };
}

async function mount(api: ShareApi): Promise<ShareViewer> {
  const v = new ShareViewer();
  v.api = api;
  document.body.replaceChildren(v);
  await flush();
  await flush();
  return v;
}

const names = (v: ShareViewer): string[] =>
  [...v.querySelectorAll(".sv-name")].map((n) => n.textContent);

describe("share-viewer", () => {
  beforeAll(stubDialog);

  it("shows a dead link as an alert", async () => {
    const v = await mount(fakeApi(null));
    expect(v.querySelector("[role=alert]")?.getAttribute("aria-label")).toMatch(/expired/);
  });

  it("opens a single shared folder, walks in and back, with no way up from the top", async () => {
    const info = { items: [{ ...dir("Trip"), index: 0 }], expiresAt: null };
    const api = fakeApi(info, { "0": [dir("Day1"), file("a.jpg")], "0/Day1": [file("b.mp4")] });
    const v = await mount(api);
    expect(names(v)).toEqual(["Day1", "a.jpg"]);
    expect(v.querySelector("[aria-label=Up]")).toBeNull();
    expect(v.querySelector("a[aria-label='Download all as zip']")?.getAttribute("href")).toBe("/zip/0");
    v.querySelector<HTMLButtonElement>(".sv-open")?.click();
    await flush();
    expect(names(v)).toEqual(["b.mp4"]);
    v.querySelector<HTMLButtonElement>("[aria-label=Up]")?.click();
    await flush();
    expect(names(v)).toEqual(["Day1", "a.jpg"]);
    expect(v.querySelector("[aria-label=Up]")).toBeNull();
  });

  it("goes up from a folder to the list when several items are shared", async () => {
    const items = [{ ...dir("Trip"), index: 0 }, { ...file("c.txt"), index: 1 }];
    const v = await mount(fakeApi({ items, expiresAt: null }, { "0": [file("a.jpg")] }));
    expect(v.querySelector("[aria-label=Up]")).toBeNull();
    v.querySelector<HTMLButtonElement>(".sv-open")?.click();
    await flush();
    expect(names(v)).toEqual(["a.jpg"]);
    v.querySelector<HTMLButtonElement>("[aria-label=Up]")?.click();
    await flush();
    await flush();
    expect(names(v)).toEqual(["Trip", "c.txt"]);
  });

  it("previews a single shared file at once and closes it", async () => {
    const v = await mount(fakeApi({ items: [{ ...file("pic.png"), index: 0 }], expiresAt: 1 }));
    const dialog = v.querySelector("dialog");
    expect(dialog?.open).toBe(true);
    expect(dialog?.querySelector("img.sv-media")?.getAttribute("src")).toBe("/raw/0");
    v.querySelector<HTMLButtonElement>("[aria-label=Close]")?.click();
    expect(dialog?.open).toBe(false);
    v.preview({ index: 0, rel: [] }, "pic.png");
    dialog?.dispatchEvent(new MouseEvent("click"));
    expect(dialog?.open).toBe(false);
    dialog?.dispatchEvent(new Event("close"));
    expect(dialog?.childElementCount).toBe(0);
  });

  it("lists several items, with thumbnails that fall back", async () => {
    const items = [{ ...file("a.jpg"), index: 0 }, { ...file("b.mp4"), index: 1 }, { ...file("c.txt"), index: 2 }];
    const v = await mount(fakeApi({ items, expiresAt: null }));
    expect(names(v)).toEqual(["a.jpg", "b.mp4", "c.txt"]);
    const [img, vid] = [...v.querySelectorAll<HTMLImageElement>(".sv-thumb")];
    img?.dispatchEvent(new Event("error"));
    expect(img?.getAttribute("src")).toBe("/raw/0");
    img?.dispatchEvent(new Event("error"));
    vid?.dispatchEvent(new Event("error"));
    expect(v.querySelectorAll(".sv-thumb")).toHaveLength(0);
    vi.stubGlobal("fetch", vi.fn(() => Promise.resolve(new Response("t"))));
    v.querySelectorAll<HTMLButtonElement>(".sv-open")[2]?.click();
    v.querySelectorAll<HTMLButtonElement>(".sv-open")[2]?.click();
    expect(v.querySelector("dialog pre")).not.toBeNull();
    vi.unstubAllGlobals();
  });

  it("picks a preview per file type", async () => {
    vi.stubGlobal("fetch", vi.fn(() => Promise.resolve(new Response("hello"))));
    const api = fakeApi(null);
    const at = { index: 0, rel: [] };
    expect(previewOf(api, at, "v.mp4").tagName).toBe("VIDEO");
    expect(previewOf(api, at, "s.mp3").tagName).toBe("AUDIO");
    expect(previewOf(api, at, "d.pdf").tagName).toBe("IFRAME");
    expect(previewOf(api, at, "x.bin").getAttribute("href")).toBe("/raw/0?dl=1");
    const pre = previewOf(api, at, "n.txt");
    await flush();
    await flush();
    expect(pre.textContent).toBe("hello");
    vi.unstubAllGlobals();
  });
});
