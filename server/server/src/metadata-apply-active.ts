import {
  isCatalogBackgroundPaused,
  setCatalogBackgroundPaused,
} from "./catalog-background-pause.js";
import { logCatalogTrace } from "./catalog-trace.js";

/**
 * Tracks in-flight **user-driven** Library catalog / metadata work (apply, incremental sync,
 * full refresh, etc.) so timer-driven catalog work can defer.
 *
 * On the first nested begin, if the operator has **not** paused the library, we set
 * `catalogBackgroundPaused` so automatic reconciles / stale-metadata passes do not overlap
 * the user action; the prior pause state is restored on the matching outer end.
 */
let activeDepth = 0;
let savedOperatorPause: boolean | null = null;

/** Registered by smb-catalog: cancel/defer background mutations when user work starts. */
let onUserCatalogSessionBegin: (() => void) | null = null;
/** Registered by smb-catalog: replay deferred background walks when user session ends. */
let onUserCatalogSessionEnd: (() => void) | null = null;

export function registerUserCatalogSessionBeginHook(fn: () => void): void {
  onUserCatalogSessionBegin = fn;
}

export function registerUserCatalogSessionEndHook(fn: () => void): void {
  onUserCatalogSessionEnd = fn;
}

export function getMetadataApplyMutationDepth(): number {
  return activeDepth;
}

export function beginMetadataApplyMutation(): void {
  const wasIdle = activeDepth === 0;
  if (wasIdle) {
    savedOperatorPause = isCatalogBackgroundPaused();
    setCatalogBackgroundPaused(true);
    onUserCatalogSessionBegin?.();
  }
  activeDepth++;
  logCatalogTrace("metadata-apply", "begin session", { depth: activeDepth });
}

export function endMetadataApplyMutation(): void {
  activeDepth = Math.max(0, activeDepth - 1);
  logCatalogTrace("metadata-apply", "end session", { depth: activeDepth });
  if (activeDepth === 0 && savedOperatorPause != null) {
    setCatalogBackgroundPaused(savedOperatorPause);
  }
  if (activeDepth === 0) {
    savedOperatorPause = null;
    onUserCatalogSessionEnd?.();
  }
}

export function isMetadataApplyMutationActive(): boolean {
  return activeDepth > 0;
}
