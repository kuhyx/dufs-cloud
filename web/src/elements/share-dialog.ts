// <share-dialog> props: shares (ShareClient), paths (what to share; empty =
// only manage the existing links). Events: close.
// Icon-only like the rest: a lifetime row (1h … ∞) makes the link, which shows
// in a read-only field with a copy button; below, the live links, each with
// its paths, its expiry and a revoke button.
import type { CreatedShare, ShareClient, ShareLink } from "../api/share-client.ts";
import { basename } from "../lib/paths.ts";
import { h } from "./dom.ts";
import { define, emit } from "./element-kit.ts";
import { modal, showModal } from "./modal.ts";

/** Link lifetimes: painted short form, spoken form, seconds (null = never). */
export const LIFETIMES: readonly (readonly [string, string, number | null])[] = [
  ["1h", "1 hour", 3600],
  ["1d", "1 day", 86_400],
  ["7d", "7 days", 7 * 86_400],
  ["30d", "30 days", 30 * 86_400],
  ["∞", "Never expires", null],
];

const pad = (n: number): string => String(n).padStart(2, "0");

/** "2026-12-13 14:05" in local time, or ∞ for a link that never expires. */
export function expiryText(ms: number | null): string {
  if (ms === null) return "∞";
  const d = new Date(ms);
  return `${String(d.getFullYear())}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export class ShareDialog extends HTMLElement {
  shares: ShareClient | null = null;
  paths: readonly string[] = [];
  readonly #subject = h("span", { class: "share-subject" });
  readonly #made = h("div", { class: "share-made" });
  readonly #error = h("p", { class: "share-error", role: "alert" });
  readonly #links = h("ul", { class: "share-links", "aria-label": "Shared links" });
  readonly #lifetimes = h("div", { class: "share-lifetimes", role: "group", "aria-label": "Create a link valid for" });
  readonly #dialog = modal(
    "dialog share-dialog",
    () => {
      emit(this, "close");
    },
    true,
    h("p", { class: "prompt-heading" }, h("span", { "aria-hidden": "true" }, "🔗 "), this.#subject),
    this.#lifetimes,
    this.#made,
    this.#error,
    this.#links,
    h(
      "div",
      { class: "actions dialog-actions" },
      h("button", { type: "button", class: "icon-btn", "aria-label": "Close", onclick: () => {
        emit(this, "close");
      } }, "✕"),
    ),
  );

  constructor() {
    super();
    this.#dialog.setAttribute("aria-label", "Share links");
    for (const [glyph, label, ttl] of LIFETIMES) {
      this.#lifetimes.append(h("button", { type: "button", "aria-label": label, onclick: () => {
        void this.#create(ttl);
      } }, glyph));
    }
  }

  connectedCallback(): void {
    if (!this.contains(this.#dialog)) this.append(this.#dialog);
    const one = this.paths.length === 1 ? this.paths[0] : undefined;
    this.#subject.replaceChildren(one === undefined ? String(this.paths.length || "") : basename(one));
    this.#lifetimes.hidden = this.paths.length === 0;
    showModal(this, this.#dialog);
    void this.#refresh();
  }

  disconnectedCallback(): void {
    this.#dialog.close();
  }

  #fail(spoken: string): void {
    this.#error.setAttribute("aria-label", spoken);
    this.#error.replaceChildren("⚠");
  }

  async #create(ttl: number | null): Promise<void> {
    if (this.shares === null) return;
    this.#error.replaceChildren();
    try {
      this.#showMade(await this.shares.create(this.paths, ttl));
    } catch {
      this.#fail("Could not create the link");
      return;
    }
    await this.#refresh();
  }

  #showMade(made: CreatedShare): void {
    const field = h("input", { type: "text", readonly: true, class: "prompt-input share-url", "aria-label": "Share link" });
    field.value = made.url;
    const copy = h("button", { type: "button", class: "icon-btn is-on", "aria-label": "Copy link" }, "📋");
    copy.addEventListener("click", () => {
      field.select();
      navigator.clipboard.writeText(made.url).then(
        () => {
          copy.replaceChildren("✓");
        },
        () => {
          this.#fail("Could not copy: the link is selected, copy it by hand");
        },
      );
    });
    this.#made.replaceChildren(field, copy);
    field.select();
  }

  async #refresh(): Promise<void> {
    const shares = this.shares;
    if (shares === null) return;
    let links: ShareLink[];
    try {
      links = await shares.list();
    } catch {
      this.#fail("Could not load the shared links");
      return;
    }
    this.#links.replaceChildren(...links.map((l) => this.#row(shares, l)));
  }

  #row(shares: ShareClient, link: ShareLink): HTMLLIElement {
    const revoke = h("button", { type: "button", class: "btn-danger btn-small", "aria-label": "Revoke link" }, "🗑");
    revoke.addEventListener("click", () => {
      void this.#revoke(shares, link.id);
    });
    return h(
      "li",
      { class: "list-row share-link" },
      h("span", { class: "share-paths" }, link.paths.join(", ")),
      h("span", { class: "share-expiry", "aria-label": link.expiresAt === null ? "Never expires" : "Expires" },
        "⏳ ", expiryText(link.expiresAt)),
      revoke,
    );
  }

  async #revoke(shares: ShareClient, id: string): Promise<void> {
    try {
      await shares.revoke(id);
    } catch {
      this.#fail("Could not revoke the link");
      return;
    }
    await this.#refresh();
  }
}

define("share-dialog", ShareDialog);
