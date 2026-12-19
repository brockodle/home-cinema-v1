import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Linking,
  Modal,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  useWindowDimensions,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { useVideoPlayer, VideoView } from 'expo-video';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { safeGoBack } from '../../src/navigation/safeGoBack';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { getHomeCinemaClient } from '../../src/api/homeCinemaClient';
import { resolveLogoUri } from '../../src/catalog/catalogImages';
import { theaterDetailFieldsFromMeta } from '../../src/catalog/theaterDetailFields';
import { inferTvShowFolderTitleFromRelPath } from '../../src/catalog/continueWatching';
import {
  resolvePlayableUrl,
  upsertVideoProgress,
} from '../../src/playback/resolvePlayable';
import {
  Html5VideoSurface,
  type Html5MediaStats,
} from '../../src/playback/Html5VideoSurface';
import { TransportBar } from '../../src/playback/TransportBar';
import {
  cueTextAt,
  parseSrt,
  srtToVttBlobUrl,
  type SrtCue,
} from '../../src/playback/srtCues';
import {
  putNowPlayingSession,
  endNowPlayingSession,
} from '../../src/playback/nowPlaying';
import { musicPlaybackController } from '../../src/playback/musicPlaybackController';
import {
  setLastVideoPlayerRoute,
  clearLastVideoPlayerRoute,
} from '../../src/playback/videoPlayerSession';
import {
  VIDEO_NP_CLIENT,
  subscribeVideoFocusDismiss,
} from '../../src/playback/mediaFocus';
import { BreadcrumbTrail } from '../../src/components/BreadcrumbTrail';
import { AppChrome } from '../../src/components/AppChrome';
import { colors } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';
import { useResponsiveLayout } from '../../src/layout/useResponsiveLayout';
import { LayoutBreakpoints } from '../../src/layout/breakpoints';

const NP_CLIENT = VIDEO_NP_CLIENT;
const STAGE_MAX = 1280;

type CastRow = { name: string; character?: string };
type SubStream = { index: number; label: string; codec?: string };
type SiblingSub = { path: string; label: string };

function parseTopCast(raw: unknown): CastRow[] {
  if (!Array.isArray(raw)) return [];
  const out: CastRow[] = [];
  for (const e of raw) {
    if (!e || typeof e !== 'object') continue;
    const m = e as Record<string, unknown>;
    const name = typeof m.name === 'string' ? m.name : null;
    if (!name) continue;
    out.push({
      name,
      character: typeof m.character === 'string' ? m.character : undefined,
    });
    if (out.length >= 16) break;
  }
  return out;
}

function codecIsBitmap(codec: string | undefined): boolean {
  if (!codec) return false;
  const c = codec.toLowerCase();
  return (
    c.includes('pgs') ||
    c.includes('dvd') ||
    c.includes('vobsub') ||
    c.includes('hdmv') ||
    c.includes('dvb')
  );
}

/**
 * Theater player — Flutter LibraryPlayerScreen chrome (web remux + HTML5).
 */
