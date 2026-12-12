// The owner side of share links (share_links/owner_api.py, under /_s/api).
// Same-origin: the browser sends its cached dufs login like for any request.

export interface ShareLink {
  readonly id: string;
  readonly paths: readonly string[];
  readonly createdAt: number;
  /** Epoch ms when the link stops working, or null for never. */
  readonly expiresAt: number | null;
}

/** A new link: only this answer ever holds the token (the server keeps a hash). */
export interface CreatedShare extends ShareLink {
  /** Absolute URL to hand out. */
  readonly url: string;
}

export interface ShareClient {
  /** `ttlSeconds` null = the link never expires. */
  create(paths: readonly string[], ttlSeconds: number | null): Promise<CreatedShare>;
  list(): Promise<ShareLink[]>;
  revoke(id: string): Promise<void>;
}

const API = "/_s/api/shares";

export function createShareClient(
  fetchImpl: typeof fetch = fetch,
  origin: string = location.origin,
): ShareClient {
  async function call(method: string, url: string, init: RequestInit = {}): Promise<Response> {
    const res = await fetchImpl(url, { method, credentials: "same-origin", ...init });
    if (!res.ok) throw new Error(`${method} ${url} → ${String(res.status)}`);
    return res;
  }
  return {
    async create(paths, ttlSeconds) {
      const res = await call("POST", API, {
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ paths, ttlSeconds }),
      });
      const made = (await res.json()) as CreatedShare;
      return { ...made, url: origin + made.url };
    },
    async list() {
      return (await (await call("GET", API)).json()) as ShareLink[];
    },
    async revoke(id) {
      await call("DELETE", `${API}/${encodeURIComponent(id)}`);
    },
  };
}
