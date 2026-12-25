import { h, type Child } from "./dom.ts";

/** The shared `<dialog>` card, classed `boxClass`. Escape and, when
 * `backdrop` is set, a click outside the card call `dismiss`. */
export function modal(
  boxClass: string,
  dismiss: () => void,
  backdrop: boolean,
  ...children: readonly Child[]
): HTMLDialogElement {
  const dialog = h(
    "dialog",
    { class: boxClass, role: "dialog", "aria-modal": "true" },
    ...children,
  );
  dialog.addEventListener("cancel", (e) => {
    e.preventDefault();
    dismiss();
  });
  if (backdrop) {
    // A click on the backdrop and one on the card's own padding both land on
    // the dialog; only the first is outside its box.
    dialog.addEventListener("click", (e) => {
      const box = dialog.getBoundingClientRect();
      const outside =
        e.clientX < box.left || e.clientX > box.right ||
        e.clientY < box.top || e.clientY > box.bottom;
      if (e.target === dialog && outside) dismiss();
    });
  }
  return dialog;
}

export function showModal(host: HTMLElement, dialog: HTMLDialogElement): void {
  host.style.display = "contents";
  dialog.showModal();
}
