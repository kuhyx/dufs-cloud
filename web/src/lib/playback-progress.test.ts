import { describe, expect, it, vi } from "vitest";
import {
  createProgressApi,
  isFinished,
  parseProgress,
  progressFile,
  resumeAt,
  snapshot,
} from "./playback-progress.ts";
import { makeClient, fileAt, entry } from "../test/client-fixtures.ts";

function respond(status: number, body = ""): Response {
  return new Response(status === 204 ? null : body, { status });
}

describe("progressFile", () => {
  it("mirrors the original path under /.progress with a .json suffix", () => {
    expect(progressFile("/Media/a b.mp4")).toBe("/.progress/Media/a b.mp4.json");
    expect(progressFile("Media//x.mp3/")).toBe("/.progress/Media/x.mp3.json");
  });
});

describe("parseProgress", () => {
  it("reads a position and a finished marker", () => {
    expect(parseProgress('{"positionSec":61.5,"durationSec":600,"updatedAt":5}')).toEqual({
      positionSec: 61.5,
      durationSec: 600,
      updatedAt: 5,
    });
    expect(parseProgress('{"finished":true,"updatedAt":7}')).toEqual({ finished: true, updatedAt: 7 });
  });

  it("rejects malformed or foreign JSON", () => {
    for (const bad of ["", "nope", "null", "[]", '{"positionSec":"1","durationSec":2,"updatedAt":3}', '{"finished":false,"updatedAt":1}', '{"finished":true}', '{"finished":true,"updatedAt":"x"}', '{"positionSec":1,"durationSec":2}', '{"positionSec":1,"updatedAt":2}']) {
      expect(parseProgress(bad)).toBeNull();
    }
  });
});

describe("rules", () => {
  it("finishes at 99 % or the last 5 s, whichever comes first", () => {
    // 10 min: 99 % (594 s) comes before the last 5 s (595 s).
    expect(isFinished(593.9, 600)).toBe(false);
    expect(isFinished(594, 600)).toBe(true);
    // 100 s: the last 5 s (95 s) come before 99 % (99 s).
    expect(isFinished(94.9, 100)).toBe(false);
    expect(isFinished(95, 100)).toBe(true);
    expect(isFinished(5000, 0)).toBe(false);
    expect(isFinished(50, Number.NaN)).toBe(false);
  });

  it("never snapshots a position under 10 s", () => {
    expect(snapshot(9.9, 600, 1)).toBeNull();
    expect(snapshot(Number.NaN, 600, 1)).toBeNull();
    expect(snapshot(61.26, 600, 1)).toEqual({ positionSec: 61.3, durationSec: 600, updatedAt: 1 });
  });

  it("snapshots the end as finished and an unknown duration as 0", () => {
    expect(snapshot(599, 600, 2)).toEqual({ finished: true, updatedAt: 2 });
    expect(snapshot(42, Number.POSITIVE_INFINITY, 3)).toEqual({ positionSec: 42, durationSec: 0, updatedAt: 3 });
  });

  it("resumes at the saved second, else 0", () => {
    expect(resumeAt({ positionSec: 61.5, durationSec: 600, updatedAt: 1 })).toBe(61.5);
    expect(resumeAt({ finished: true, updatedAt: 1 })).toBe(0);
    expect(resumeAt(null)).toBe(0);
  });
});

