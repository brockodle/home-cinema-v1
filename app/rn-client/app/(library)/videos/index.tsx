import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  FlatList,
  Pressable,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { useRouter } from 'expo-router';
import { getHomeCinemaClient } from '../../../src/api/homeCinemaClient';
import { BrowseGridMetrics } from '../../../src/catalog/browseGridMetrics';
import {
  loadCatalogItemsByCategory,
  type CatalogItem,
} from '../../../src/catalog/lazyCatalogByCategory';
import {
  rowPath,
  rowPosterLocalKey,
  rowPosterUrl,
  rowRoot,
  rowTitle,
} from '../../../src/catalog/browseCommon';
import { LibraryUiScheduler } from '../../../src/catalog/libraryUiScheduler';
import { LibraryUserPriorityGate } from '../../../src/catalog/libraryUserPriorityGate';
import { colors } from '../../../src/theme/tokens';
import { useLibraryTheme } from '../../../src/theme/ThemeProvider';
import { MaskedContentHost } from '../../../src/ui/loading/MaskedContentHost';
import { HomeCinemaLoader } from '../../../src/ui/loading/HomeCinemaLoader';

/**
 * Music videos — Flutter filters catalog pages for `music_video` / IMVDb rows.
 * Does NOT use `/api/library/browse`.
 */
export default function VideosScreen() {
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const { width } = useWindowDimensions();
  const numColumns = BrowseGridMetrics.columnCount(width);
  const cross = BrowseGridMetrics.responsiveCrossExtent(width);
  const scale = BrowseGridMetrics.layoutScale(cross, width);
  const compact = width < BrowseGridMetrics.compactBreakpoint;
  const gutter = compact ? 10 : BrowseGridMetrics.gutter(scale);
  const gridPad = compact ? 12 : BrowseGridMetrics.gridPad(scale);
  const captionPad = BrowseGridMetrics.captionPad(scale);
  const titleSize = BrowseGridMetrics.titleSize(scale);
  const cellWidth =
    (width - gridPad * 2 - gutter * (numColumns - 1)) / numColumns;
  // 16:9 stills from cell width (not capped cross)
  const posterH = Math.max(90, (cellWidth * 9) / 16);

  const [items, setItems] = useState<CatalogItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [masking, setMasking] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const client = getHomeCinemaClient();

  const load = useCallback(async (silent: boolean) => {
    if (!silent) setLoading(true);
    else setMasking(true);
    try {
      const rows = await loadCatalogItemsByCategory('music_video');
      rows.sort((a, b) => rowTitle(a).localeCompare(rowTitle(b)));
      setItems(rows);
      setError(null);
    } catch (e) {
      if (!silent) setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
      setMasking(false);
    }
  }, []);

  useEffect(() => {
    const cancel = LibraryUiScheduler.afterPaintThenIdle(() => {
      void load(false);
    });
    return () => cancel();
  }, [load]);

  const subtitle = (it: CatalogItem) => {
    const artist = typeof it.artist === 'string' ? it.artist : '';
    const album = typeof it.album === 'string' ? it.album : '';
    if (artist && album) return `${artist} · ${album}`;
    return artist || album || null;
  };

  if (loading && items.length === 0) {
    return (
      <View style={styles.center}>
        <HomeCinemaLoader accent={accent} />
      </View>
    );
  }

  if (error && items.length === 0) {
    return (
      <View style={styles.center}>
        <Text style={styles.error}>{error}</Text>
        <Text style={styles.hint}>
          Music videos come from IMVDb-matched rows or pinned paths — not the
          Movies/TV browse API.
        </Text>
      </View>
    );
  }

  return (
    <View style={styles.fill}>
      <View style={styles.toolbar}>
        <Text style={styles.count}>
          {items.length} video{items.length === 1 ? '' : 's'}
        </Text>
      </View>
      <MaskedContentHost masked={masking} accent={accent}>
        <FlatList
          key={`mv-cols-${numColumns}`}
          data={items}
          keyExtractor={(it, i) => `${rowRoot(it)}:${rowPath(it) || i}`}
          numColumns={numColumns}
          contentContainerStyle={{
            paddingHorizontal: gridPad,
            paddingBottom: 48,
          }}
          columnWrapperStyle={
            numColumns > 1
              ? { gap: gutter, marginBottom: gutter }
              : undefined
          }
          ItemSeparatorComponent={
            numColumns === 1
              ? () => <View style={{ height: gutter }} />
              : undefined
          }
          ListEmptyComponent={
            <Text style={styles.hint}>
              No music videos yet. Use Fix metadata (IMVDb) or pin paths from
              detail.
            </Text>
          }
          renderItem={({ item }) => {
            const lk = rowPosterLocalKey(item);
            const poster =
              (lk && client.posterUrl(lk)) || rowPosterUrl(item);
            const sub = subtitle(item);
            return (
              <Pressable
                style={{
                  width: cellWidth,
                  borderWidth: 1,
                  borderColor: colors.border,
                  backgroundColor: colors.surface2,
                  borderRadius: 0,
                  overflow: 'hidden',
                }}
                onPress={() =>
                  router.push({
                    pathname: '/item/[path]',
                    params: {
                      path: rowPath(item),
                      root: String(rowRoot(item)),
                      silo: 'music_video',
                    },
                  })
                }
              >
                {poster ? (
                  <Image
                    source={{ uri: poster }}
                    style={{ width: '100%', height: posterH }}
                    contentFit="cover"
                  />
                ) : (
                  <View
                    style={{
                      width: '100%',
                      height: posterH,
                      backgroundColor: colors.surface3,
                    }}
                  />
                )}
                <Text
                  numberOfLines={2}
                  style={{
                    color: colors.onSurface,
                    fontSize: titleSize,
                    textAlign: 'center',
                    padding: captionPad / 2,
                    fontFamily: 'Exo2_600SemiBold',
                  }}
                >
                  {rowTitle(item)}
                </Text>
                {sub ? (
                  <Text
                    numberOfLines={1}
                    style={{
                      color: colors.onSurfaceVariant,
                      fontSize: 11,
                      textAlign: 'center',
                      paddingBottom: 6,
                    }}
                  >
                    {sub}
                  </Text>
                ) : null}
              </Pressable>
            );
          }}
        />
      </MaskedContentHost>
    </View>
  );
}

const styles = StyleSheet.create({
  fill: { flex: 1, backgroundColor: '#0A0C12' },
  center: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: 24,
  },
  error: { color: '#E86B8A', textAlign: 'center', marginBottom: 8 },
  hint: {
    color: colors.onSurfaceVariant,
    textAlign: 'center',
    padding: 24,
    lineHeight: 20,
  },
  toolbar: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    paddingHorizontal: 16,
    paddingVertical: 10,
    alignItems: 'center',
  },
  count: { color: colors.onSurfaceVariant, fontFamily: 'Exo2_600SemiBold' },
  refresh: { minHeight: 44, justifyContent: 'center', paddingHorizontal: 8 },
});
