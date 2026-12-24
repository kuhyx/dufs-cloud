import { describe, it, expect } from "vitest";
import { driveLinkTarget, isDriveLink } from "./drive-link.ts";

const page = (url: string): string =>
  `<html><head><meta http-equiv="refresh" content="0; url=${url}" /></head><body>Loading <a href="${url}">Plan</a></body></html>`;

describe("drive links", () => {
  it("knows a link page by its name", () => {
    expect(isDriveLink("Plan.link.html")).toBe(true);
    expect(isDriveLink("index.html")).toBe(false);
  });

  it("reads the Google address out of the page", () => {
    expect(driveLinkTarget(page("https://docs.google.com/document/d/1/edit?a=1&amp;b=2")))
      .toBe("https://docs.google.com/document/d/1/edit?a=1&b=2");
  });

  it("refuses any other address", () => {
    expect(driveLinkTarget(page("https://docs.google.com.evil.example/"))).toBeNull();
    expect(driveLinkTarget(page("http://docs.google.com/"))).toBeNull();
    expect(driveLinkTarget(page("javascript:alert(1)"))).toBeNull();
    expect(driveLinkTarget("no link")).toBeNull();
  });
});
