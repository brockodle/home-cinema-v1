import 'package:flutter/material.dart';

import 'home_hub_metrics.dart';

/// Wrapping shelf content with uniform cell widths that respond to viewport width.
class HomeUniformWrap extends StatelessWidget {
  const HomeUniformWrap({
    super.key,
    required this.itemCount,
    required this.idealItemWidth,
    required this.minItemWidth,
    required this.gap,
    required this.itemBuilder,
    this.padding,
  });

  final int itemCount;
  final double idealItemWidth;
  final double minItemWidth;
  final double gap;
  final Widget Function(BuildContext context, int index, double itemWidth)
      itemBuilder;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final pad = padding ??
            const EdgeInsets.symmetric(horizontal: HomeHubMetrics.pagePaddingH);
        final resolvedPad = pad.resolve(Directionality.of(context));
        final innerWidth =
            constraints.maxWidth - resolvedPad.left - resolvedPad.right;
        final columns = HomeHubMetrics.uniformColumnCount(
          innerWidth: innerWidth,
          itemCount: itemCount,
          idealItemWidth: idealItemWidth,
          minItemWidth: minItemWidth,
          gap: gap,
        );
        final itemWidth = HomeHubMetrics.uniformItemWidth(
          innerWidth: innerWidth,
          columns: columns,
          idealItemWidth: idealItemWidth,
          minItemWidth: minItemWidth,
          gap: gap,
        );

        return Padding(
          padding: pad,
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (var i = 0; i < itemCount; i++)
                itemBuilder(context, i, itemWidth),
            ],
          ),
        );
      },
    );
  }
}

/// Wrapping shelf for variable-width children (e.g. mixed movie/TV tiles).
class HomeFlowWrap extends StatelessWidget {
  const HomeFlowWrap({
    super.key,
    required this.gap,
    required this.children,
    this.padding,
  });

  final double gap;
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? HomeHubMetrics.shelfContentPadding,
      child: Wrap(
        spacing: gap,
        runSpacing: gap,
        children: children,
      ),
    );
  }
}
