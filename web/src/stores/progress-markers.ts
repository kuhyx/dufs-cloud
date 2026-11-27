// Progress markers for the folder grid: one listing per folder open, plus a
// refresh when the viewer closes (the position just saved). Search and filter
// results never ask, since they would need one listing per folder covered.
import type { Progress, ProgressApi } from "../lib/playback-progress.ts";

export interface ProgressMarkers {
  /** Call on every gallery render with the folder and whether the viewer is open. */
  update(path: string, viewerOpen: boolean): void;
  dispose(): void;
}

const NONE: ReadonlyMap<string, Progress> = new Map();

export function createProgressMarkers(
  api: ProgressApi,
  onChange: (markers: ReadonlyMap<string, Progress>) => void,
): ProgressMarkers {
  let path: string | null = null;
  let wasOpen = false;
  let token = 0;

  const load = (dir: string): void => {
    const mine = ++token;
    void api.list(dir).then((markers) => {
      if (mine === token) onChange(markers);
    });
  };

  return {
    update(next, viewerOpen) {
      const closed = wasOpen && !viewerOpen;
      wasOpen = viewerOpen;
      if (next !== path) {
        path = next;
        onChange(NONE);
        load(next);
      } else if (closed) {
        load(next);
      }
    },
    dispose() {
      token += 1;
    },
  };
}
