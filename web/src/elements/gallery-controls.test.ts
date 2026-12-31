import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { fireEvent, screen } from "@testing-library/dom";
import { GalleryControls } from "./gallery-controls.ts";

function mount(props: Partial<Record<string, unknown>> = {}): {
  bar: GalleryControls;
  events: { type: string; detail: unknown }[];
} {
  const bar = document.createElement("gallery-controls");
  Object.assign(bar, props);
  const events: { type: string; detail: unknown }[] = [];
  for (const type of ["go", "new-folder", "shares", "upload-picked"]) {
    bar.addEventListener(type, (e) => {
      events.push({ type, detail: (e as CustomEvent).detail });
    });
  }
  document.body.append(bar);
  return { bar, events };
}

beforeEach(() => {
  localStorage.clear();
});

afterEach(() => {
  document.body.replaceChildren();
});

describe("gallery-controls", () => {
  it("renders breadcrumbs and emits go", () => {
    expect(customElements.get("gallery-controls")).toBe(GalleryControls);
    const { bar, events } = mount({ path: "/Media/2026" });
    expect(bar.path).toBe("/Media/2026");
    const nav = screen.getByRole("navigation", { name: "Breadcrumb" });
    expect([...nav.querySelectorAll(".crumb")].map((c) => c.textContent)).toEqual([
      "⌂",
      "Media",
      "2026",
    ]);
    expect(screen.getByRole("button", { name: "Cloud" })).toHaveTextContent("⌂");
    expect(nav.querySelectorAll(".crumb-sep")).toHaveLength(2);
    fireEvent.click(screen.getByRole("button", { name: "Media" }));
    expect(events).toEqual([{ type: "go", detail: "/Media" }]);
  });

  it("shows the busy note only while busy", () => {
    const { bar } = mount();
    expect(bar.busy).toBeNull();
    expect(document.querySelector(".busy")).toBeNull();
    bar.busy = { kind: "move", spoken: "Moving 2 item(s)…", count: "2" };
    const note = screen.getByRole("status", { name: "Moving 2 item(s)…" });
    expect(note).toHaveClass("busy");
    expect(note.querySelector("progress")).not.toBeNull();
    expect(note).toHaveTextContent("➜📁2");
    bar.busy = null;
    expect(document.querySelector(".busy")).toBeNull();
  });

  it("paints a failure as a red warning with the content name, no bar", () => {
    const { bar } = mount();
    bar.busy = { kind: "failed", spoken: "1 of 2 failed: a.txt", count: "1/2", name: "a.txt" };
    const note = screen.getByRole("status", { name: "1 of 2 failed: a.txt" });
    expect(note).toHaveClass("busy-error");
    expect(note.querySelector("progress")).toBeNull();
    expect(note).toHaveTextContent("⚠1/2a.txt");
  });

  it("emits new-folder and shares", () => {
    const { events } = mount();
    fireEvent.click(screen.getByRole("button", { name: "New folder" }));
    fireEvent.click(screen.getByRole("button", { name: "Shared links" }));
    expect(events).toEqual([{ type: "new-folder", detail: null }, { type: "shares", detail: null }]);
  });

  it("Upload opens the hidden picker and reports the picked files", () => {
    const { events } = mount();
    const input = screen.getByRole("button", { name: "Upload" }).nextElementSibling as HTMLInputElement;
    expect(input.type).toBe("file");
    expect(input).toHaveAttribute("hidden");
    expect(input).toHaveAttribute("multiple");
    const click = vi.spyOn(input, "click");
    fireEvent.click(screen.getByRole("button", { name: "Upload" }));
    expect(click).toHaveBeenCalled();
    const file = new File(["x"], "a.txt");
    Object.defineProperty(input, "files", { value: [file], configurable: true });
    fireEvent.change(input);
    expect(events).toEqual([{ type: "upload-picked", detail: [file] }]);
    expect(input.value).toBe("");
  });

  it("the completion sound is on by default and persists the opt-out", () => {
    mount();
    const box = screen.getByLabelText<HTMLInputElement>("Completion sound");
    expect(box.checked).toBe(true);
    fireEvent.click(box);
    expect(localStorage.getItem("completion-sound")).toBe("false");
    fireEvent.click(box);
    expect(localStorage.getItem("completion-sound")).toBe("true");
  });

  it("reads a stored opt-out", () => {
    localStorage.setItem("completion-sound", "false");
    mount();
    expect(screen.getByLabelText<HTMLInputElement>("Completion sound").checked).toBe(false);
  });

  it("draws no header, only the breadcrumbs and the page actions", () => {
    const { bar } = mount({ path: "/Media" });
    bar.remove();
    document.body.append(bar);
    expect(bar.querySelector("header")).toBeNull();
    expect([...bar.children].map((c) => c.className)).toEqual(["crumbs", "page-actions"]);
  });

  it("shows the breadcrumbs only below the root", () => {
    const { bar } = mount();
    const nav = bar.querySelector<HTMLElement>("nav.crumbs");
    expect(nav?.hidden).toBe(true);
    bar.path = "/Media";
    expect(nav?.hidden).toBe(false);
  });
});
