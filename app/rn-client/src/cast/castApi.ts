import { getHomeCinemaClient } from '../api/homeCinemaClient';

export type CastDevice = {
  id: string;
  name: string;
  host?: string;
};

export async function listCastDevices(): Promise<CastDevice[]> {
  const j = await getHomeCinemaClient().castDevices();
  const raw =
    (Array.isArray(j.devices) && j.devices) ||
    (Array.isArray(j.items) && j.items) ||
    (Array.isArray(j) ? j : []);
  return (raw as Record<string, unknown>[]).map((d, i) => ({
    id: String(d.id ?? d.udn ?? d.host ?? i),
    name: String(d.name ?? d.friendlyName ?? 'Cast device'),
    host: typeof d.host === 'string' ? d.host : undefined,
  }));
}

export async function castPlayMedia(opts: {
  deviceId: string;
  root?: number;
  path: string;
  title?: string;
}): Promise<Record<string, unknown>> {
  return getHomeCinemaClient().castPlay({
    deviceId: opts.deviceId,
    root: opts.root ?? 0,
    path: opts.path,
    title: opts.title,
  });
}

/** Lightweight cast session poll (SSE can replace later). */
export async function fetchCastSession(): Promise<Record<string, unknown>> {
  return getHomeCinemaClient().castSession();
}
