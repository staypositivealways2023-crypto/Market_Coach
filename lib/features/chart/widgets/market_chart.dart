import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../controllers/chart_controller.dart';
import '../models/chart_overlay.dart';
import '../painters/candlestick_painter.dart';
import '../painters/overlay_painter.dart';
import 'chart_tooltip.dart';

/// Which trade-drawing tool is active, if any.
enum TradeDrawingMode { none, long, short }

/// The main interactive chart widget.
/// Handles pan (1-finger), pinch-zoom (2-finger), mouse-wheel zoom, long-press crosshair.
/// Mouse-wheel zoom claims the pointer signal via [PointerSignalResolver] so the
/// outer [CustomScrollView] doesn't also scroll while the user zooms the chart.
class MarketChart extends StatefulWidget {
  final ChartController controller;
  final OverlayData overlays;
  final double height;
  final void Function(dynamic pattern)? onPatternTap;

  /// Called with `true` when a pan/pinch gesture begins, `false` when it ends.
  final void Function(bool active)? onInteractionChanged;

  // RSI/MACD data for in-canvas panels
  final List<double?> rsiValues;
  final List<double?> macdLine;
  final List<double?> signalLine;
  final List<double?> histogram;
  final bool showRSI;
  final bool showMACD;

  /// Active drawing tool (long / short trade zone).
  final TradeDrawingMode drawingMode;

  /// Called when the user finishes drawing a new zone.
  final void Function(TradeZone zone)? onTradeZonePlaced;

  /// Called when the user drags a handle on an existing zone.
  /// [zoneId] is the zone's ID, [handle] is 'entry', 'target', or 'stop',
  /// [newPrice] is the updated price.
  final void Function(String zoneId, String handle, double newPrice)? onZoneHandleDrag;

  const MarketChart({
    super.key,
    required this.controller,
    this.overlays = const OverlayData(),
    this.height = 320,
    this.onPatternTap,
    this.rsiValues = const [],
    this.macdLine = const [],
    this.signalLine = const [],
    this.histogram = const [],
    this.showRSI = false,
    this.showMACD = false,
    this.onInteractionChanged,
    this.drawingMode = TradeDrawingMode.none,
    this.onTradeZonePlaced,
    this.onZoneHandleDrag,
  });

  @override
  State<MarketChart> createState() => _MarketChartState();
}

class _MarketChartState extends State<MarketChart> {
  Size _chartSize = Size.zero;
  Timer? _tooltipTimer;
  bool _showTooltip = false;

  double _lastScale = 1.0;
  Offset? _lastFocalPoint;

  // ── Trade-zone drawing state ─────────────────────────────────────────────
  double? _drawStartY;   // Y pixel where drag started (= entry price)
  double? _drawCurrentY; // Y pixel of current drag position

  // ── Handle-drag state ────────────────────────────────────────────────────
  String? _dragZoneId;   // which zone is being edited
  String? _dragHandle;   // 'entry', 'target', 'stop'

  // ── Coordinate helpers ───────────────────────────────────────────────────

  double _chartH() {
    if (widget.showRSI && widget.showMACD) return widget.height * 0.52;
    if (widget.showRSI || widget.showMACD) return widget.height * 0.64;
    return widget.height * 0.80;
  }

  double _priceForY(double y) {
    final ch = _chartH();
    final (visLow, visHigh) = widget.controller.priceRangeForVisible();
    final range = visHigh - visLow;
    if (range <= 0) return visLow;
    return visLow + ((ch - y) / ch) * range;
  }

  double _yForPrice(double price) {
    final ch = _chartH();
    final (visLow, visHigh) = widget.controller.priceRangeForVisible();
    final range = visHigh - visLow;
    if (range <= 0) return ch / 2;
    return ch - ((price - visLow) / range) * ch;
  }

  /// Returns zone + handle name if [y] is within [tolerance] of any handle.
  (TradeZone, String)? _hitTestHandle(double y, {double tolerance = 14.0}) {
    for (final zone in widget.overlays.tradeZones) {
      for (final entry in {
        'entry':  zone.entryPrice,
        'target': zone.targetPrice,
        'stop':   zone.stopPrice,
      }.entries) {
        if ((y - _yForPrice(entry.value)).abs() < tolerance) {
          return (zone, entry.key);
        }
      }
    }
    return null;
  }

