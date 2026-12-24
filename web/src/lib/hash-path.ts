import { createStore, type Readable } from "../stores/store.ts";
import { encodePath, normalize } from "./paths.ts";

/** The directory lives in the URL hash, so the HTTP path stays "/" and dufs
 * `render-spa` always serves the shell. It is percent-encoded there: the
 * browser would encode a space by itself, but leave a "%" or "#" as it is. */
export function readHash(): string {
  const raw = window.location.hash.replace(/^#/, "");
  if (raw === "") return "/";
  try {
    return normalize(decodeURIComponent(raw));
  } catch {
    return normalize(raw); // hand-typed: a lone % is no encoding
  }
}

export interface HashPath extends Readable<string> {
  navigate: (path: string) => void;
  dispose: () => void;
}

export function createHashPath(): HashPath {
  const store = createStore(readHash());
  const onChange = (): void => {
    store.setState(readHash());
  };
  window.addEventListener("hashchange", onChange);
  return {
    getState: store.getState,
    subscribe: store.subscribe,
    navigate: (path) => {
      window.location.hash = encodePath(path);
    },
    dispose: () => {
      window.removeEventListener("hashchange", onChange);
    },
  };
}
