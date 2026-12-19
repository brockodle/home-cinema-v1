import 'library_activity_controller.dart';

/// Shared progress parsing for catalog refresh status maps.
double? catalogStatusProgressValue(Map<String, dynamic>? status) {
  final s = status;
  if (s == null) return null;
  final phase = '${s['phase'] ?? ''}'.toLowerCase();
  final total = s['totalToEnrich'];
  num? done = s['enrichedCount'];
  if (phase == 'music_local' || phase == 'music_remote') {
    final idx = s['musicCurrentArtistIndex'];
    final completed = s['musicArtistsCompleted'];
    if (idx is num && idx > 0) {
      done = idx;
    } else if (completed is num && completed > 0) {
      done = completed;
    }
  }
  final rp = s['refreshProgress'];
  if (rp is Map) {
    final rd = rp['done'];
    final rt = rp['total'];
    if (rd is num && rt is num && rt > 0) {
      return (rd / rt).clamp(0.0, 1.0).toDouble();
    }
  }
  if (total is num && done is num && total > 0) {
    final v = done / total;
    if (v.isFinite) return v.clamp(0.0, 1.0).toDouble();
  }
  final detail = '${s['statusDetail'] ?? s['refreshStepDetail'] ?? ''}';
  final m = RegExp(r'\((\d+)\/(\d+)\)').firstMatch(detail);
  if (m != null) {
    final d = int.tryParse(m.group(1) ?? '');
    final t = int.tryParse(m.group(2) ?? '');
    if (d != null && t != null && t > 0) {
      return (d / t).clamp(0.0, 1.0).toDouble();
    }
  }
  return null;
}

String? catalogStatusProgressDetail(Map<String, dynamic>? status) {
  final s = status;
  if (s == null) return null;
  final step = s['refreshStepDetail'];
  if (step is String && step.trim().isNotEmpty) return step.trim();
  final detail = s['statusDetail'];
  if (detail is String && detail.trim().isNotEmpty) return detail.trim();
  return null;
}

/// Avoid showing duplicate label + detail lines in the sync panel.
String? libraryActivityDisplayDetail(LibraryActivityItem item) {
  final detail = item.detail?.trim();
  if (detail == null || detail.isEmpty) return null;
  if (detail == item.label.trim()) return null;
  return detail;
}
