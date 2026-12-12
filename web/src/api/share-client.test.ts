import { describe, expect, it, vi } from "vitest";
import { createShareClient } from "./share-client.ts";

const link = { id: "abc", paths: ["/a"], createdAt: 1, expiresAt: null };

describe("share-client", () => {
  it("creates a link with an absolute URL", async () => {
    const fetchImpl = vi.fn(() => Promise.resolve(Response.json({ ...link, url: "/_s/tok" }, { status: 201 })));
    const made = await createShareClient(fetchImpl, "https://cloud.example").create(["/a"], 3600);
    expect(made).toEqual({ ...link, url: "https://cloud.example/_s/tok" });
    expect(fetchImpl).toHaveBeenCalledWith("/_s/api/shares", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ paths: ["/a"], ttlSeconds: 3600 }),
    });
  });

  it("lists and revokes, and throws on a refusal", async () => {
    const fetchImpl = vi
      .fn()
      .mockResolvedValueOnce(Response.json([link]))
      .mockResolvedValueOnce(new Response(null, { status: 204 }))
      .mockResolvedValueOnce(new Response("", { status: 403 }));
    const shares = createShareClient(fetchImpl);
    expect(await shares.list()).toEqual([link]);
    await shares.revoke("a/b");
    expect(fetchImpl).toHaveBeenLastCalledWith("/_s/api/shares/a%2Fb", { method: "DELETE", credentials: "same-origin" });
    await expect(shares.create(["/Media"], null)).rejects.toThrow("POST /_s/api/shares → 403");
  });
});
