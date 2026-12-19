#!/usr/bin/env npx tsx
/**
 * Full category metadata refresh E2E: double refresh, cancel+retry, phase progression.
 *
 *   npm run dev -w server
 *   HOMECINEMA_CATALOG_TRACE=verbose npm run verify:metadata-refresh-e2e -w server
 */
import { config } from "dotenv";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(__dirname, "../..");
config({ path: resolve(repoRoot, ".env") });

const BASE = (process.env.HOMECINEMA_E2E_BASE ?? "http://127.0.0.1:8787").replace(
  /\/$/,
  ""
);
const CATEGORY = (process.env.HOMECINEMA_E2E_CATEGORY ?? "movie").trim();
const PHASE_TIMEOUT_MS = Number(
  process.env.HOMECINEMA_E2E_PHASE_TIMEOUT_MS ?? "120000"
);
const DONE_TIMEOUT_MS = Number(
  process.env.HOMECINEMA_E2E_DONE_TIMEOUT_MS ?? "900000"
);

type Status = Record<string, unknown>;

async function api<T = unknown>(
  path: string,
  init?: RequestInit
): Promise<T> {
  const res = await fetch(`${BASE}${path}`, init);
  const text = await res.text();
  let body: unknown;
  try {
    body = text ? JSON.parse(text) : null;
  } catch {
    body = text;
  }
  if (!res.ok) {
    throw new Error(
      `${init?.method ?? "GET"} ${path} → ${res.status}: ${String(text).slice(0, 400)}`
    );
  }
  return body as T;
}

function sleep(ms: number): Promise<void> {
  return new Promise((r) => setTimeout(r, ms));
}

async function fetchStatus(): Promise<Status> {
  return api<Status>("/api/library/catalog/status");
}

async function catalogRevision(): Promise<number> {
  const m = await api<{ catalogRevision?: number }>("/api/library/catalog/meta");
  return m.catalogRevision ?? 0;
}

async function waitForPumpIdle(timeoutMs: number): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const health = await api<{
      metadata?: { catalogMutation?: { mutationPumpRunning?: boolean } };
    }>("/api/health");
    const status = await fetchStatus();
    const pump =
      health.metadata?.catalogMutation?.mutationPumpRunning === true ||
      status.mutationPumpRunning === true;
    const running = status.running === true;
    const ql = (status.mutationQueueLength as number) ?? 0;
    if (!pump && !running && ql === 0) return;
    await sleep(500);
  }
  throw new Error("catalog pump did not become idle in time");
}

async function startCategoryRefresh(): Promise<void> {
  const r = await api<{ ok?: boolean; started?: boolean }>(
    "/api/library/catalog/metadata-refresh?async=1",
    {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ catalogCategory: CATEGORY }),
    }
  );
  if (r.ok !== true && r.started !== true) {
    throw new Error(`metadata refresh not accepted: ${JSON.stringify(r)}`);
  }
}

async function waitForPhaseProgress(timeoutMs: number): Promise<Status> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const s = await fetchStatus();
    const phase = `${s.phase ?? ""}`.toLowerCase();
    const refreshPhase = `${s.refreshPhase ?? ""}`.toLowerCase();
    const detail = `${s.statusDetail ?? ""}`.trim();
    const cat = `${s.categoryRefresh ?? ""}`.trim();
    const progressed =
      cat === CATEGORY &&
      (refreshPhase === "resolution" ||
        refreshPhase === "enrich" ||
        refreshPhase === "discover" ||
        phase === "enrich" ||
        phase === "discover" ||
        phase === "music_local" ||
        phase === "starting" ||
        /probing video resolution|metadata refresh starting/i.test(detail));
    if (progressed) return s;
    await sleep(1000);
  }
  throw new Error(
    `category refresh never left queued/idle within ${timeoutMs}ms`
  );
}

async function waitForRefreshPhase(
  target: string,
  timeoutMs: number
): Promise<Status> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const s = await fetchStatus();
    const refreshPhase = `${s.refreshPhase ?? ""}`.toLowerCase();
    const detail = `${s.statusDetail ?? ""}`.trim();
    if (
      refreshPhase === target ||
      (target === "resolution" &&
        /probing video resolution/i.test(detail))
    ) {
      return s;
    }
    await sleep(500);
  }
  throw new Error(`refreshPhase never reached ${target} within ${timeoutMs}ms`);
}

