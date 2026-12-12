import { describe, expect, it, vi } from "vitest";
import { createShareApi, tokenFromPath } from "./share-api.ts";

const TOKEN = "a".repeat(43);

describe("share-api", () => {
  it("reads the token from the page path", () => {
    expect(tokenFromPath(`/_s/${TOKEN}`)).toBe(TOKEN);
    expect(tokenFromPath(`/_s/${TOKEN}/`)).toBe(TOKEN);
    expect(tokenFromPath("/_s/short")).toBeNull();
    expect(tokenFromPath(`/x/${TOKEN}`)).toBeNull();
  });

  it("builds encoded URLs under the token", () => {
    const api = createShareApi(TOKEN, vi.fn());
    const place = { index: 1, rel: ["a b", "c#.jpg"] };
    expect(api.rawUrl(place)).toBe(`/_s/${TOKEN}/raw/1/a%20b/c%23.jpg`);
    expect(api.rawUrl(place, true)).toBe(`/_s/${TOKEN}/raw/1/a%20b/c%23.jpg?dl=1`);
    expect(api.thumbUrl({ index: 0, rel: [] })).toBe(`/_s/${TOKEN}/thumb/0`);
    expect(api.zipUrl({ index: 0, rel: ["d"] })).toBe(`/_s/${TOKEN}/zip/0/d`);
  });

  it("fetches info (null for a dead link) and listings", async () => {
    const info = { items: [], expiresAt: null };
    const fetchImpl = vi
      .fn()
      .mockResolvedValueOnce(Response.json(info))
      .mockResolvedValueOnce(new Response("", { status: 404 }))
      .mockResolvedValueOnce(Response.json([{ name: "x" }]))
      .mockResolvedValueOnce(new Response("", { status: 404 }));
    const api = createShareApi(TOKEN, fetchImpl);
    expect(await api.info()).toEqual(info);
    expect(await api.info()).toBeNull();
    expect(await api.list({ index: 0, rel: [] })).toEqual([{ name: "x" }]);
    await expect(api.list({ index: 0, rel: [] })).rejects.toThrow("list -> 404");
    expect(fetchImpl).toHaveBeenCalledWith(`/_s/${TOKEN}/list/0`);
  });
});
