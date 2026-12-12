// The public side of a share link: what the viewer page fetches. No login;
// the token in the page URL is the only key (see share_links/public_api.py).

export interface SharedEntry {
  readonly name: string;
  readonly kind: "dir" | "file";
  readonly size: number;
  readonly mtime: number;
}

export interface SharedItem extends SharedEntry {
  readonly index: number;
}

export interface ShareInfo {
  readonly items: readonly SharedItem[];
  /** Epoch ms when the link stops working, or null for never. */
  readonly expiresAt: number | null;
}

/** Where the viewer is: the item list (null) or a path inside item `index`. */
export interface Place {
  readonly index: number;
  readonly rel: readonly string[];
}

/** The token from a viewer URL (`/_s/<token>`), or null. */
export function tokenFromPath(pathname: string): string | null {
  return /^\/_s\/(?<token>[A-Za-z0-9_-]{43})\/?$/.exec(pathname)?.groups?.token ?? null;
}

export interface ShareApi {
  info(): Promise<ShareInfo | null>;
  list(place: Place): Promise<SharedEntry[]>;
  rawUrl(place: Place, download?: boolean): string;
  thumbUrl(place: Place): string;
  zipUrl(place: Place): string;
}

export function createShareApi(token: string, fetchImpl: typeof fetch = fetch): ShareApi {
  const base = `/_s/${token}`;
  const at = (action: string, p: Place): string =>
    [base, action, String(p.index), ...p.rel.map(encodeURIComponent)].join("/");
  return {
    info: async () => {
      const res = await fetchImpl(`${base}/info`);
      return res.ok ? ((await res.json()) as ShareInfo) : null;
    },
    list: async (place) => {
      const res = await fetchImpl(at("list", place));
      if (!res.ok) throw new Error(`list -> ${String(res.status)}`);
      return (await res.json()) as SharedEntry[];
    },
    rawUrl: (place, download = false) => at("raw", place) + (download ? "?dl=1" : ""),
    thumbUrl: (place) => at("thumb", place),
    zipUrl: (place) => at("zip", place),
  };
}
