import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../api/homecinema_client.dart';
import '../../../catalog/interaction_pause_controller.dart';
import '../../../catalog/library_browse_grouping.dart';
import '../../../catalog/library_ui_scheduler.dart';
import '../../../catalog/library_user_priority_gate.dart';
import '../../../catalog/music_alphabet_filter.dart';
import '../browse/library_browse_common.dart';

/// Server-backed TV browse state — isolated from [LibraryHomeScreen] rebuilds.
class LibraryTvBrowseController extends ChangeNotifier {
  LibraryTvBrowseController({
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
    required int limit,
  })? onApplyClientFallback;

  String? letter;
  int offset = 0;
  int limit = 48;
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
  VoidCallback? _letterLoadCancel;

  void cancelInFlight() {
    _loadGen++;
    loading = false;
    notifyListeners();
  }

  void setBackgroundPaused(bool paused) {
    _backgroundPaused = paused;
    if (paused) cancelInFlight();
  }

  void clearGroupedAll() {
    groupedAll = [];
  }

  void seedGroupedAll(List<Map<String, dynamic>> value) {
    groupedAll = List<Map<String, dynamic>>.from(value);
    fetchedOnce = true;
  }

  Future<void> load({bool resetOffset = false}) async {
    if (_backgroundPaused) return;
    if (resetOffset) offset = 0;
    final gen = ++_loadGen;
    final showLoadingMask = !fetchedOnce && rows.isEmpty;
    if (showLoadingMask) {
      loading = true;
      error = null;
      usingFallback = false;
      notifyListeners();
    }

    try {
      final raw = await client
          .libraryBrowse(
            category: 'tv',
            offset: offset,
            letter: letter,
            slim: true,
          )
          .timeout(const Duration(seconds: 30));
      if (gen != _loadGen) return;
      if (!libraryBrowseResponseLooksValid(raw)) {
        throw FormatException(libraryBrowseApiMismatchMessage(raw));
      }
      final parsed = parseLibraryBrowseRows(raw);
      final pageLimit = (raw['limit'] as num?)?.toInt() ?? 48;
      rows = parsed;
      total = (raw['totalRows'] as num?)?.toInt() ?? parsed.length;
      hasMore = raw['hasMore'] == true;
      limit = pageLimit > 0 ? pageLimit : 48;
      loading = false;
      fetchedOnce = true;
      notifyListeners();
    } catch (e) {
      if (gen != _loadGen) return;
      final fallback = localFallbackItems();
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
        : groupTvShowCatalogRows(localFallbackItems());
    if (letter != null) {
      all = all
          .where(
            (r) => musicLetterMatchesName(
              '${r['title'] ?? ''}'.trim(),
              letter,
            ),
          )
          .toList();
    }
    onApplyClientFallback?.call(
      groupedAll: all,
      letter: letter,
      offset: offset,
      limit: limit,
    );
    total = all.length;
    final pageLimit = limit > 0 ? limit : 48;
    final slice = all.skip(offset).take(pageLimit).toList();
    rows = slice;
    hasMore = offset + slice.length < all.length;
    usingFallback = asFallback;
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
    offset = (offset - limit).clamp(0, 1 << 30);
    unawaited(load());
  }

  void pageNext() {
    offset += limit;
    unawaited(load());
  }
}
