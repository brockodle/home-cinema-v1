/** Retro-library listen port — never use shared `PORT` (Home Cinema uses :8789). */
export function retroListenPort(): number {
  const raw =
    process.env.RETRO_LIBRARY_PORT?.trim() ||
    process.env.PORT?.trim() ||
    "8790";
  const n = Number(raw);
  if (!Number.isFinite(n) || n <= 0 || n > 65535) return 8790;
  if (n === 8789 || n === 8787) {
    console.warn(
      `[retro-library] refusing port ${n} (Home Cinema / gateway); using 8790`
    );
    return 8790;
  }
  return Math.floor(n);
}
