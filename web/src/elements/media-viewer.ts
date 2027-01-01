// <media-viewer> props: entry, url, siblings, subtitlesPath, subtitleManifest, dashPath, progressApi. Events: close, prev, next.
// A new entry path remounts the stage (zoom, players); set `url` before `entry`.
import type { DirEntry, SubtitleManifest } from "../api/types.ts";
import type { ProgressApi } from "../lib/playback-progress.ts";
import { isAudio, isImage, isPdf, isVideo } from "../lib/paths.ts";
import { trackProgress } from "../stores/progress-tracker.ts";
import { h } from "./dom.ts";
import { emit } from "./element-kit.ts";
import { createControls, type Controls } from "./viewer-controls.ts";

const NO_SIBLINGS: readonly DirEntry[] = [];
/** How long a failed-save glyph stays (its CSS fade is 1.6 s). */
export const WARN_MS = 1600;

/** Clicks on the media itself must not reach the stage's close handler. */
function keepClicks<T extends HTMLElement>(el: T): T {
  el.addEventListener("click", (e) => {
    e.stopPropagation();
  });
  return el;
}

/** Makes all that is not `host` or around it inert; the result undoes it. */
function isolate(host: Element): () => void {
  const made: Element[] = [];
  for (let node: Element = host; node !== document.body && node.parentElement; node = node.parentElement) {
    for (const other of node.parentElement.children) {
      if (other === node || other.hasAttribute("inert")) continue;
      other.setAttribute("inert", "");
      made.push(other);
    }
  }
  return () => {
    for (const other of made) other.removeAttribute("inert");
  };
}

export class MediaViewer extends HTMLElement {
  #entry: DirEntry | null = null;
  #url = "";
  #siblings: readonly DirEntry[] = NO_SIBLINGS;
  #subtitlesPath: string | null = null;
  #subtitleManifest: SubtitleManifest | null = null;
  #dashPath: string | null = null;
  #video: HTMLVideoElement | null = null;
  #media: HTMLElement | null = null;
  #controls: Controls | null = null;
  #stop: (() => void) | null = null;
  #progressApi: ProgressApi | null = null;
  #untrack: (() => void) | null = null;

  get entry(): DirEntry | null {
    return this.#entry;
  }

  set entry(value: DirEntry | null) {
    const remount = value?.path !== this.#entry?.path;
    this.#entry = value;
    if (remount && this.isConnected) this.#mount();
    else this.#push();
  }

  get url(): string {
    return this.#url;
  }

  set url(value: string) {
    this.#url = value;
    this.#push();
  }

  get siblings(): readonly DirEntry[] {
    return this.#siblings;
  }

  set siblings(value: readonly DirEntry[]) {
    this.#siblings = value;
    this.#push();
  }

  get subtitlesPath(): string | null {
    return this.#subtitlesPath;
  }

  set subtitlesPath(value: string | null) {
    this.#subtitlesPath = value;
    this.#push();
  }

  get subtitleManifest(): SubtitleManifest | null {
    return this.#subtitleManifest;
  }

  set subtitleManifest(value: SubtitleManifest | null) {
    this.#subtitleManifest = value;
    this.#push();
  }

  get dashPath(): string | null {
    return this.#dashPath;
  }

  set dashPath(value: string | null) {
    this.#dashPath = value;
    this.#push();
  }

  get progressApi(): ProgressApi | null {
    return this.#progressApi;
  }

  /** Remembers audio/video position; read when an entry mounts. */
  set progressApi(value: ProgressApi | null) {
    this.#progressApi = value;
  }

  #release: (() => void) | null = null;

  connectedCallback(): void {
    this.#mount();
  }

  disconnectedCallback(): void {
    this.#unmount();
  }

