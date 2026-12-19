/// Shared errored catalog rows (music, movies, TV).
library;

export 'music_errored_tracks_store.dart'
    show
        MusicErroredTrackEntry,
        MusicErroredTracksStore,
        musicErroredTrackKey,
        musicErroredTracksStoreFor;

import 'music_errored_tracks_store.dart';

typedef CatalogErroredItemEntry = MusicErroredTrackEntry;
typedef CatalogErroredItemsStore = MusicErroredTracksStore;

String catalogErroredItemKey(int root, String path) =>
    musicErroredTrackKey(root, path);

CatalogErroredItemsStore catalogErroredItemsStoreFor(String apiBase) =>
    musicErroredTracksStoreFor(apiBase);
