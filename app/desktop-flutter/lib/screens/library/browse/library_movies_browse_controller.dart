import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../api/homecinema_client.dart';
import '../../../catalog/interaction_pause_controller.dart';
import '../../../catalog/library_ui_scheduler.dart';
import '../../../catalog/library_user_priority_gate.dart';
import '../../../catalog/movie_browse_page_size.dart';
import '../../../catalog/music_alphabet_filter.dart';
import '../../../catalog/library_browse_grouping.dart';
import '../browse/library_browse_common.dart';

/// Server-backed movie browse state — isolated from [LibraryHomeScreen] rebuilds.
class LibraryMoviesBrowseController extends ChangeNotifier {
  LibraryMoviesBrowseController({
    required this.client,
    required this.localFallbackItems,
    this.onApplyClientFallback,
  });

  final HomeCinemaClient client;
  final List<Map<String, dynamic>> Function() localFallbackItems;
  final void Function({
    required List<Map<String, dynamic>> groupedAll,
    required String? letter,
    required int offset,
    required MovieBrowsePageSize pageSize,
  })? onApplyClientFallback;

  String? letter;
  int offset = 0;
  VoidCallback? _letterLoadCancel;
  MovieBrowsePageSize pageSize = MovieBrowsePageSize.defaultChoice;
  List<Map<String, dynamic>> rows = [];
  List<Map<String, dynamic>> groupedAll = [];
  int total = 0;
  bool hasMore = false;
  bool loading = false;
  bool fetchedOnce = false;
  bool usingFallback = false;
  Object? error;
  int _loadGen = 0;
  bool _backgroundPaused = false;

  void clearGroupedAll() {
    groupedAll = [];
  }

  void seedGroupedAll(List<Map<String, dynamic>> value) {
    groupedAll = List<Map<String, dynamic>>.from(value);
    fetchedOnce = true;
  }

  void cancelInFlight() {
    _loadGen++;
    loading = false;
    notifyListeners();
  }

  void setBackgroundPaused(bool paused) {
    _backgroundPaused = paused;
    if (paused) cancelInFlight();
  }

  int requestLimit() => pageSize.showsAll ? 0 : pageSize.apiLimit;

  int pagerStep() => pageSize.showsAll ? rows.length : pageSize.apiLimit;

  Future<void> load({bool resetOffset = false, bool soft = false}) async {
    if (_backgroundPaused) return;
    if (resetOffset || pageSize.showsAll) offset = 0;
    final gen = ++_loadGen;
    // Match TV browse: only mask the grid on the initial fetch (pager/footer still
    // reflect [loading] for in-flight page changes).
    final showLoadingMask = !fetchedOnce && rows.isEmpty;
    if (showLoadingMask) {
      loading = true;
      error = null;
      usingFallback = false;
      notifyListeners();
    }

    final fallback = localFallbackItems();
    if (pageSize.showsAll && fallback.isNotEmpty) {
      if (gen != _loadGen) return;
      applyClientPage(asFallback: false);
      return;
    }

    try {
      final raw = pageSize.showsAll
          ? await _fetchAllFromApi()
          : await client
              .libraryBrowse(
                category: 'movie',
                offset: offset,
                letter: letter,
                limit: requestLimit(),
                slim: true,
              )
              .timeout(const Duration(seconds: 30));
      if (gen != _loadGen) return;
      if (!libraryBrowseResponseLooksValid(raw)) {
        throw FormatException(libraryBrowseApiMismatchMessage(raw));
      }
      final parsed = parseLibraryBrowseRows(raw);
      rows = parsed;
      total = (raw['totalRows'] as num?)?.toInt() ?? parsed.length;
      hasMore = pageSize.showsAll ? false : raw['hasMore'] == true;
      loading = false;
      fetchedOnce = true;
      notifyListeners();
    } catch (e) {
      if (gen != _loadGen) return;
      if (fallback.isNotEmpty) {
        _applyClientPage(asFallback: true);
        error = e;
      } else {
        error = e;
        rows = [];
      }
      loading = false;
      fetchedOnce = true;
      notifyListeners();
    }
  }

  void applyClientPage({bool asFallback = false}) {
    _applyClientPage(asFallback: asFallback);
    loading = false;
    fetchedOnce = true;
    notifyListeners();
  }

  void _applyClientPage({required bool asFallback}) {
    var all = groupedAll.isNotEmpty
        ? List<Map<String, dynamic>>.from(groupedAll)
        : groupMovieCatalogRows(localFallbackItems());
    onApplyClientFallback?.call(
      groupedAll: all,
      letter: letter,
      offset: offset,
      pageSize: pageSize,
    );
    if (letter != null) {
      all = all
          .where(
            (r) => musicLetterMatchesName(
              '${r['title'] ?? r['fileName'] ?? ''}'.trim(),
              letter,
            ),
          )
          .toList();
    }
    total = all.length;
    final limit = pageSize.showsAll ? all.length : pageSize.apiLimit;
    rows = pageSize.showsAll
        ? all
        : all.skip(offset).take(limit).toList();
    hasMore =
        pageSize.showsAll ? false : offset + rows.length < all.length;
    usingFallback = asFallback;
  }

  Future<Map<String, dynamic>> _fetchAllFromApi() async {
    var apiOffset = 0;
    final allRows = <Map<String, dynamic>>[];
    int? totalRows;
    Map<String, dynamic>? lastRaw;
    while (true) {
      final raw = await client.libraryBrowse(
        category: 'movie',
        offset: apiOffset,
        letter: letter,
        limit: 0,
        slim: true,
      );
      if (!libraryBrowseResponseLooksValid(raw)) {
        throw FormatException(libraryBrowseApiMismatchMessage(raw));
      }
      lastRaw = raw;
      final parsed = parseLibraryBrowseRows(raw);
      totalRows ??= (raw['totalRows'] as num?)?.toInt();
      allRows.addAll(parsed);
      if (raw['hasMore'] != true || parsed.isEmpty) break;
      apiOffset += parsed.length;
    }
    if (lastRaw == null) {
      throw StateError('Movie browse API returned no pages.');
    }
    return {
      ...lastRaw,
      'ok': true,
      'rows': allRows,
      'totalRows': totalRows ?? allRows.length,
      'hasMore': false,
      'offset': 0,
      'limit': allRows.length,
      'letter': letter,
    };
  }

  Future<void> setPageSize(MovieBrowsePageSize size) async {
    pageSize = size;
    await load(resetOffset: true);
  }

  void setLetter(String? value) {
    if (letter == value) return;
    letter = value;
    notifyListeners();
    LibraryUserPriorityGate.instance.bumpInteraction();
    InteractionPauseController.instance.pauseUntilSettled(
      InteractionKind.user,
      duration: LibraryUiScheduler.selectionTransition,
    );
    _letterLoadCancel?.call();
    _letterLoadCancel = LibraryUiScheduler.instance.afterSelectionTransition(() {
      unawaited(load(resetOffset: true));
    });
  }

  @override
  void dispose() {
    _letterLoadCancel?.call();
    super.dispose();
  }

  void pagePrev() {
    offset = (offset - pagerStep()).clamp(0, 1 << 30);
    unawaited(load());
  }

  void pageNext() {
    offset += pagerStep();
    unawaited(load());
  }
}