  void _commitDraft() {
    if (_drawStartY == null || _drawCurrentY == null) return;
    final entryPrice  = _priceForY(_drawStartY!);
    final dragPrice   = _priceForY(_drawCurrentY!);
    final isLong      = widget.drawingMode == TradeDrawingMode.long;
    // For long: drag UP = target, auto-set SL below entry at 1:2 R:R
    // For short: drag DOWN = target, auto-set SL above entry at 1:2 R:R
    double targetPrice, stopPrice;
    if (isLong) {
      targetPrice = dragPrice > entryPrice ? dragPrice : entryPrice + (entryPrice - dragPrice);
      stopPrice   = entryPrice - (targetPrice - entryPrice) / 2;
    } else {
      targetPrice = dragPrice < entryPrice ? dragPrice : entryPrice - (dragPrice - entryPrice);
      stopPrice   = entryPrice + (entryPrice - targetPrice) / 2;
    }
    widget.onTradeZonePlaced?.call(TradeZone(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      type: isLong ? TradeType.long : TradeType.short,
      entryPrice: entryPrice,
      targetPrice: targetPrice,
      stopPrice: stopPrice,
    ));
    setState(() {
      _drawStartY   = null;
      _drawCurrentY = null;
    });
  }

  @override
  void dispose() {
    _tooltipTimer?.cancel();
    super.dispose();
  }

