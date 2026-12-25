import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { screen } from "@testing-library/dom";
import userEvent from "@testing-library/user-event";
import type { ShareClient, ShareLink } from "../api/share-client.ts";
import { stubDialog } from "../test/dialog-stub.ts";
import { flush } from "../test/store-helpers.ts";
import { expiryText, LIFETIMES, ShareDialog } from "./share-dialog.ts";

beforeAll(stubDialog);
afterEach(() => {
  document.body.replaceChildren();
  vi.unstubAllGlobals();
});

const live: ShareLink = { id: "a", paths: ["/Media/pic.jpg", "/Docs"], createdAt: 0, expiresAt: null };
const timed: ShareLink = { id: "b", paths: ["/x"], createdAt: 0, expiresAt: new Date(2026, 0, 2, 3, 4).getTime() };

function fakeShares(links: ShareLink[] = [live]): ShareClient {
  return {
    create: vi.fn((paths: readonly string[], ttl: number | null) =>
      Promise.resolve({ id: "n", paths: [...paths], createdAt: 0, expiresAt: ttl, url: "https://c/_s/tok" })),
    list: vi.fn(() => Promise.resolve(links)),
    revoke: vi.fn(() => Promise.resolve()),
  };
}

async function mount(paths: readonly string[], shares: ShareClient | null = fakeShares()): Promise<ShareDialog> {
  const el = new ShareDialog();
  el.shares = shares;
  el.paths = paths;
  document.body.append(el);
  await flush();
  return el;
}

describe("share-dialog", () => {
  it("formats expiry", () => {
    expect(expiryText(null)).toBe("∞");
    expect(expiryText(timed.expiresAt)).toBe("2026-01-02 03:04");
    expect(LIFETIMES.map(([g]) => g)).toEqual(["1h", "1d", "7d", "30d", "∞"]);
  });

  it("creates a link, copies it and lists the live links", async () => {
    const writeText = vi.fn(() => Promise.resolve());
    vi.stubGlobal("navigator", { clipboard: { writeText } });
    const shares = fakeShares([live, timed]);
    await mount(["/Media/pic.jpg"], shares);
    expect(screen.getByRole("dialog", { name: "Share links" })).toHaveTextContent(/^🔗 pic\.jpg/);
    expect(screen.getAllByRole("listitem").map((li) => li.textContent)).toEqual([
      "/Media/pic.jpg, /Docs⏳ ∞🗑",
      "/x⏳ 2026-01-02 03:04🗑",
    ]);
    await userEvent.click(screen.getByRole("button", { name: "7 days" }));
    expect(shares.create).toHaveBeenCalledWith(["/Media/pic.jpg"], 7 * 86_400);
    expect(screen.getByRole<HTMLInputElement>("textbox", { name: "Share link" }).value).toBe("https://c/_s/tok");
    expect(shares.list).toHaveBeenCalledTimes(2);
    const copy = screen.getByRole("button", { name: "Copy link" });
    await userEvent.click(copy);
    expect(writeText).toHaveBeenCalledWith("https://c/_s/tok");
    expect(copy).toHaveTextContent("✓");
  });

  it("says when copying fails, leaving the link selected", async () => {
    vi.stubGlobal("navigator", { clipboard: { writeText: () => Promise.reject(new Error("denied")) } });
    await mount(["/a", "/b"]);
    expect(screen.getByRole("dialog")).toHaveTextContent(/^🔗 2/);
    await userEvent.click(screen.getByRole("button", { name: "Never expires" }));
    await userEvent.click(screen.getByRole("button", { name: "Copy link" }));
    expect(screen.getByRole("alert")).toHaveAccessibleName(/Could not copy/);
  });

  it("manages links only when nothing is to be shared, and revokes", async () => {
    const shares = fakeShares();
    const el = await mount([], shares);
    expect(el.querySelector<HTMLElement>(".share-lifetimes")?.hidden).toBe(true);
    await userEvent.click(screen.getByRole("button", { name: "Revoke link" }));
    expect(shares.revoke).toHaveBeenCalledWith("a");
    expect(shares.list).toHaveBeenCalledTimes(2);
  });

  it("reports failures to create, list and revoke", async () => {
    const shares = fakeShares();
    vi.mocked(shares.create).mockRejectedValue(new Error("403"));
    vi.mocked(shares.revoke).mockRejectedValue(new Error("500"));
    await mount(["/a"], shares);
    await userEvent.click(screen.getByRole("button", { name: "1 hour" }));
    expect(screen.getByRole("alert")).toHaveAccessibleName("Could not create the link");
    expect(screen.getByRole("alert")).toHaveTextContent("⚠");
    await userEvent.click(screen.getByRole("button", { name: "Revoke link" }));
    expect(screen.getByRole("alert")).toHaveAccessibleName("Could not revoke the link");
    vi.mocked(shares.list).mockRejectedValue(new Error("401"));
    document.body.replaceChildren();
    await mount(["/a"], shares);
    expect(screen.getByRole("alert")).toHaveAccessibleName("Could not load the shared links");
  });

  it("does nothing without a client and emits close", async () => {
    const el = await mount(["/a"], null);
    const onClose = vi.fn();
    el.addEventListener("close", onClose);
    await userEvent.click(screen.getByRole("button", { name: "1 day" }));
    expect(screen.queryByRole("textbox")).toBeNull();
    await userEvent.click(screen.getByRole("button", { name: "Close" }));
    el.querySelector("dialog")?.dispatchEvent(new MouseEvent("click", { clientX: -1, clientY: -1 }));
    el.remove();
    document.body.append(el);
    expect(el.querySelectorAll("dialog")).toHaveLength(1);
    expect(onClose).toHaveBeenCalledTimes(2);
  });
});
