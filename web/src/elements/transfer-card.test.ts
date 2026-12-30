import { describe, it, expect, vi, afterEach } from "vitest";
import { screen } from "@testing-library/dom";
import userEvent from "@testing-library/user-event";
import { TransferCard } from "./transfer-card.ts";

afterEach(() => {
  document.body.replaceChildren();
});

function mount(): TransferCard {
  const card = new TransferCard();
  card.progress = { kind: "upload", index: 2, total: 5, name: "clip.mp4", done: 50, size: 200 };
  document.body.append(card);
  return card;
}

describe("transfer-card", () => {
  it("renders both lines, a determinate bar, and fires Cancel", async () => {
    const card = mount();
    expect(screen.getByRole("status")).toHaveClass("list-row");
    expect(screen.getByRole("status").parentElement).toHaveClass("card");
    expect(screen.getByLabelText("Uploading 2/5 · clip.mp4")).toHaveTextContent("⭱ 2/5 · clip.mp4");
    expect(screen.getByText("25 % · 50 B / 200 B")).toBeInTheDocument();
    expect(screen.getByRole("progressbar")).toHaveAttribute("value", "0.25");
    const onCancel = vi.fn();
    card.addEventListener("cancel", onCancel);
    await userEvent.click(screen.getByRole("button", { name: "Cancel" }));
    expect(onCancel).toHaveBeenCalledTimes(1);
  });

  it("switches to an indeterminate bar when the size is unknown", () => {
    const card = mount();
    const next = { kind: "download", index: 1, total: 1, name: "x", done: 7, size: 0 } as const;
    card.progress = next;
    expect(card.progress).toBe(next);
    expect(screen.getByRole("progressbar")).not.toHaveAttribute("value");
    expect(screen.getByText("7 B")).toBeInTheDocument();
    expect(screen.getByLabelText("Downloading 1/1 · x")).toHaveTextContent("⭳ 1/1 · x");
  });

  it("keeps the last render when progress clears, and renders once", () => {
    const card = mount();
    card.progress = null;
    document.body.append(card);
    expect(card.progress).toBeNull();
    expect(card.querySelectorAll(".list-row")).toHaveLength(1);
    expect(screen.getByLabelText("Uploading 2/5 · clip.mp4")).toBeInTheDocument();
  });
});