describe("createProgressApi", () => {
  it("reads the file, tolerating 404, network errors and bad JSON", async () => {
    const fetchImpl = vi
      .fn<typeof fetch>()
      .mockResolvedValueOnce(respond(200, '{"positionSec":12,"durationSec":40,"updatedAt":1}'))
      .mockResolvedValueOnce(respond(404))
      .mockRejectedValueOnce(new Error("offline"))
      .mockResolvedValueOnce(respond(200, "garbage"));
    const api = createProgressApi(makeClient(), fetchImpl);
    expect(await api.read("/Media/a b.mp4")).toEqual({ positionSec: 12, durationSec: 40, updatedAt: 1 });
    expect(fetchImpl).toHaveBeenCalledWith("/.progress/Media/a%20b.mp4.json", {
      credentials: "same-origin",
      cache: "no-store",
    });
    expect(await api.read("/x.mp4")).toBeNull();
    expect(await api.read("/x.mp4")).toBeNull();
    expect(await api.read("/x.mp4")).toBeNull();
  });

  it("PUTs the JSON with keepalive and throws on a failed status", async () => {
    const fetchImpl = vi.fn<typeof fetch>().mockResolvedValueOnce(respond(201)).mockResolvedValueOnce(respond(403));
    const api = createProgressApi(makeClient(), fetchImpl);
    const value = { positionSec: 61, durationSec: 600, updatedAt: 9 };
    await api.write("/v.mp4", value);
    expect(fetchImpl).toHaveBeenCalledWith("/.progress/v.mp4.json", {
      method: "PUT",
      credentials: "same-origin",
      keepalive: true,
      body: JSON.stringify(value),
    });
    await expect(api.write("/v.mp4", value)).rejects.toThrow("PUT /.progress/v.mp4.json → 403");
  });

  it("lists a folder's markers with one PROPFIND plus a GET per json file", async () => {
    const list = vi.fn((dir: string) =>
      Promise.resolve([fileAt(`${dir}/a.mp4.json`), fileAt(`${dir}/b.mp3.json`), fileAt(`${dir}/stray.txt`), entry("sub", "dir")]),
    );
    const fetchImpl = vi.fn<typeof fetch>((url) =>
      Promise.resolve(
        typeof url === "string" && url.endsWith("a.mp4.json")
          ? respond(200, '{"positionSec":30,"durationSec":60,"updatedAt":1}')
          : respond(200, '{"finished":true,"updatedAt":2}'),
      ),
    );
    const api = createProgressApi(makeClient({ list }), fetchImpl);
    const got = await api.list("/Media");
    expect(list).toHaveBeenCalledWith("/.progress/Media");
    expect(fetchImpl).toHaveBeenCalledTimes(2);
    expect([...got.entries()]).toEqual([
      ["/Media/a.mp4", { positionSec: 30, durationSec: 60, updatedAt: 1 }],
      ["/Media/b.mp3", { finished: true, updatedAt: 2 }],
    ]);
  });

  it("treats a missing progress folder as no markers and skips unreadable files", async () => {
    const missing = createProgressApi(makeClient({ list: vi.fn(() => Promise.reject(new Error("404"))) }), vi.fn());
    expect((await missing.list("/")).size).toBe(0);
    const list = vi.fn(() => Promise.resolve([fileAt("/.progress/gone.mp4.json")]));
    const broken = createProgressApi(makeClient({ list }), vi.fn<typeof fetch>().mockResolvedValue(respond(404)));
    expect((await broken.list("/")).size).toBe(0);
    expect(list).toHaveBeenCalledWith("/.progress");
  });

  it("overlays this tab's newer writes so a save still in flight shows", async () => {
    const list = vi.fn(() => Promise.resolve([fileAt("/.progress/Media/a.mp4.json")]));
    const fetchImpl = vi.fn<typeof fetch>((_url, init) =>
      Promise.resolve(init?.method === "PUT" ? respond(201) : respond(200, '{"positionSec":30,"durationSec":60,"updatedAt":5}')),
    );
    const api = createProgressApi(makeClient({ list }), fetchImpl);
    await api.write("/Media/a.mp4", { positionSec: 20, durationSec: 60, updatedAt: 4 });
    await api.write("/Media/b.mp4", { finished: true, updatedAt: 6 });
    await api.write("/Other/c.mp4", { finished: true, updatedAt: 6 });
    const got = await api.list("/Media");
    expect(got.get("/Media/a.mp4")).toEqual({ positionSec: 30, durationSec: 60, updatedAt: 5 });
    expect(got.get("/Media/b.mp4")).toEqual({ finished: true, updatedAt: 6 });
    expect(got.has("/Other/c.mp4")).toBe(false);
    await api.write("/Media/a.mp4", { positionSec: 50, durationSec: 60, updatedAt: 9 });
    expect((await api.list("/Media")).get("/Media/a.mp4")).toEqual({ positionSec: 50, durationSec: 60, updatedAt: 9 });
    const offline = createProgressApi(makeClient({ list: vi.fn(() => Promise.reject(new Error("404"))) }), fetchImpl);
    await offline.write("/d.mp4", { finished: true, updatedAt: 1 });
    expect([...(await offline.list("/")).keys()]).toEqual(["/d.mp4"]);
  });
});