export default function PlayerScreen() {
  const { path, root, mode } = useLocalSearchParams<{
    path: string;
    root?: string;
    mode?: string;
  }>();
  const rootId = Number(root ?? 0) || 0;
  const decoded = decodeURIComponent(String(path ?? ''));
  const playbackMode =
    mode === 'direct' ? 'direct' : mode === 'remux' ? 'remux' : 'auto';
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const { width: winW, height: winH } = useWindowDimensions();
  const layout = useResponsiveLayout();
  const useHtml5 = Platform.OS === 'web';
  const contentW = Math.min(STAGE_MAX, winW);
  const stackMeta = winW < LayoutBreakpoints.medium;
  const stageMaxH = Math.round(
    Math.min(winH * 0.62, Math.max(240, winH - (layout.isCompact ? 220 : 280))) +
      100
  );

  const [url, setUrl] = useState<string | null>(null);
  const [engineKind, setEngineKind] = useState<string>('…');
  const [engineLabel, setEngineLabel] = useState('…');
  const [preparing, setPreparing] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [isPlaying, setIsPlaying] = useState(false);
  const [pos, setPos] = useState(0);
  const [dur, setDur] = useState(0);
  const [catalogDur, setCatalogDur] = useState(0);
  const [bufferFrac, setBufferFrac] = useState(0);
  const [mediaSeekable, setMediaSeekable] = useState(false);
  const [chromeVisible, setChromeVisible] = useState(true);
  const [theaterFill, setTheaterFill] = useState(false);
  const [volume, setVolume] = useState(1);
  const [remuxStartSec, setRemuxStartSec] = useState(0);
  const [audioIndex, setAudioIndex] = useState<number | undefined>();
  const [subtitleIndex, setSubtitleIndex] = useState<number | null>(null);
  const [subStreams, setSubStreams] = useState<SubStream[]>([]);
  const [siblingSubs, setSiblingSubs] = useState<SiblingSub[]>([]);
  const [srtCues, setSrtCues] = useState<SrtCue[]>([]);
  const [vttUrl, setVttUrl] = useState<string | null>(null);
  const [cueOverlay, setCueOverlay] = useState<string | null>(null);
  const [ccOpen, setCcOpen] = useState(false);
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [subdlQ, setSubdlQ] = useState('');
  const [subdlBusy, setSubdlBusy] = useState(false);
  const [subdlHits, setSubdlHits] = useState<
    { id: string; label: string }[]
  >([]);
  const [toast, setToast] = useState<string | null>(null);

  const [title, setTitle] = useState(decoded.split('/').pop() ?? decoded);
  const [logo, setLogo] = useState<string | null>(null);
  const [poster, setPoster] = useState<string | null>(null);
  const [metaLine, setMetaLine] = useState<string | null>(null);
  const [showEyebrow, setShowEyebrow] = useState<string | null>(null);
  const [seasonEpisodeLine, setSeasonEpisodeLine] = useState<string | null>(
    null
  );
  const [overview, setOverview] = useState<string | null>(null);
  const [seriesOverview, setSeriesOverview] = useState<string | null>(null);
  const [tagline, setTagline] = useState<string | null>(null);
  const [year, setYear] = useState<string | null>(null);
  const [metaPills, setMetaPills] = useState<string[]>([]);
  const [genres, setGenres] = useState<string[]>([]);
  const [cast, setCast] = useState<CastRow[]>([]);
  const [showTitleForNav, setShowTitleForNav] = useState<string | null>(null);

  const titleRef = useRef(title);
  const posterRef = useRef(poster);
  titleRef.current = title;
  posterRef.current = poster;

  const hideTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  /** Absolute resume target (direct play seek after ready). */
  const pendingResumeRef = useRef<number | null>(null);
  const progressTimer = useRef<ReturnType<typeof setInterval> | null>(null);
  const seekRef = useRef<((sec: number) => void) | null>(null);
  const playPauseRef = useRef<((play: boolean) => void) | null>(null);
  const volumeRef = useRef<((v: number) => void) | null>(null);
  const posRef = useRef(0);
  const durRef = useRef(0);
  const playingRef = useRef(false);
  const remuxStartRef = useRef(0);
  const engineKindRef = useRef(engineKind);
  const mediaSeekableRef = useRef(false);
  remuxStartRef.current = remuxStartSec;
  engineKindRef.current = engineKind;
  mediaSeekableRef.current = mediaSeekable;
  const stageHostRef = useRef<View>(null);
  const vttUrlRef = useRef<string | null>(null);

  const displayDur = catalogDur > 0 ? catalogDur : dur;
  const absolutePos = remuxStartSec + pos;

  const flash = (msg: string) => {
    setToast(msg);
    setTimeout(() => setToast(null), 2800);
  };

  const loadUrl = useCallback(
    async (opts?: {
      startSec?: number;
      audioIndex?: number;
      subtitleIndex?: number | null;
    }) => {
      const r = await resolvePlayableUrl({
        root: rootId,
        path: decoded,
        mode: playbackMode,
        startSec: opts?.startSec,
        audioIndex: opts?.audioIndex ?? audioIndex,
        subtitleIndex:
          opts?.subtitleIndex !== undefined
            ? opts.subtitleIndex
            : subtitleIndex,
      });
      setUrl(r.url);
      setEngineKind(r.kind);
      setEngineLabel(r.label);
      setPreparing(r.kind === 'html5-remux');
      setIsPlaying(true);
      playingRef.current = true;
      const start = opts?.startSec ?? 0;
      setRemuxStartSec(start);
      remuxStartRef.current = start;
    },
    [rootId, decoded, playbackMode, audioIndex, subtitleIndex]
  );

  useEffect(() => {
    let cancelled = false;
    setPreparing(true);
    setError(null);
    pendingResumeRef.current = null;
    (async () => {
      try {
        // Flutter-aligned resume: honor saved in-progress position.
        let resumeSec: number | undefined;
        try {
          const row = await getHomeCinemaClient().libraryPlaybackProgressGetOne({
            path: decoded,
            root: rootId,
          });
          if (row && row.completed !== true) {
            const p = Number(row.positionSec);
            const d = Number(row.durationSec);
            const ratio = d > 0 ? p / d : 0;
            if (Number.isFinite(p) && p >= 5 && (!Number.isFinite(ratio) || ratio < 0.92)) {
              resumeSec = p;
            }
          }
        } catch {
          /* offline — start at 0 */
        }
        if (cancelled) return;
        if (resumeSec != null && resumeSec > 0) {
          pendingResumeRef.current = resumeSec;
          await loadUrl({ startSec: resumeSec });
        } else {
          await loadUrl();
        }
      } catch (e) {
        if (!cancelled) setError(e instanceof Error ? e.message : String(e));
      }
      // ... meta continues below
      try {
        const client = getHomeCinemaClient();
        const bundle = await client.libraryItemDetailBundle({
          root: rootId,
          path: decoded,
        });
        const meta =
          (bundle.meta as Record<string, unknown>) ||
          (bundle.item as Record<string, unknown>) ||
          {};
        if (cancelled) return;
        const fields = theaterDetailFieldsFromMeta(meta, decoded);
        setTitle(fields.title);
        setShowEyebrow(fields.showEyebrow);
        setSeasonEpisodeLine(fields.seasonEpisodeLine);
        setOverview(fields.overview);
        setSeriesOverview(fields.seriesOverview);
        setLogo(resolveLogoUri(meta));
        setPoster(fields.stillOrPosterUri);
        setTagline(typeof meta.tagline === 'string' ? meta.tagline : null);
        setYear(fields.year);
        setShowTitleForNav(
          fields.showEyebrow ||
            (typeof meta.tvShowTitle === 'string' ? meta.tvShowTitle : null)
        );
        setMetaLine(
          [fields.showEyebrow, fields.seasonEpisodeLine]
            .filter(Boolean)
            .join(' · ') || null
        );
        const pills: string[] = [];
        if (fields.year && !fields.isTv) pills.push(`Released ${fields.year}`);
        const durSec =
          typeof bundle.durationSec === 'number'
            ? bundle.durationSec
            : typeof meta.runtimeSec === 'number'
              ? meta.runtimeSec
              : null;
        if (durSec != null && durSec > 0) {
          setCatalogDur(durSec);
          const mins = Math.round(durSec / 60);
          pills.push(mins >= 60 ? `${Math.floor(mins / 60)}h ${mins % 60}m` : `${mins}m`);
        }
        if (typeof meta.contentRating === 'string') {
          pills.push(meta.contentRating);
        }
        if (typeof meta.voteAverage === 'number') {
          pills.push(`★ ${meta.voteAverage.toFixed(1)}`);
        }
        setMetaPills(pills);
        const g = meta.genres;
        if (Array.isArray(g)) {
          setGenres(
            g
              .map((x) =>
                typeof x === 'string'
                  ? x
                  : String((x as { name?: string })?.name ?? '')
              )
              .filter(Boolean)
              .slice(0, 6)
          );
        }
        setCast(parseTopCast(meta.topCast));

        try {
          const streams = await client.libraryMediaStreams({
            root: rootId,
            path: decoded,
          });
          const nested =
            streams.streams && typeof streams.streams === 'object'
              ? (streams.streams as Record<string, unknown>)
              : streams;
          const subs = Array.isArray(nested.subtitles)
            ? (nested.subtitles as Record<string, unknown>[])
            : Array.isArray(streams.subtitles)
              ? (streams.subtitles as Record<string, unknown>[])
              : Array.isArray(streams.subtitleStreams)
                ? (streams.subtitleStreams as Record<string, unknown>[])
                : [];
          const mapped: SubStream[] = [];
          for (const s of subs) {
            const idx =
              typeof s.index === 'number'
                ? s.index
                : typeof s.streamIndex === 'number'
                  ? s.streamIndex
                  : NaN;
            if (!Number.isFinite(idx)) continue;
            const codec =
              typeof s.codec === 'string'
                ? s.codec
                : typeof s.codecName === 'string'
                  ? s.codecName
                  : undefined;
            const lang =
              typeof s.language === 'string'
                ? s.language
                : typeof s.lang === 'string'
                  ? s.lang
                  : '';
            const stitle =
              typeof s.title === 'string' ? s.title : `Track ${idx}`;
            mapped.push({
              index: idx,
              label: [lang, stitle, codec].filter(Boolean).join(' · '),
              codec,
            });
          }
          const siblingsRaw = Array.isArray(streams.siblingSubtitles)
            ? (streams.siblingSubtitles as Record<string, unknown>[])
            : [];
          const siblings: SiblingSub[] = [];
          for (const s of siblingsRaw) {
            const sp =
              typeof s.path === 'string'
                ? s.path
                : typeof s.relativePath === 'string'
                  ? s.relativePath
                  : '';
            if (!sp.trim()) continue;
            const lang =
              typeof s.language === 'string'
                ? s.language
                : typeof s.lang === 'string'
                  ? s.lang
                  : '';
            const name =
              typeof s.name === 'string'
                ? s.name
                : sp.split('/').pop() ?? sp;
            siblings.push({
              path: sp,
              label: [lang, name].filter(Boolean).join(' · ') || sp,
            });
          }
          if (!cancelled) {
            setSubStreams(mapped);
            setSiblingSubs(siblings);
          }
        } catch {
          /* optional */
        }
        try {
          // Prefer sidecar .srt next to the media, then cached SubDL.
          let local: string | null = null;
          try {
            local = await client.librarySubtitleFile({
              root: rootId,
              path: decoded,
              source: 'sibling',
            });
          } catch {
            local = null;
          }
          if (!local) {
            try {
              local = await client.librarySubtitleFile({
                root: rootId,
                path: decoded,
                source: 'subdl',
              });
            } catch {
              local = await client.subdlSubtitleTryLocal({
                root: rootId,
                path: decoded,
              });
            }
          }
          if (local && !cancelled) {
            const cues = parseSrt(local);
            setSrtCues(cues);
            if (Platform.OS === 'web') {
              if (vttUrlRef.current) URL.revokeObjectURL(vttUrlRef.current);
              const blob = srtToVttBlobUrl(local);
              vttUrlRef.current = blob;
              setVttUrl(blob);
            }
          }
        } catch {
          /* optional */
        }
      } catch {
        /* optional meta */
      }
    })();
    return () => {
      cancelled = true;
      if (vttUrlRef.current) {
        URL.revokeObjectURL(vttUrlRef.current);
        vttUrlRef.current = null;
      }
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [decoded, rootId, playbackMode]);

  const nativeSource = useMemo(() => {
    if (useHtml5 || !url) return null;
    return {
      uri: url,
      metadata: {
        title: titleRef.current || 'Home Cinema',
        artist: 'Home Cinema',
        artwork: posterRef.current ?? undefined,
      },
    };
  }, [useHtml5, url]);

  const nativePlayer = useVideoPlayer(nativeSource, (p) => {
    p.loop = false;
    p.staysActiveInBackground = true;
    p.showNowPlayingNotification = true;
    p.play();
  });

  // Exclusive media: stop music entirely (do not soft-pause — dock must clear).
  useEffect(() => {
    musicPlaybackController.stop();
  }, [decoded, rootId]);

  // Music started elsewhere — unload theater and leave.
  useEffect(() => {
    return subscribeVideoFocusDismiss(() => {
      try {
        if (!useHtml5) nativePlayer.pause();
      } catch {
        /* ignore */
      }
      clearLastVideoPlayerRoute();
      void endNowPlayingSession(NP_CLIENT);
      safeGoBack(router);
    });
  }, [router, nativePlayer, useHtml5]);

  useEffect(() => {
    if (useHtml5 || !url) return;
    try {
      nativePlayer.staysActiveInBackground = true;
      nativePlayer.showNowPlayingNotification = true;
    } catch {
      /* ignore */
    }
  }, [nativePlayer, useHtml5, url]);

  useEffect(() => {
    setLastVideoPlayerRoute({
      path: decoded,
      root: rootId,
      title,
    });
    // Keep route while backgrounded; clear only when leaving the screen.
    return () => {
      clearLastVideoPlayerRoute();
    };
  }, [decoded, rootId, title]);

  useEffect(() => {
    if (useHtml5 || !url) return;
    const sub = nativePlayer.addListener('playingChange', ({ isPlaying: v }) => {
      setIsPlaying(v);
      playingRef.current = v;
    });
    return () => sub.remove();
  }, [nativePlayer, useHtml5, url]);

  // Direct play ignores URL startSec — seek once the sink is ready.
  useEffect(() => {
    const target = pendingResumeRef.current;
    if (target == null || target < 5 || !url) return;
    if (engineKind === 'html5-remux') {
      pendingResumeRef.current = null;
      return;
    }
    let cancelled = false;
    const trySeek = () => {
      if (cancelled || pendingResumeRef.current == null) return;
      try {
        if (useHtml5) {
          seekRef.current?.(target);
        } else {
          nativePlayer.currentTime = target;
        }
        pendingResumeRef.current = null;
        posRef.current = target;
        setPos(target);
      } catch {
        /* retry */
      }
    };
    trySeek();
    const id = setInterval(trySeek, 400);
    const stop = setTimeout(() => {
      clearInterval(id);
      pendingResumeRef.current = null;
    }, 8000);
    return () => {
      cancelled = true;
      clearInterval(id);
      clearTimeout(stop);
    };
  }, [url, useHtml5, nativePlayer, engineKind]);

  useEffect(() => {
    if (!url) return;
    void putNowPlayingSession({
      path: decoded,
      root: rootId,
      clientId: NP_CLIENT,
      playing: true,
      contentType: 'video',
      title: titleRef.current,
      posterUrl: posterRef.current ?? undefined,
    });
    progressTimer.current = setInterval(() => {
      let p = remuxStartRef.current + posRef.current;
      let d = catalogDur > 0 ? catalogDur : durRef.current;
      let playing = playingRef.current;
      if (!useHtml5) {
        p = nativePlayer.currentTime;
        d = nativePlayer.duration;
        playing = nativePlayer.playing;
        posRef.current = p;
        durRef.current = d > 0 ? d : 0;
        playingRef.current = playing;
        setPos(p);
        setDur(d > 0 ? d : 0);
        setIsPlaying(playing);
      }
      void upsertVideoProgress({
        path: decoded,
        root: rootId,
        positionSec: p,
        durationSec: d > 0 ? d : null,
        paused: !playing,
        clientId: NP_CLIENT,
        title: titleRef.current,
      });
      void putNowPlayingSession({
        path: decoded,
        root: rootId,
        clientId: NP_CLIENT,
        playing,
        paused: !playing,
        positionSec: p,
        durationSec: d > 0 ? d : undefined,
        contentType: 'video',
        title: titleRef.current,
        posterUrl: posterRef.current ?? undefined,
      });
    }, 2000);
    return () => {
      if (progressTimer.current) clearInterval(progressTimer.current);
      void endNowPlayingSession(NP_CLIENT);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [url, decoded, rootId, useHtml5, catalogDur]);

  const bumpChrome = () => {
    setChromeVisible(true);
    if (hideTimer.current) clearTimeout(hideTimer.current);
    hideTimer.current = setTimeout(() => {
      if (playingRef.current) setChromeVisible(false);
    }, 3000);
  };

  useEffect(() => {
    bumpChrome();
    return () => {
      if (hideTimer.current) clearTimeout(hideTimer.current);
    };
  }, []);

  useEffect(() => {
    if (!srtCues.length) {
      setCueOverlay(null);
      return;
    }
    setCueOverlay(cueTextAt(srtCues, absolutePos));
  }, [srtCues, absolutePos]);

  const seekAbsolute = async (targetSec: number) => {
    const d = displayDur > 0 ? displayDur : durRef.current;
    const t = Math.max(0, Math.min(d > 0 ? d : targetSec, targetSec));
    bumpChrome();

    const isRemux = engineKindRef.current === 'html5-remux';
    // Live remux is rarely Range-seekable — reopen with startSec on web and native.
    if (isRemux && !mediaSeekableRef.current) {
      setPreparing(true);
      try {
        await loadUrl({ startSec: t });
      } catch (e) {
        flash(e instanceof Error ? e.message : 'Seek failed');
        setPreparing(false);
      }
      return;
    }

    const enginePos = isRemux ? Math.max(0, t - remuxStartRef.current) : t;
    if (useHtml5) seekRef.current?.(enginePos);
    else nativePlayer.currentTime = enginePos;
    posRef.current = enginePos;
    setPos(enginePos);
  };

  const togglePlay = () => {
    bumpChrome();
    if (useHtml5) {
      const next = !playingRef.current;
      playPauseRef.current?.(next);
      setIsPlaying(next);
      playingRef.current = next;
    } else if (nativePlayer.playing) {
      nativePlayer.pause();
    } else {
      nativePlayer.play();
    }
  };

  const openInVlc = () => {
    if (!url) return;
    void Linking.openURL(url).catch(() => undefined);
  };

  const enterBrowserFullscreen = () => {
    if (Platform.OS !== 'web') return;
    const host = stageHostRef.current as unknown as HTMLElement | null;
    const el = host?.querySelector?.('video') ?? host;
    if (el && 'requestFullscreen' in el) {
      void (el as HTMLElement).requestFullscreen?.();
    }
  };

  const applySrt = (srt: string) => {
    const cues = parseSrt(srt);
    setSrtCues(cues);
    if (Platform.OS === 'web') {
      if (vttUrlRef.current) URL.revokeObjectURL(vttUrlRef.current);
      const blob = srtToVttBlobUrl(srt);
      vttUrlRef.current = blob;
      setVttUrl(blob);
    }
    setSubtitleIndex(null);
    flash('Subtitles on');
  };

  const clearSubs = () => {
    setSrtCues([]);
    setCueOverlay(null);
    if (vttUrlRef.current) {
      URL.revokeObjectURL(vttUrlRef.current);
      vttUrlRef.current = null;
    }
    setVttUrl(null);
    setSubtitleIndex(null);
  };

  const pickEmbeddedSub = async (stream: SubStream) => {
    setCcOpen(false);
    if (codecIsBitmap(stream.codec)) {
      flash('Bitmap subs — use SubDL or VLC');
      return;
    }
    try {
      const srt = await getHomeCinemaClient().librarySubtitleFile({
        root: rootId,
        path: decoded,
        source: 'embedded',
        subtitleIndex: stream.index,
      });
      // SRT overlay only — do not remux softsubs into the video stream.
      applySrt(srt);
    } catch (e) {
      flash(e instanceof Error ? e.message.slice(0, 48) : 'Extract failed');
    }
  };

  const pickSiblingSub = async () => {
    setCcOpen(false);
    try {
      const srt = await getHomeCinemaClient().librarySubtitleFile({
        root: rootId,
        path: decoded,
        source: 'sibling',
      });
      applySrt(srt);
    } catch (e) {
      flash(e instanceof Error ? e.message.slice(0, 48) : 'Sidecar failed');
    }
  };

  const searchSubdl = async () => {
    setSubdlBusy(true);
    try {
      const j = await getHomeCinemaClient().subdlSubtitleSearch({
        root: rootId,
        path: decoded,
        query: subdlQ.trim() || undefined,
      });
      const cands =
        (Array.isArray(j.candidates) && j.candidates) ||
        (Array.isArray(j.items) && j.items) ||
        [];
      setSubdlHits(
        (cands as Record<string, unknown>[])
          .map((c) => {
            const id = String(
              c.fileId ?? c.subtitle_id ?? c.id ?? ''
            ).trim();
            if (!id) return null;
            const label = String(
              c.releaseName ?? c.name ?? c.language ?? id
            );
            return { id, label };
          })
          .filter(Boolean) as { id: string; label: string }[]
      );
    } catch (e) {
      flash(e instanceof Error ? e.message.slice(0, 48) : 'SubDL failed');
      setSubdlHits([]);
    } finally {
      setSubdlBusy(false);
    }
  };

  const downloadSubdl = async (id: string) => {
    setSubdlBusy(true);
    try {
      const srt = await getHomeCinemaClient().subdlSubtitleDownload({
        subtitleId: id,
        root: rootId,
        path: decoded,
      });
      applySrt(srt);
      setCcOpen(false);
    } catch (e) {
      flash(e instanceof Error ? e.message.slice(0, 48) : 'Download failed');
    } finally {
      setSubdlBusy(false);
    }
  };

  const onStats = (s: Html5MediaStats) => {
    posRef.current = s.position;
    durRef.current = s.duration > 0 ? s.duration : 0;
    setPos(s.position);
    if (s.duration > 0) setDur(s.duration);
    setBufferFrac(s.bufferFraction);
    setMediaSeekable(s.seekable);
  };

  const folderTitleForNav = useMemo(
    () => inferTvShowFolderTitleFromRelPath(decoded),
    [decoded]
  );

  const pushShowHub = useCallback(() => {
    if (!showTitleForNav && !folderTitleForNav) return;
    router.push({
      pathname: '/tv/show',
      params: {
        title: showTitleForNav || folderTitleForNav || '',
        root: String(rootId),
        ...(folderTitleForNav ? { folderTitle: folderTitleForNav } : null),
      },
    });
  }, [showTitleForNav, folderTitleForNav, rootId, router]);

  const crumbs = useMemo(() => {
    const list: { label: string; onPress?: () => void }[] = [];
    if (showTitleForNav || folderTitleForNav || /s\d{1,2}e\d{1,4}/i.test(decoded)) {
      list.push({
        label: 'TV',
        onPress: () => router.push('/tv' as never),
      });
      if (showTitleForNav || folderTitleForNav) {
        list.push({
          label: showTitleForNav || folderTitleForNav!,
          onPress: pushShowHub,
        });
      }
    } else {
      list.push({
        label: 'Movies',
        onPress: () => router.push('/movies' as never),
      });
    }
    list.push({ label: title });
    return list;
  }, [
    showTitleForNav,
    folderTitleForNav,
    title,
    router,
    decoded,
    pushShowHub,
  ]);

  if (error) {
    return (
      <View style={styles.center}>
        <Text style={styles.error}>{error}</Text>
        <Pressable onPress={() => safeGoBack(router)}>
          <Text style={{ color: accent }}>Close</Text>
        </Pressable>
      </View>
    );
  }

  if (!url) {
    return (
      <View style={styles.center}>
        <ActivityIndicator color={accent} />
        <Text style={styles.prep}>Preparing stream…</Text>
      </View>
    );
  }

  const stageStyle = theaterFill
    ? { width: winW, height: winH, aspectRatio: undefined as unknown as number }
    : layout.isCompact
      ? {
          width: contentW,
          // ~100px taller than strict 16:9 so the stage reads larger on narrow screens.
          height: Math.min(
            stageMaxH,
            Math.round((contentW * 9) / 16) + 100
          ),
          maxHeight: stageMaxH,
        }
      : { width: contentW, aspectRatio: 16 / 9 };

  return (
    <View style={styles.fill}>
      <AppChrome title="Player" accent={accent} hidden={theaterFill} />
      {!theaterFill ? (
        <BreadcrumbTrail crumbs={crumbs} accent={accent} />
      ) : null}

      {/* Sticky video stage — only the below-fold panel scrolls. */}
      <View
        style={
          theaterFill
            ? [styles.stageColTheater, { width: winW }]
            : [styles.stageColDocked, { width: contentW }]
        }
      >
          <View
            ref={stageHostRef}
            style={[styles.stage, stageStyle]}
          >
            {/* Tap catcher behind video — does not wrap chrome controls. */}
            <Pressable
              style={StyleSheet.absoluteFill}
              onPress={bumpChrome}
              accessibilityRole="button"
              accessibilityLabel="Show player controls"
            />
            <View
              style={[StyleSheet.absoluteFill, { pointerEvents: 'none' }]}
            >
              {useHtml5 ? (
                <Html5VideoSurface
                  url={url}
                  playing={isPlaying}
                  volume={volume}
                  textTrackUrl={vttUrl}
                  seekRef={seekRef}
                  playPauseRef={playPauseRef}
                  volumeRef={volumeRef}
                  onReady={() => {
                    setPreparing(false);
                    setIsPlaying(true);
                    playingRef.current = true;
                  }}
                  onError={() => {
                    if (playbackMode === 'direct') {
                      setError(
                        'Direct play failed in this browser. Use remux / server stream.'
                      );
                    }
                  }}
                  onPlayingChange={(v) => {
                    setIsPlaying(v);
                    playingRef.current = v;
                  }}
                  onStats={onStats}
                />
              ) : (
                <VideoView
                  style={styles.video}
                  player={nativePlayer}
                  allowsPictureInPicture
                  nativeControls={false}
                  contentFit="contain"
                />
              )}
            </View>

            {preparing && useHtml5 ? (
              <View style={[styles.prepOverlay, { pointerEvents: 'none' }]}>
                <ActivityIndicator color={accent} />
                <Text style={styles.prep}>Preparing remux…</Text>
              </View>
            ) : null}

            {cueOverlay && !vttUrl ? (
              <View style={[styles.cuePill, { pointerEvents: 'none' }]}>
                <Text style={styles.cueText}>{cueOverlay}</Text>
              </View>
            ) : null}

            {chromeVisible ? (
              <View style={[styles.overlay, { pointerEvents: 'box-none' }]}>
                <View
                  style={[
                    styles.top,
                    layout.isCompact && styles.topCompact,
                    theaterFill && { paddingTop: Math.max(12, insets.top) },
                    { pointerEvents: 'box-none' },
                  ]}
                >
                  <View
                    style={{
                      flexGrow: 1,
                      flexShrink: 1,
                      flexBasis: 0,
                      paddingRight: 8,
                      pointerEvents: 'none',
                    }}
                  >
                    {logo ? (
                      <Image
                        source={{ uri: logo }}
                        style={[
                          styles.logo,
                          layout.isCompact && { width: 120, height: 32 },
                        ]}
                        contentFit="contain"
                      />
                    ) : (
                      <Text
                        style={[
                          styles.title,
                          layout.isCompact && { fontSize: 15 },
                        ]}
                        numberOfLines={layout.isCompact ? 1 : 2}
                      >
                        {title}
                      </Text>
                    )}
                    {metaLine && !layout.isCompact ? (
                      <Text style={styles.sub}>{metaLine}</Text>
                    ) : null}
                  </View>
                  <View style={styles.topRight}>
                    <Pressable
                      onPress={() => {
                        bumpChrome();
                        setSettingsOpen(true);
                      }}
                      style={[
                        styles.chromeIcon,
                        layout.isCompact && styles.chromeIconCompact,
                      ]}
                    >
                      <Text style={styles.chromeIconText}>⚙</Text>
                    </Pressable>
                    <Pressable
                      onPress={() => {
                        bumpChrome();
                        setCcOpen(true);
                      }}
                      style={[
                        styles.chromeIcon,
                        layout.isCompact && styles.chromeIconCompact,
                      ]}
                    >
                      <Text style={styles.chromeIconText}>
                        {srtCues.length || vttUrl ? 'CC●' : 'CC'}
                      </Text>
                    </Pressable>
                    <Pressable
                      onPress={() => {
                        bumpChrome();
                        setTheaterFill((v) => !v);
                      }}
                      style={[
                        styles.chromeIcon,
                        layout.isCompact && styles.chromeIconCompact,
                      ]}
                    >
                      <Text style={styles.chromeIconText}>
                        {theaterFill ? '⧉' : '⬚'}
                      </Text>
                    </Pressable>
                    {Platform.OS === 'web' ? (
                      <Pressable
                        onPress={() => {
                          bumpChrome();
                          enterBrowserFullscreen();
                        }}
                        style={[
                          styles.chromeIcon,
                          layout.isCompact && styles.chromeIconCompact,
                        ]}
                      >
                        <Text style={styles.chromeIconText}>⛶</Text>
                      </Pressable>
                    ) : null}
                    {!layout.isCompact ? (
                      <Pressable onPress={openInVlc} style={styles.chromeIcon}>
                        <Text style={styles.chromeIconText}>VLC</Text>
                      </Pressable>
                    ) : null}
                    <Pressable
                      onPress={() => safeGoBack(router)}
                      style={[
                        styles.chromeIcon,
                        layout.isCompact && styles.chromeIconCompact,
                      ]}
                    >
                      <Text style={styles.chromeIconText}>✕</Text>
                    </Pressable>
                  </View>
                </View>

                <View
                  style={[
                    styles.bottom,
                    {
                      paddingBottom: theaterFill
                        ? Math.max(8, insets.bottom)
                        : 4,
                    },
                  ]}
                >
                  <TransportBar
                    compact={layout.isCompact}
                    position={absolutePos}
                    duration={displayDur}
                    bufferFraction={bufferFrac}
                    playing={isPlaying}
                    accent={accent}
                    onPlayPause={togglePlay}
                    onSeek={(sec) => void seekAbsolute(sec)}
                    onCast={() =>
                      router.push({
                        pathname: '/cast',
                        params: {
                          path: decoded,
                          root: String(rootId),
                          title,
                        },
                      })
                    }
                    remuxHint={
                      engineKind === 'html5-remux' && !mediaSeekable
                    }
                    transportLabel={engineLabel}
                    volume={volume}
                    onVolume={(v) => {
                      setVolume(v);
                      volumeRef.current?.(v);
                    }}
                  />
                </View>
              </View>
            ) : null}
          </View>
        </View>

      {!theaterFill ? (
        <ScrollView
          style={styles.fill}
          contentContainerStyle={[
            styles.scrollBody,
            layout.isCompact && { paddingBottom: 96 },
          ]}
        >
          <View
            style={[
              styles.below,
              {
                width: contentW,
                paddingHorizontal: layout.detailPad,
              },
            ]}
          >
            {/* Compact / stack: Flutter theater stack — still on top, then text. */}
            {stackMeta ? (
              <View style={styles.belowStack}>
                {poster ? (
                  <Image
                    source={{ uri: poster }}
                    style={
                      seasonEpisodeLine
                        ? styles.stackStill
                        : styles.stackPoster
                    }
                    contentFit="cover"
                  />
                ) : null}
                {showEyebrow ? (
                  <Text style={styles.belowEyebrow}>{showEyebrow}</Text>
                ) : null}
                <Text
                  style={[styles.belowTitle, { fontSize: 24 }]}
                >
                  {title}
                </Text>
                {seasonEpisodeLine ? (
                  <Pressable
                    onPress={pushShowHub}
                    accessibilityRole="link"
                    accessibilityLabel={seasonEpisodeLine}
                  >
                    <Text style={styles.seasonEpLink}>{seasonEpisodeLine}</Text>
                  </Pressable>
                ) : year ? (
                  <Text style={styles.belowYear}>{year}</Text>
                ) : null}
                {tagline ? <Text style={styles.tagline}>{tagline}</Text> : null}
                {overview ? (
                  <Text style={styles.overview} numberOfLines={10}>
                    {overview}
                  </Text>
                ) : null}
                <View style={styles.pillRow}>
                  {metaPills.map((p) => (
                    <View key={p} style={styles.infoPill}>
                      <Text style={styles.infoPillText}>{p}</Text>
                    </View>
                  ))}
                </View>
                {seriesOverview ? (
                  <View style={{ gap: 6, marginTop: 8 }}>
                    <Text style={styles.seriesOvHead}>Series overview</Text>
                    <Text style={styles.overview} numberOfLines={8}>
                      {seriesOverview}
                    </Text>
                  </View>
                ) : null}
                {genres.length > 0 ? (
                  <View style={[styles.pillRow, { marginTop: 12 }]}>
                    {genres.map((g) => (
                      <View
                        key={g}
                        style={[styles.infoPill, { borderColor: accent + '88' }]}
                      >
                        <Text style={[styles.infoPillText, { color: accent }]}>
                          {g}
                        </Text>
                      </View>
                    ))}
                  </View>
                ) : null}
              </View>
            ) : (
              <View style={styles.belowRow}>
                <View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0, gap: 10, minWidth: 0 }}>
                  {showEyebrow ? (
                    <Text style={styles.belowEyebrow}>{showEyebrow}</Text>
                  ) : null}
                  <Text style={styles.belowTitle}>{title}</Text>
                  {seasonEpisodeLine ? (
                    <Pressable
                      onPress={pushShowHub}
                      accessibilityRole="link"
                      accessibilityLabel={seasonEpisodeLine}
                    >
                      <Text style={styles.seasonEpLink}>
                        {seasonEpisodeLine}
                      </Text>
                    </Pressable>
                  ) : year ? (
                    <Text style={styles.belowYear}>{year}</Text>
                  ) : null}
                  {tagline ? (
                    <Text style={styles.tagline}>{tagline}</Text>
                  ) : null}
                  {overview ? (
                    <Text style={styles.overview} numberOfLines={10}>
                      {overview}
                    </Text>
                  ) : null}
                  <View style={styles.pillRow}>
                    {metaPills.map((p) => (
                      <View key={p} style={styles.infoPill}>
                        <Text style={styles.infoPillText}>{p}</Text>
                      </View>
                    ))}
                  </View>
                  {seriesOverview ? (
                    <View style={{ gap: 6 }}>
                      <Text style={styles.seriesOvHead}>Series overview</Text>
                      <Text style={styles.overview} numberOfLines={6}>
                        {seriesOverview}
                      </Text>
                    </View>
                  ) : null}
                </View>
                <View style={styles.sideMeta}>
                  {poster ? (
                    <Image
                      source={{ uri: poster }}
                      style={
                        seasonEpisodeLine
                          ? styles.sideStill
                          : styles.sidePoster
                      }
                      contentFit="cover"
                    />
                  ) : null}
                  <View style={styles.pillRow}>
                    {genres.map((g) => (
                      <View
                        key={g}
                        style={[
                          styles.infoPill,
                          { borderColor: accent + '88' },
                        ]}
                      >
                        <Text
                          style={[styles.infoPillText, { color: accent }]}
                        >
                          {g}
                        </Text>
                      </View>
                    ))}
                  </View>
                </View>
              </View>
            )}
            {cast.length > 0 ? (
              <View style={{ marginTop: 24 }}>
                <Text style={styles.castHead}>Cast</Text>
                <ScrollView
                  horizontal
                  showsHorizontalScrollIndicator={false}
                >
                  {cast.map((c) => (
                    <View key={c.name} style={styles.castCard}>
                      <View style={styles.castAvatar}>
                        <Text style={styles.castInitial}>
                          {c.name.slice(0, 1)}
                        </Text>
                      </View>
                      <Text style={styles.castName} numberOfLines={1}>
                        {c.name}
                      </Text>
                      {c.character ? (
                        <Text style={styles.castRole} numberOfLines={1}>
                          ({c.character})
                        </Text>
                      ) : null}
                    </View>
                  ))}
                </ScrollView>
              </View>
            ) : null}
          </View>
        </ScrollView>
      ) : null}

      {toast ? (
        <View style={[styles.toast, { pointerEvents: 'none' }]}>
          <Text style={styles.toastText}>{toast}</Text>
        </View>
      ) : null}

      <Modal visible={ccOpen} transparent animationType="fade">
        <Pressable style={styles.modalScrim} onPress={() => setCcOpen(false)}>
          <Pressable style={styles.sheet} onPress={(e) => e.stopPropagation?.()}>
            <Text style={styles.sheetTitle}>Subtitles</Text>
            <Pressable
              style={styles.sheetRow}
              onPress={() => {
                clearSubs();
                setCcOpen(false);
                flash('Subtitles off');
              }}
            >
              <Text style={styles.sheetRowText}>Off</Text>
            </Pressable>
            {subStreams.map((s) => (
              <Pressable
                key={s.index}
                style={styles.sheetRow}
                onPress={() => void pickEmbeddedSub(s)}
              >
                <Text style={styles.sheetRowText}>{s.label}</Text>
              </Pressable>
            ))}
            {siblingSubs.length > 0 ? (
              <Pressable style={styles.sheetRow} onPress={() => void pickSiblingSub()}>
                <Text style={styles.sheetRowText}>
                  Sidecar .srt ({siblingSubs.length})
                </Text>
              </Pressable>
            ) : null}
            <Text style={[styles.sheetTitle, { marginTop: 12 }]}>
              Download (SubDL)
            </Text>
            <View style={styles.subdlRow}>
              <TextInput
                style={styles.subdlInput}
                placeholder="Search…"
                placeholderTextColor="#788"
                value={subdlQ}
                onChangeText={setSubdlQ}
              />
              <Pressable
                style={[styles.subdlBtn, { backgroundColor: accent }]}
                onPress={() => void searchSubdl()}
              >
                <Text style={styles.subdlBtnText}>
                  {subdlBusy ? '…' : 'Go'}
                </Text>
              </Pressable>
            </View>
            {subdlHits.map((h) => (
              <Pressable
                key={h.id}
                style={styles.sheetRow}
                onPress={() => void downloadSubdl(h.id)}
              >
                <Text style={styles.sheetRowText} numberOfLines={2}>
                  {h.label}
                </Text>
              </Pressable>
            ))}
          </Pressable>
        </Pressable>
      </Modal>

      <Modal visible={settingsOpen} transparent animationType="fade">
        <Pressable
          style={styles.modalScrim}
          onPress={() => setSettingsOpen(false)}
        >
          <Pressable style={styles.sheet} onPress={(e) => e.stopPropagation?.()}>
            <Text style={styles.sheetTitle}>Playback</Text>
            <Text style={styles.sheetHint}>{engineLabel}</Text>
            <Pressable
              style={styles.sheetRow}
              onPress={() => {
                setSettingsOpen(false);
                setCcOpen(true);
              }}
            >
              <Text style={styles.sheetRowText}>Subtitles…</Text>
            </Pressable>
            <Pressable
              style={styles.sheetRow}
              onPress={() => {
                setTheaterFill((v) => !v);
                setSettingsOpen(false);
              }}
            >
              <Text style={styles.sheetRowText}>
                {theaterFill ? 'Exit theater' : 'Theater fill'}
              </Text>
            </Pressable>
          </Pressable>
        </Pressable>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  fill: {
    flexGrow: 1,
    flexShrink: 1,
    flexBasis: 0,
    backgroundColor: '#0A0C12',
  },
  scrollBody: { alignItems: 'center', paddingBottom: 48 },
  center: {
    flexGrow: 1,
    flexShrink: 1,
    flexBasis: 0,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 12,
    backgroundColor: '#0A0C12',
  },
  error: { color: '#E86B8A', padding: 24, textAlign: 'center' },
  stageColDocked: {
    alignSelf: 'center',
    maxWidth: '100%',
    // No flex shorthand — height comes from the stage child.
  },
  stageColTheater: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    bottom: 0,
    zIndex: 20,
    maxWidth: '100%',
    alignSelf: 'stretch',
  },
  stage: {
    backgroundColor: '#000',
    position: 'relative',
    overflow: 'hidden',
  },
  video: { ...StyleSheet.absoluteFill },
  prepOverlay: {
    ...StyleSheet.absoluteFill,
    alignItems: 'center',
    justifyContent: 'center',
    backgroundColor: 'rgba(0,0,0,0.55)',
    gap: 12,
  },
  prep: { color: '#C8CDD8', fontFamily: 'Exo2_400Regular' },
  overlay: {
    ...StyleSheet.absoluteFill,
  },
  top: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    flexDirection: 'row',
    paddingTop: 16,
    paddingHorizontal: 16,
    paddingBottom: 10,
    backgroundColor: 'rgba(0,0,0,0.45)',
    zIndex: 2,
  },
  topCompact: {
    paddingTop: 8,
    paddingHorizontal: 10,
    paddingBottom: 6,
  },
  logo: { width: 180, height: 48 },
  title: {
    color: '#fff',
    fontFamily: 'Oxanium_700Bold',
    fontSize: 20,
  },
  sub: {
    color: '#C8CDD8',
    marginTop: 4,
    fontSize: 13,
    fontFamily: 'Exo2_400Regular',
  },
  topRight: { flexDirection: 'row', gap: 6, alignItems: 'flex-start' },
  chromeIcon: {
    minWidth: 40,
    minHeight: 40,
    borderRadius: 20,
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.35)',
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 8,
    backgroundColor: 'rgba(0,0,0,0.35)',
  },
  chromeIconCompact: {
    minWidth: 32,
    minHeight: 32,
    borderRadius: 16,
    paddingHorizontal: 6,
  },
  chromeIconText: {
    color: '#fff',
    fontSize: 12,
    fontFamily: 'Exo2_600SemiBold',
  },
  bottom: {
    position: 'absolute',
    left: 0,
    right: 0,
    bottom: 0,
    backgroundColor: 'rgba(0,0,0,0.55)',
    paddingTop: 4,
    zIndex: 2,
  },
  cuePill: {
    position: 'absolute',
    left: 24,
    right: 24,
    bottom: 88,
    alignItems: 'center',
  },
  cueText: {
    backgroundColor: 'rgba(0,0,0,0.72)',
    color: '#fff',
    fontSize: 22,
    lineHeight: 30,
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderRadius: 8,
    overflow: 'hidden',
    textAlign: 'center',
    fontFamily: 'Exo2_600SemiBold',
  },
  below: {
    alignSelf: 'center',
    paddingHorizontal: 20,
    paddingTop: 20,
    maxWidth: '100%',
  },
  belowRow: { flexDirection: 'row', gap: 24 },
  belowStack: { gap: 10, width: '100%' },
  stackStill: {
    width: 280,
    maxWidth: '100%',
    height: 158,
    borderRadius: 12,
    backgroundColor: colors.surface3,
  },
  stackPoster: {
    width: 140,
    height: 210,
    borderRadius: 12,
    backgroundColor: colors.surface3,
  },
  belowEyebrow: {
    color: '#A8B0C0',
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 14,
  },
  belowTitle: {
    color: '#fff',
    fontFamily: 'Oxanium_700Bold',
    fontSize: 30,
  },
  belowYear: { color: '#A8B0C0', fontSize: 16 },
  seasonEpLink: {
    color: '#E8EAED',
    fontSize: 16,
    fontFamily: 'Exo2_600SemiBold',
    textDecorationLine: 'underline',
    marginTop: 2,
  },
  tagline: {
    color: '#A8B0C0',
    fontStyle: 'italic',
    fontSize: 16,
  },
  overview: {
    color: '#E8EAED',
    fontSize: 16,
    lineHeight: 24,
    fontFamily: 'Exo2_400Regular',
  },
  seriesOvHead: {
    color: '#fff',
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 14,
    marginTop: 8,
  },
  pillRow: { flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 4 },
  infoPill: {
    paddingHorizontal: 10,
    paddingVertical: 6,
    borderRadius: 999,
    backgroundColor: 'rgba(255,255,255,0.08)',
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.12)',
  },
  infoPillText: {
    color: '#C8CDD8',
    fontSize: 12,
    fontFamily: 'Exo2_600SemiBold',
  },
  sideMeta: { width: 220, gap: 10, flexShrink: 0 },
  sidePoster: {
    width: 140,
    height: 210,
    borderRadius: 8,
    backgroundColor: colors.surface3,
  },
  sideStill: {
    width: 220,
    height: 124,
    borderRadius: 8,
    backgroundColor: colors.surface3,
  },
  castHead: {
    color: '#fff',
    fontFamily: 'Oxanium_600SemiBold',
    fontSize: 18,
    marginBottom: 12,
  },
  castCard: { width: 88, marginRight: 14, alignItems: 'center' },
  castAvatar: {
    width: 72,
    height: 72,
    borderRadius: 36,
    backgroundColor: colors.surface3,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 6,
  },
  castInitial: {
    color: '#fff',
    fontSize: 22,
    fontFamily: 'Oxanium_600SemiBold',
  },
  castName: { color: '#fff', fontSize: 12, fontFamily: 'Exo2_600SemiBold' },
  castRole: { color: '#A8B0C0', fontSize: 11 },
  toast: {
    position: 'absolute',
    bottom: 24,
    left: 24,
    right: 24,
    backgroundColor: 'rgba(24,28,36,0.94)',
    padding: 12,
    borderRadius: 8,
    zIndex: 60,
  },
  toastText: { color: '#E8EAED', textAlign: 'center' },
  modalScrim: {
    flexGrow: 1,
    flexShrink: 1,
    flexBasis: 0,
    backgroundColor: 'rgba(0,0,0,0.55)',
    justifyContent: 'flex-end',
  },
  sheet: {
    backgroundColor: '#141820',
    borderTopLeftRadius: 16,
    borderTopRightRadius: 16,
    padding: 20,
    maxHeight: '70%',
  },
  sheetTitle: {
    color: '#fff',
    fontFamily: 'Oxanium_600SemiBold',
    fontSize: 18,
    marginBottom: 10,
  },
  sheetHint: { color: '#A8B0C0', marginBottom: 12 },
  sheetRow: {
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
    borderBottomColor: 'rgba(255,255,255,0.12)',
  },
  sheetRowText: {
    color: '#E8EAED',
    fontSize: 15,
    fontFamily: 'Exo2_400Regular',
  },
  subdlRow: { flexDirection: 'row', gap: 8, marginBottom: 8 },
  subdlInput: {
    flexGrow: 1,
    flexShrink: 1,
    flexBasis: 0,
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.2)',
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 8,
    color: '#fff',
  },
  subdlBtn: {
    paddingHorizontal: 14,
    borderRadius: 8,
    alignItems: 'center',
    justifyContent: 'center',
  },
  subdlBtnText: {
    color: '#0A0C12',
    fontFamily: 'Exo2_600SemiBold',
  },
});
