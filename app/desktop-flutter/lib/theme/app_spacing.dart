import 'package:flutter/material.dart';

/// Shared insets so library, detail, and browse screens feel consistent and slightly airy.
abstract final class AppSpacing {
  /// Primary horizontal gutter (page edges, scroll padding).
  static const double pageH = 22;

  /// Secondary horizontal gutter (toolbars, search strip).
  static const double chromeH = 18;

  /// Typical vertical padding under app chrome / between blocks.
  static const double pageV = 12;

  /// Vertical gap between titled sections on list pages.
  static const double sectionGap = 14;

  /// Bottom padding for scroll views with tab bars.
  static const double pageBottom = 32;

  /// Home / browse list outer padding.
  static const EdgeInsets listPage =
      EdgeInsets.fromLTRB(pageH, pageV, pageH, pageBottom);

  /// Strip under tabs (search, toolbars).
  static const EdgeInsets chromeStrip =
      EdgeInsets.fromLTRB(chromeH, pageV, chromeH, 8);

  /// Status / offline banners.
  static const EdgeInsets banner =
      EdgeInsets.symmetric(horizontal: chromeH, vertical: 12);

  /// Large empty / error panels.
  static const double panelInset = 28;

  /// Catalog grid outer padding (was 18).
  static const double gridOuter = 22;

  /// Detail hero row horizontal padding.
  static const double detailHeroH = 20;

  /// Detail section vertical rhythm.
  static const double detailSectionV = 14;
}
