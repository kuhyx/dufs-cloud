// Ad blockers' social lists hide .share-body, .share-head, #share-links and
// many more on every site, so a page built with such names is blank for anyone
// who uses one (kuhy's own share link was, 2027-01-02). Use sv- (share viewer)
// and sd- (share dialog) instead.
import { describe, expect, it } from "vitest";

const sources = import.meta.glob<string>(["./**/*.{ts,css,astro}", "!./**/*.test.ts"], {
  query: "?raw",
  import: "default",
  eager: true,
});

/** share-* classes and ids: in a selector, or in a class/id value. */
function shareNames(path: string, text: string): string[] {
  const code = text.replaceAll(/\/\*[\s\S]*?\*\/|^\s*\/\/.*$/gm, "");
  if (path.endsWith(".css")) return code.match(/[.#]share-[\w-]+/g) ?? [];
  const values = code.match(/\b(?:class|className|id)\s*[:=]\s*["'`][^"'`]*/g) ?? [];
  return values.flatMap((v) => v.match(/(?<![\w-])share-[\w-]+/g) ?? []);
}

describe("names ad blockers hide", () => {
  it("finds them in a style and in markup", () => {
    expect(shareNames("a.css", ".share-body { }")).toEqual([".share-body"]);
    expect(shareNames("a.ts", 'h("p", { class: "btn share-bar" })')).toEqual(["share-bar"]);
  });

  it("are not used for any class or id", () => {
    const found = Object.entries(sources).flatMap(([p, t]) => shareNames(p, t).map((n) => `${p}: ${n}`));
    expect(Object.keys(sources).length).toBeGreaterThan(10);
    expect(found).toEqual([]);
  });
});
