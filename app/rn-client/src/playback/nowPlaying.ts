import { getHomeCinemaClient } from '../api/homeCinemaClient';

export type NowPlayingPayload = {
  path: string;
  root?: number;
  title?: string;
  subtitle?: string;
  posterUrl?: string;
  positionSec?: number;
  durationSec?: number;
  playing?: boolean;
  paused?: boolean;
  contentType?: string;
  clientId: string;
  deviceName?: string;
};

/** Sparse keepalive for music / cast NP (mirrors Flutter ClientStatusReporter). */
export async function putNowPlayingSession(
  payload: NowPlayingPayload
): Promise<void> {
  try {
    const client = getHomeCinemaClient();
    await client.nowPlayingSessionPut({
      path: payload.path,
      root: payload.root ?? 0,
      active: true,
      playing: payload.playing ?? true,
      paused: payload.paused ?? false,
      clientId: payload.clientId,
      deviceName: payload.deviceName ?? 'Home Cinema RN',
      title: payload.title,
      subtitle: payload.subtitle,
      posterUrl: payload.posterUrl,
      positionSec: payload.positionSec,
      durationSec: payload.durationSec,
      contentType: payload.contentType,
    });
  } catch {
    /* keepalive — never surface timeouts to the UI */
  }
}

export async function endNowPlayingSession(clientId: string): Promise<void> {
  try {
    await getHomeCinemaClient().nowPlayingSessionEnd(clientId);
  } catch {
    /* ignore */
  }
}
