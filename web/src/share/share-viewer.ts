// <share-viewer>: what someone who holds a share link sees. Folders open in
// place, files preview in place (image, video, audio, PDF, text) and every
// entry has a download. Glyphs paint; the words are aria-labels, as in the
// gallery.
import { h } from "../elements/dom.ts";
import { humanSize, isAudio, isImage, isPdf, isText, isVideo } from "../lib/paths.ts";
import type { Place, ShareApi, SharedEntry, ShareInfo } from "./share-api.ts";

type Shown = { kind: "items"; info: ShareInfo } | { kind: "dir"; place: Place; entries: SharedEntry[] };

export function previewOf(api: ShareApi, place: Place, name: string): HTMLElement {
  const src = api.rawUrl(place);
  if (isImage(name)) return h("img", { class: "share-media", src, alt: name });
  if (isVideo(name)) return h("video", { class: "share-media", src, controls: true, autoplay: true });
  if (isAudio(name)) return h("audio", { src, controls: true, autoplay: true });
  if (isPdf(name)) return h("iframe", { class: "share-media share-pdf", src, title: name });
  if (isText(name)) {
    const pre = h("pre", { class: "share-text" });
    void fetch(src).then(async (r) => {
      pre.textContent = await r.text();
    });
    return pre;
  }
  return h("a", { class: "btn-primary btn-big share-big", href: api.rawUrl(place, true), "aria-label": `Download ${name}` }, "⭳");
}

export class ShareViewer extends HTMLElement {
  api!: ShareApi;
  readonly #body = h("main", { class: "share-body" });
  readonly #overlay = h("dialog", { class: "overlay share-overlay", "aria-label": "Preview" });

  connectedCallback(): void {
    this.append(this.#body, this.#overlay);
    this.#overlay.addEventListener("click", (e) => {
      if (e.target === this.#overlay) this.#overlay.close();
    });
    void this.start();
  }

  async start(): Promise<void> {
    const info = await this.api.info();
    if (info === null) {
      this.#body.replaceChildren(
        h("p", { class: "share-dead", role: "alert", "aria-label": "This link has expired or does not exist" }, "⌛🔗"),
      );
      return;
    }
    const only = info.items.length === 1 ? info.items[0] : undefined;
    if (only?.kind === "dir") await this.open({ index: only.index, rel: [] });
    else this.#render({ kind: "items", info });
    if (only?.kind === "file") this.preview({ index: only.index, rel: [] }, only.name);
  }

  async open(place: Place): Promise<void> {
    const entries = await this.api.list(place);
    this.#render({ kind: "dir", place, entries });
  }

  preview(place: Place, name: string): void {
    const close = h("button", { type: "button", class: "icon-btn on-image", "aria-label": "Close", onclick: () => { this.#overlay.close(); } }, "✕");
    const save = h("a", { class: "icon-btn on-image", href: this.api.rawUrl(place, true), "aria-label": `Download ${name}` }, "⭳");
    this.#overlay.replaceChildren(
      h("div", { class: "share-preview" }, h("div", { class: "share-bar" }, h("span", {}, name), save, close),
        previewOf(this.api, place, name)),
    );
    this.#overlay.addEventListener("close", () => { this.#overlay.replaceChildren(); }, { once: true });
    if (!this.#overlay.open) this.#overlay.showModal();
  }

  #render(shown: Shown): void {
    const rows =
      shown.kind === "items"
        ? shown.info.items.map((it) => this.#tile({ index: it.index, rel: [] }, it))
        : shown.entries.map((e) => this.#tile({ index: shown.place.index, rel: [...shown.place.rel, e.name] }, e));
    const head: HTMLElement[] = [];
    if (shown.kind === "dir") {
      const { place } = shown;
      head.push(
        h("button", { type: "button", class: "icon-btn", "aria-label": "Up", onclick: () => void this.#up(place) }, "⬆"),
        h("a", { class: "icon-btn", href: this.api.zipUrl(place), "aria-label": "Download all as zip" }, "🗜"),
      );
    }
    this.#body.replaceChildren(h("nav", { class: "share-head" }, ...head), h("ul", { class: "share-grid" }, ...rows));
  }

  async #up(place: Place): Promise<void> {
    if (place.rel.length > 0) {
      await this.open({ index: place.index, rel: place.rel.slice(0, -1) });
      return;
    }
    await this.start();
  }

  #tile(place: Place, e: SharedEntry): HTMLElement {
    const dir = e.kind === "dir";
    const thumb =
      !dir && (isImage(e.name) || isVideo(e.name))
        ? h("img", {
            class: "share-thumb", src: this.api.thumbUrl(place), alt: "", loading: "lazy",
            // No thumbnail made yet: an image shows itself, a video its glyph.
            onerror: (ev: Event) => {
              const img = ev.target as HTMLImageElement;
              if (isImage(e.name) && !img.src.includes("/raw/")) img.src = this.api.rawUrl(place);
              else img.replaceWith(h("span", { class: "share-icon", "aria-hidden": "true" }, "🎞"));
            },
          })
        : h("span", { class: "share-icon", "aria-hidden": "true" }, dir ? "📁" : "📄");
    const open = h(
      "button",
      { type: "button", class: "bare share-open", onclick: () => {
        if (dir) void this.open(place);
        else this.preview(place, e.name);
      } },
      // Wrapped: the shared set sizes a button's own child image as an icon.
      h("span", {}, thumb), h("span", { class: "share-name" }, e.name), !dir && h("span", { class: "share-size" }, humanSize(e.size)),
    );
    const href = dir ? this.api.zipUrl(place) : this.api.rawUrl(place, true);
    return h("li", { class: "card share-tile" }, open, h("a", { class: "icon-btn", href, "aria-label": `Download ${e.name}` }, "⭳"));
  }
}

customElements.define("share-viewer", ShareViewer);
