// Ties one <video>/<audio> element to its saved progress: seeks to the saved
// second once the duration is known, then saves every 10 s while playing and
// on pause, seek, end, a hidden tab, page exit and disposal (close, prev/next).
import {
  resumeAt,
  SAVE_EVERY_MS,
  snapshot,
  type ProgressApi,
} from "../lib/playback-progress.ts";

/** The slice of HTMLMediaElement the tracker reads (fakeable in tests). */
export type MediaLike = Pick<
  HTMLMediaElement,
  "currentTime" | "duration" | "paused" | "addEventListener" | "removeEventListener"
>;

export interface TrackOptions {
  readonly api: ProgressApi;
  /** The original cloud path (never the DASH or proxy stream URL). */
  readonly path: string;
  /** A save failed; playback carries on. */
  readonly onError: (error: unknown) => void;
  readonly now?: () => number;
}

/** Start tracking; the returned function saves one last time and stops. */
export function trackProgress(media: MediaLike, opts: TrackOptions): () => void {
  const now = opts.now ?? Date.now;
  // Where the playhead should be: the resume point until the user moves on,
  // re-armed when a source swap (DASH's MediaSource URL) resets it to 0.
  let target = 0;
  let lastSeen = 0;
  let lastWritten = "";
  let stopped = false;

  const apply = (): void => {
    if (target > 0 && media.duration > target && Number.isFinite(media.duration)) {
      if (Math.abs(media.currentTime - target) > 1) media.currentTime = target;
    }
  };

  const save = (): void => {
    const snap = snapshot(media.currentTime, media.duration, now());
    if (snap === null) return;
    const key = "positionSec" in snap ? String(snap.positionSec) : "done";
    if (key === lastWritten) return;
    lastWritten = key;
    opts.api.write(opts.path, snap).catch((error: unknown) => {
      lastWritten = "";
      opts.onError(error);
    });
  };

  const handlers: Record<string, () => void> = {
    loadedmetadata: apply,
    durationchange: apply,
    timeupdate: () => {
      if (media.currentTime > lastSeen) lastSeen = media.currentTime;
      if (media.currentTime > target + 2) target = 0;
    },
    emptied: () => {
      target = Math.max(target, lastSeen);
    },
    seeked: () => {
      if (Math.abs(media.currentTime - target) > 1) target = 0;
      lastSeen = media.currentTime;
      save();
    },
    pause: save,
    ended: save,
  };
  for (const [type, fn] of Object.entries(handlers)) media.addEventListener(type, fn);
  const onHidden = (): void => {
    if (document.visibilityState === "hidden") save();
  };
  document.addEventListener("visibilitychange", onHidden);
  window.addEventListener("pagehide", save);
  const timer = setInterval(() => {
    if (!media.paused) save();
  }, SAVE_EVERY_MS);

  void opts.api.read(opts.path).then((progress) => {
    if (stopped) return;
    target = resumeAt(progress);
    lastSeen = target;
    // The resume seek's own `seeked` must not write the same value back.
    if (target > 0) lastWritten = String(target);
    apply();
  });

  return () => {
    if (stopped) return;
    save();
    stopped = true;
    clearInterval(timer);
    for (const [type, fn] of Object.entries(handlers)) media.removeEventListener(type, fn);
    document.removeEventListener("visibilitychange", onHidden);
    window.removeEventListener("pagehide", save);
  };
}