async function waitForDone(timeoutMs: number): Promise<Status> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const s = await fetchStatus();
    const phase = `${s.phase ?? ""}`.toLowerCase();
    if (s.running !== true && (phase === "done" || phase === "idle")) return s;
    if (phase === "error") {
      throw new Error(`refresh failed: ${s.statusDetail ?? s.error ?? "error"}`);
    }
    await sleep(1500);
  }
  throw new Error(`category refresh did not finish within ${timeoutMs}ms`);
}

async function runRefreshPass(label: string): Promise<{
  revBefore: number;
  revAfter: number;
}> {
  console.log(`\n== ${label}: start ${CATEGORY} refresh ==`);
  const revBefore = await catalogRevision();

  await startCategoryRefresh();
  const firstPoll = await fetchStatus();
  if (firstPoll.backgroundPaused !== true) {
    console.warn(
      "   note: backgroundPaused was not true on first status poll after 202"
    );
  }

  if (CATEGORY === "movie" || CATEGORY === "tv") {
    const resolution = await waitForRefreshPhase("resolution", PHASE_TIMEOUT_MS);
    console.log(
      `   refreshPhase=${resolution.refreshPhase} detail=${resolution.statusDetail ?? ""}`
    );
    const enrich = await waitForRefreshPhase("enrich", PHASE_TIMEOUT_MS);
    console.log(
      `   refreshPhase=${enrich.refreshPhase} detail=${enrich.statusDetail ?? ""}`
    );
  } else {
    const mid = await waitForPhaseProgress(PHASE_TIMEOUT_MS);
    console.log(
      `   phase=${mid.phase} detail=${mid.statusDetail ?? ""} pump=${mid.mutationPumpRunning}`
    );
  }

  const done = await waitForDone(DONE_TIMEOUT_MS);
  console.log(
    `   finished phase=${done.phase} enriched=${done.enrichedCount ?? "?"}`
  );

  const revAfter = await catalogRevision();
  return { revBefore, revAfter };
}

async function assertSampleVideoHeight(): Promise<void> {
  if (CATEGORY !== "movie" && CATEGORY !== "tv") return;
  const browse = await api<{ rows?: Record<string, unknown>[] }>(
    `/api/library/browse?category=${CATEGORY}&limit=50`
  );
  const rows = browse.rows ?? [];
  const withHeight = rows.find((r) => {
    const h = r["videoHeight"];
    return typeof h === "number" && Number.isFinite(h) && h > 0;
  });
  if (!withHeight) {
    console.warn(
      "   note: no browse row with videoHeight > 0 (library may lack probeable video files)"
    );
    return;
  }
  console.log(`   sample videoHeight=${withHeight["videoHeight"]}`);
}

async function main(): Promise<void> {
  console.log(`Metadata refresh E2E → ${BASE} category=${CATEGORY}`);

  const health = await api<{ ok?: boolean; library?: { rootCount?: number } }>(
    "/api/health"
  );
  if (!health.ok) throw new Error("health check failed");
  if ((health.library?.rootCount ?? 0) < 1) {
    throw new Error("no library roots configured");
  }

  console.log("\n1) Wait for pump idle");
  await waitForPumpIdle(60_000);

  const pass1 = await runRefreshPass("Refresh #1");
  if (pass1.revAfter < pass1.revBefore) {
    console.warn(
      `   note: catalog revision did not increase (${pass1.revBefore} → ${pass1.revAfter}) — may be noop library`
    );
  }

  console.log("\n2) Wait for pump idle before second refresh");
  await waitForPumpIdle(60_000);

  await runRefreshPass("Refresh #2 (button reuse)");

  console.log("\n3) Cancel path");
  await startCategoryRefresh();
  await sleep(2000);
  await api("/api/library/catalog/cancel", { method: "POST" });
  await waitForPumpIdle(60_000);
  await runRefreshPass("Refresh #3 (after cancel)");

  console.log("\n4) Verify browse videoHeight sample");
  await assertSampleVideoHeight();

  console.log("\n✓ Metadata refresh E2E passed");
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
