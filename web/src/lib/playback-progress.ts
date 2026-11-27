// Playback progress shared with the phone app: one JSON per media file at
// `/.progress/<original path>.json`. One file per video means two devices never
// overwrite each other's progress on other files; on the same file the last
// write wins. The app (app/lib/services/playback_progress.dart) writes the
// exact same shape, so keep both in step.
import type { DufsClient } from "../api/dufs-client.ts";
import { encodePath, joinPath, normalize, parentPath } from "./paths.ts";

export interface InProgress {
  readonly positionSec: number;
  readonly durationSec: number;
  readonly updatedAt: number;
}

export interface Finished {
  readonly finished: true;
  readonly updatedAt: number;
}

export type Progress = InProgress | Finished;

/** Positions under this are never written (and never overwrite older ones). */
export const MIN_SAVE_SEC = 10;
/** How often a playing file saves its position. */
export const SAVE_EVERY_MS = 10_000;
const ROOT = "/.progress";

export function progressFile(path: string): string {
  return `${ROOT}${normalize(path)}.json`;
}

function isNum(v: unknown): v is number {
  return typeof v === "number" && Number.isFinite(v);
}

/** Narrow a progress file's text; anything else (old, foreign, torn) is null. */
export function parseProgress(text: string): Progress | null {
  let data: unknown;
  try {
    data = JSON.parse(text);
  } catch {
    return null;
  }
  if (typeof data !== "object" || data === null || !("updatedAt" in data)) return null;
  const { updatedAt } = data;
  if (!isNum(updatedAt)) return null;
  if ("finished" in data) return data.finished === true ? { finished: true, updatedAt } : null;
  if (!("positionSec" in data) || !("durationSec" in data)) return null;
  const { positionSec, durationSec } = data;
  return isNum(positionSec) && isNum(durationSec) ? { positionSec, durationSec, updatedAt } : null;
}

/** At 99 % of the duration or within its last 5 s, whichever comes first. */
export function isFinished(positionSec: number, durationSec: number): boolean {
  if (!(durationSec > 0)) return false;
  return positionSec >= durationSec * 0.99 || positionSec >= durationSec - 5;
}

/** What to write for this position, or null when nothing should be written. */
export function snapshot(positionSec: number, durationSec: number, now: number): Progress | null {
  if (!(positionSec >= MIN_SAVE_SEC)) return null;
  const duration = Number.isFinite(durationSec) ? durationSec : 0;
  if (isFinished(positionSec, duration)) return { finished: true, updatedAt: now };
  return { positionSec: Math.round(positionSec * 10) / 10, durationSec: duration, updatedAt: now };
}

/** Where to start: the saved second, or 0 when finished or never started. */
export function resumeAt(progress: Progress | null): number {
  return progress !== null && "positionSec" in progress ? progress.positionSec : 0;
}

export interface ProgressApi {
  /** The saved progress, or null when absent or unreadable (start at 0). */
  read(path: string): Promise<Progress | null>;
  /** PUT the progress; rejects on a failed status or network error. */
  write(path: string, progress: Progress): Promise<void>;
  /** Every saved progress in one folder, keyed by the original file path.
   * This tab's own newer writes win, so a save still in flight shows. */
  list(dir: string): Promise<ReadonlyMap<string, Progress>>;
}

export function createProgressApi(client: DufsClient, fetchImpl: typeof fetch = fetch): ProgressApi {
  const recent = new Map<string, Progress>();

  async function read(path: string): Promise<Progress | null> {
    try {
      const res = await fetchImpl(encodePath(progressFile(path)), {
        credentials: "same-origin",
        cache: "no-store",
      });
      return res.ok ? parseProgress(await res.text()) : null;
    } catch {
      return null;
    }
  }

  return {
    read,
    async write(path, progress) {
      const file = progressFile(path);
      recent.set(normalize(path), progress);
      // keepalive lets the save from a hidden or closing tab finish.
      const res = await fetchImpl(encodePath(file), {
        method: "PUT",
        credentials: "same-origin",
        keepalive: true,
        body: JSON.stringify(progress),
      });
      if (!res.ok) throw new Error(`PUT ${file} → ${res.status}`);
    },
    async list(dir) {
      const out = new Map<string, Progress>();
      try {
        // Only started files have a progress file, so a folder nobody watched
        // costs this one request (a 404).
        const files = await client.list(normalize(`${ROOT}/${dir}`));
        const paths = files
          .filter((f) => f.kind === "file" && f.name.endsWith(".json"))
          .map((f) => joinPath(dir, f.name.slice(0, -".json".length)));
        const found = await Promise.all(paths.map(read));
        paths.forEach((path, i) => {
          const p = found[i];
          if (p) out.set(path, p);
        });
      } catch {
        // A missing progress folder means no markers yet.
      }
      const folder = normalize(dir);
      for (const [path, p] of recent) {
        const had = out.get(path);
        if (parentPath(path) === folder && (had === undefined || had.updatedAt < p.updatedAt)) out.set(path, p);
      }
      return out;
    },
  };
}