  #push(): void {
    const entry = this.#entry;
    if (entry === null) return;
    if (this.#controls === null) {
      this.#media?.setAttribute(this.#media.localName === "a" ? "href" : "src", this.#url);
      return;
    }
    this.#controls.update({
      entry,
      url: this.#url,
      siblings: this.#siblings,
      subtitlesPath: this.#subtitlesPath,
      subtitleManifest: this.#subtitleManifest,
      dashPath: this.#dashPath,
    });
  }

  #mount(): void {
    this.#unmount();
    const entry = this.#entry;
    if (entry === null) return;
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === "Escape") emit(this, "close");
      // Arrows seek the video once it has focus.
      else if (e.target === this.#video) return;
      else if (e.key === "ArrowLeft") emit(this, "prev");
      else if (e.key === "ArrowRight") emit(this, "next");
    };
    window.addEventListener("keydown", onKey);
    this.#stop = () => {
      window.removeEventListener("keydown", onKey);
    };
    const stage = h("div", { class: "viewer-stage" }, this.#stageContent(entry));
    stage.addEventListener("click", () => {
      emit(this, "close");
    });
    const overlay = h(
      "div",
      { class: "overlay viewer", role: "dialog", "aria-modal": "true" },
      this.#button("icon-btn on-image viewer-close", "Close", "✕", "close"),
      this.#button("icon-btn on-image viewer-nav prev", "Previous", "‹", "prev"),
      stage,
      this.#button("icon-btn on-image viewer-nav next", "Next", "›", "next"),
    );
    if (this.#video !== null) {
      this.#controls = createControls(this.#video, {
        entry,
        url: this.#url,
        siblings: this.#siblings,
        subtitlesPath: this.#subtitlesPath,
        subtitleManifest: this.#subtitleManifest,
        dashPath: this.#dashPath,
      });
      overlay.append(this.#controls.el);
    }
    overlay.append(h("div", { class: "viewer-caption" }, entry.name));
    this.replaceChildren(overlay);
    // A modal: nothing behind it takes a tap or the focus (2.4.11, 2.4.12).
    this.#release = isolate(this);
    const media = this.#media;
    if (this.#progressApi !== null && media instanceof HTMLMediaElement) {
      this.#untrack = trackProgress(media, {
        api: this.#progressApi,
        path: entry.path,
        onError: (error) => {
          this.#warn(overlay, error);
        },
      });
    }
  }

  /** A failed progress save: one glyph flash, playback carries on. */
  #warn(overlay: HTMLElement, error: unknown): void {
    console.warn("progress save failed", error);
    overlay.querySelector(".progress-warn")?.remove();
    const glyph = h("span", { class: "progress-warn", "aria-hidden": "true" }, "⚠");
    // A timer, not animationend: reduced motion turns the fade off.
    setTimeout(() => {
      glyph.remove();
    }, WARN_MS);
    overlay.append(glyph);
  }

  #unmount(): void {
    // Saves first, while the element still holds its playhead.
    this.#untrack?.();
    this.#untrack = null;
    this.#release?.();
    this.#release = null;
    this.#stop?.();
    this.#controls?.dispose();
    this.#stop = null;
    this.#controls = null;
    this.#video = null;
    this.#media = null;
    this.replaceChildren();
  }

  #button(cls: string, label: string, glyph: string, event: string): HTMLElement {
    const button = h("button", { type: "button", class: cls, "aria-label": label }, glyph);
    button.addEventListener("click", () => {
      emit(this, event);
    });
    return button;
  }

  #stageContent(entry: DirEntry): HTMLElement {
    const url = this.#url;
    const name = entry.name;
    if (isVideo(name)) {
      this.#video = h("video", { class: "viewer-video", src: url, controls: true, autoplay: true });
      this.#media = keepClicks(this.#video);
      return this.#media;
    }
    if (isImage(name)) {
      const img = h("img", { class: "viewer-img", src: url, alt: name });
      img.addEventListener("click", (e) => {
        e.stopPropagation();
        img.className = img.classList.contains("zoomed") ? "viewer-img" : "viewer-img zoomed";
      });
      this.#media = img;
      return img;
    }
    if (isPdf(name)) {
      this.#media = keepClicks(h("iframe", { class: "viewer-pdf", src: url, title: name }));
      return this.#media;
    }
    if (isAudio(name)) {
      this.#media = h("audio", { class: "viewer-audio", src: url, controls: true, autoplay: true });
      return keepClicks(h("div", { class: "viewer-fallback" }, h("p", {}, name), this.#media));
    }
    this.#media = h("a", { href: url, download: true, class: "icon-btn is-on viewer-download", "aria-label": "Download", title: "Download" }, "⭳");
    return h("div", { class: "viewer-fallback" }, h("p", {}, name), this.#media);
  }
}

if (!customElements.get("media-viewer")) {
  customElements.define("media-viewer", MediaViewer);
}