  void _onScaleStart(ScaleStartDetails d) {
    _lastScale = 1.0;
    _lastFocalPoint = d.localFocalPoint;
    widget.onInteractionChanged?.call(true);

    // Check for handle drag first (works in any mode)
    if (d.pointerCount == 1) {
      final hit = _hitTestHandle(d.localFocalPoint.dy);
      if (hit != null) {
        _dragZoneId = hit.$1.id;
        _dragHandle = hit.$2;
        return;
      }
    }

    // Enter drawing mode
    if (widget.drawingMode != TradeDrawingMode.none && d.pointerCount == 1) {
      setState(() {
        _drawStartY   = d.localFocalPoint.dy;
        _drawCurrentY = d.localFocalPoint.dy;
      });
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (_chartSize == Size.zero) return;

    // Handle drag — update zone price via callback
    if (_dragZoneId != null && _dragHandle != null && d.pointerCount == 1) {
      final price = _priceForY(d.localFocalPoint.dy);
      widget.onZoneHandleDrag?.call(_dragZoneId!, _dragHandle!, price);
      _lastFocalPoint = d.localFocalPoint;
      return;
    }

    // Drawing mode — update draft zone
    if (widget.drawingMode != TradeDrawingMode.none && _drawStartY != null && d.pointerCount == 1) {
      setState(() => _drawCurrentY = d.localFocalPoint.dy);
      _lastFocalPoint = d.localFocalPoint;
      return;
    }

    // Pan (single finger horizontal drag)
    if (d.pointerCount == 1 && _lastFocalPoint != null) {
      final deltaX = d.localFocalPoint.dx - _lastFocalPoint!.dx;
      final deltaCandles = deltaX / widget.controller.candleWidth(_chartSize);
      widget.controller.pan(deltaCandles);
    }

    // Pinch zoom (two fingers)
    if (d.pointerCount >= 2) {
      final scaleFactor = d.scale / _lastScale;
      if (scaleFactor != 1.0) {
        widget.controller.zoom(scaleFactor, d.localFocalPoint.dx, _chartSize);
      }
    }

    _lastScale = d.scale;
    _lastFocalPoint = d.localFocalPoint;
  }

  void _onScaleEnd(ScaleEndDetails d) {
    // Commit handle drag (already handled via callbacks — just clear state)
    if (_dragZoneId != null) {
      _dragZoneId = null;
      _dragHandle = null;
      _lastFocalPoint = null;
      widget.onInteractionChanged?.call(false);
      return;
    }

    // Commit drawing
    if (_drawStartY != null && widget.drawingMode != TradeDrawingMode.none) {
      _commitDraft();
      widget.onInteractionChanged?.call(false);
      return;
    }

    _lastFocalPoint = null;
    _lastScale = 1.0;
    widget.onInteractionChanged?.call(false);
  }

  void _onLongPressStart(LongPressStartDetails d) {
    _tooltipTimer?.cancel();
    setState(() => _showTooltip = true);
    _updateCrosshair(d.localPosition);
  }

  void _onLongPressMoveUpdate(LongPressMoveUpdateDetails d) {
    _updateCrosshair(d.localPosition);
  }

  void _onLongPressEnd(LongPressEndDetails d) {
    widget.controller.hideCrosshair();
    _tooltipTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _showTooltip = false);
    });
  }

  void _onTapUp(TapUpDetails d) {
    if (_chartSize == Size.zero) return;
    // Check pattern hit targets
    for (final hit in widget.controller.patternHitTargets) {
      if (hit.rect.contains(d.localPosition)) {
        widget.onPatternTap?.call(hit.pattern);
        return;
      }
    }
    // Select candle + show tooltip briefly
    final idx = widget.controller.xToIndex(d.localPosition.dx, _chartSize);
    widget.controller.selectCandle(idx);
    widget.controller.showCrosshairAt(d.localPosition);
    setState(() => _showTooltip = true);
    _tooltipTimer?.cancel();
    _tooltipTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        widget.controller.hideCrosshair();
        setState(() => _showTooltip = false);
      }
    });
  }

  void _updateCrosshair(Offset localPos) {
    if (_chartSize == Size.zero) return;
    final idx = widget.controller.xToIndex(localPos.dx, _chartSize);
    widget.controller.selectCandle(idx);
    widget.controller.showCrosshairAt(localPos);
    setState(() {});
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent && _chartSize != Size.zero) {
      // Claim the event so the outer CustomScrollView doesn't also scroll
      GestureBinding.instance.pointerSignalResolver.register(event, (event) {
        if (event is PointerScrollEvent) {
          final scaleFactor = event.scrollDelta.dy > 0 ? 0.9 : 1.1;
          widget.controller.zoom(scaleFactor, event.localPosition.dx, _chartSize);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: Listener(
        onPointerSignal: _onPointerSignal,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          onLongPressStart: _onLongPressStart,
          onLongPressMoveUpdate: _onLongPressMoveUpdate,
          onLongPressEnd: _onLongPressEnd,
          onTapUp: _onTapUp,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, widget.height);
              _chartSize = size;

              // Build a live draft zone from drawing state
              TradeZone? liveZone;
              if (_drawStartY != null && _drawCurrentY != null &&
                  widget.drawingMode != TradeDrawingMode.none) {
                final entry = _priceForY(_drawStartY!);
                final drag  = _priceForY(_drawCurrentY!);
                final isL   = widget.drawingMode == TradeDrawingMode.long;
                final target = isL
                    ? (drag > entry ? drag : entry + (entry - drag))
                    : (drag < entry ? drag : entry - (drag - entry));
                final stop = isL
                    ? entry - (target - entry) / 2
                    : entry + (entry - target) / 2;
                liveZone = TradeZone(
                  id: '__draft__',
                  type: isL ? TradeType.long : TradeType.short,
                  entryPrice: entry,
                  targetPrice: target,
                  stopPrice: stop,
                );
              }

              final overlaysWithDraft = liveZone != null
                  ? OverlayData(
                      maLines: widget.overlays.maLines,
                      bollinger: widget.overlays.bollinger,
                      srLines: widget.overlays.srLines,
                      patterns: widget.overlays.patterns,
                      vwapLine: widget.overlays.vwapLine,
                      currentPriceLine: widget.overlays.currentPriceLine,
                      signalMarkers: widget.overlays.signalMarkers,
                      tradeLevels: widget.overlays.tradeLevels,
                      tradeZones: widget.overlays.tradeZones,
                      draftZone: liveZone,
                    )
                  : widget.overlays;

              return Stack(
                children: [
                  // Layer 1: Candles + volume + RSI + MACD + axes
                  RepaintBoundary(
                    child: CustomPaint(
                      size: size,
                      painter: CandlestickPainter(
                        widget.controller,
                        rsiValues: widget.rsiValues,
                        macdLine: widget.macdLine,
                        signalLine: widget.signalLine,
                        histogram: widget.histogram,
                        showRSI: widget.showRSI,
                        showMACD: widget.showMACD,
                      ),
                    ),
                  ),
                  // Layer 2: Overlays (MA lines, Bollinger, S/R, patterns, trade zones)
                  CustomPaint(
                    size: size,
                    painter: OverlayPainter(
                      widget.controller,
                      overlaysWithDraft,
                      showRSI: widget.showRSI,
                      showMACD: widget.showMACD,
                    ),
                  ),
                  // Layer 3: Drawing mode cursor hint
                  if (widget.drawingMode != TradeDrawingMode.none)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: widget.drawingMode == TradeDrawingMode.long
                                  ? const Color(0xFF00C896).withValues(alpha: 0.35)
                                  : const Color(0xFFFF4D6A).withValues(alpha: 0.35),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Layer 4: OHLCV Tooltip
                  if (_showTooltip)
                    ChartTooltip(
                      controller: widget.controller,
                      chartSize: size,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
