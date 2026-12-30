import type { SortKey, TypeFilter } from "../lib/filter-sort.ts";

/** A select option: the painted glyph (same vocabulary as the grid tiles) and
 * the words screen readers announce instead. */
export interface GlyphOption<V> {
  readonly value: V;
  readonly glyph: string;
  readonly spoken: string;
}

export const TYPE_OPTIONS: readonly GlyphOption<TypeFilter>[] = [
  { value: "all", glyph: "✱", spoken: "All types" },
  { value: "folder", glyph: "📁", spoken: "Folders" },
  { value: "image", glyph: "🖼", spoken: "Images" },
  { value: "video", glyph: "🎞", spoken: "Videos" },
  { value: "audio", glyph: "🎵", spoken: "Audio" },
  { value: "pdf", glyph: "📕", spoken: "PDFs" },
  { value: "text", glyph: "📝", spoken: "Text" },
  { value: "other", glyph: "📄", spoken: "Other" },
];

export const SORT_OPTIONS: readonly GlyphOption<SortKey>[] = [
  // 🏷 (a name tag), not 🔤: that emoji paints the letters "abc".
  { value: "name", glyph: "⇅ 🏷", spoken: "Sort: Name" },
  { value: "size", glyph: "⇅ ⚖", spoken: "Sort: Size" },
  { value: "modified", glyph: "⇅ ✏️", spoken: "Sort: Modified" },
  { value: "created", glyph: "⇅ ✨", spoken: "Sort: Created" },
  { value: "uploaded", glyph: "⇅ ⭱", spoken: "Sort: Uploaded" },
  { value: "duration", glyph: "⇅ ⏱", spoken: "Sort: Duration" },
  { value: "resolution", glyph: "⇅ 📐", spoken: "Sort: Resolution" },
  { value: "type", glyph: "⇅ 🗂", spoken: "Sort: Type" },
  { value: "extension", glyph: "⇅ .✱", spoken: "Sort: Extension" },
];

/** Child range/picker elements report `change` with a detail object; inner
 * native `change` events bubbling through them carry none. */
export function onChildChange(el: HTMLElement, fn: (detail: never) => void): void {
  el.addEventListener("change", (e) => {
    if (e.target === el && e instanceof CustomEvent) fn(e.detail as never);
  });
}
