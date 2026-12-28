import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:trios/weapon_viewer/models/weapon.dart';

import 'weapon_image_cell.dart';

/// Displays a weapon sprite overlaid on the geometric mount-type indicator
/// shapes used in Starsector's weapon codex/tooltip.
///
/// The shapes encode slot compatibility:
///   Square = Ballistic, Circle = Energy, Diamond = Missile.
/// Hybrid types overlay the shapes of each compatible slot type.
/// Larger weapon sizes draw more concentric rings (1/2/3 for S/M/L).
class WeaponMountIndicator extends StatelessWidget {
  final Weapon weapon;
  final double size;

  /// Whether an enclosing row/card is hovered; reveals the weapon glow.
  final bool rowHovered;

  /// When false, only the sprite is drawn, without the mount-type shapes.
  final bool showMountShape;

  /// Crop transparent sprite margins to fill the frame. See
  /// [WeaponImageCell.trimTransparentEdges].
  final bool trimTransparentEdges;

  const WeaponMountIndicator({
    super.key,
    required this.weapon,
    this.size = 80,
    this.rowHovered = false,
    this.showMountShape = true,
    this.trimTransparentEdges = false,
  });

  @override
  Widget build(BuildContext context) {
    // Sprite-only mode uses the image cell's padding; empty sprites collapse.
    if (!showMountShape) {
      if (weapon.spriteLayers.isEmpty) return const SizedBox.shrink();
      return Transform.rotate(
        angle: 0.785,
        child: WeaponImageCell(
          weapon: weapon,
          fit: BoxFit.contain,
          size: size * 0.7,
          padding: EdgeInsets.all(size * 0.15),
          rowHovered: rowHovered,
          trimTransparentEdges: trimTransparentEdges,
        ),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Geometric shape background.
          CustomPaint(
            size: Size(size, size),
            painter: _MountShapePainter(
              weaponType: weapon.effectiveMountType?.toUpperCase() ?? '',
              weaponSize: weapon.size?.toUpperCase() ?? 'SMALL',
            ),
          ),
          // Weapon sprite on top, scaled to fill the mount frame like the
          // in-game codex. 0.7 ≈ 1/√2 so the 45°-rotated sprite fits the tile.
          if (weapon.spriteLayers.isNotEmpty)
            Transform.rotate(
              angle: 0.785,
              child: WeaponImageCell(
                weapon: weapon,
                fit: BoxFit.contain,
                size: size * 0.7,
                rowHovered: rowHovered,
                trimTransparentEdges: trimTransparentEdges,
              ),
            ),
        ],
      ),
    );
  }
}

// ─────────────── Colors (from com.fs.starfarer.O0OO) ───────────────

/// The game's weapon mount colors, by weapon type.
const weaponMountColors = <String, Color>{
  'BALLISTIC': Color(0xFFFFD700),
  'ENERGY': Color(0xFF46C8FF),
  'MISSILE': Color(0xFF9BFF00),
  'DECORATIVE': Color(0xFFFFFFFF),
  'HYBRID': Color(0xFFFFA500),
  'SYNERGY': Color(0xFF00FFC8),
  'COMPOSITE': Color(0xFFD7FF00),
  'UNIVERSAL': Color(0xFFFFFFFF),
  'BUILT_IN': Color(0xFFFFFFFF),
  'SYSTEM': Color(0xFFFFFFFF),
};

// ─────────────── Painter ───────────────

class _MountShapePainter extends CustomPainter {
  final String weaponType;
  final String weaponSize;

  _MountShapePainter({required this.weaponType, required this.weaponSize});

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final center = Offset(canvasSize.width / 2, canvasSize.height / 2);
    const strokeWeight = 3.5;
    // Inset by the full stroke width so the outermost shape's stroke (centered
    // on the path) stays inside the canvas instead of bleeding past the edge.
    final baseRadius = (canvasSize.width / 2) - strokeWeight;
    const baseAlpha = 0.5;

    final color = weaponMountColors[weaponType] ?? Colors.white;

    canvas.save();
    canvas.translate(center.dx, center.dy);

    switch (weaponType) {
      case 'BALLISTIC':
        _drawLayered(
          canvas,
          baseRadius,
          strokeWeight,
          baseAlpha,
          color,
          _drawSquare,
        );
      case 'ENERGY':
        _drawLayered(
          canvas,
          baseRadius,
          strokeWeight,
          baseAlpha,
          color,
          _drawCircle,
        );
      case 'MISSILE':
        _drawLayered(
          canvas,
          baseRadius,
          strokeWeight,
          baseAlpha,
          color,
          _drawDiamond,
        );
      case 'DECORATIVE':
        // All three shapes overlaid.
        _drawComposite(canvas, baseRadius, strokeWeight, baseAlpha, color, [
          _drawSquare,
          _drawDiamond,
          _drawCircle,
        ], innerScale: 0.71);
      case 'HYBRID':
        // Energy (circle) + Ballistic (square).
        _drawComposite(canvas, baseRadius, strokeWeight, baseAlpha, color, [
          _drawCircle,
          _drawSquare,
        ], innerScale: 0.71);
      case 'SYNERGY':
        // Energy (circle) + Missile (diamond).
        _drawComposite(canvas, baseRadius, strokeWeight, baseAlpha, color, [
          _drawCircle,
          _drawDiamond,
        ], innerScale: 0.71);
      case 'COMPOSITE':
        // Ballistic (square) + Missile (diamond) — same size.
        _drawComposite(canvas, baseRadius, strokeWeight, baseAlpha, color, [
          _drawSquare,
          _drawDiamond,
        ], innerScale: 1.0);
      case 'UNIVERSAL':
        // Energy (circle) + Ballistic (square) + Missile (diamond).
        _drawComposite(canvas, baseRadius, strokeWeight, baseAlpha, color, [
          _drawCircle,
          _drawSquare,
          _drawDiamond,
        ], innerScale: 0.71);
    }

    canvas.restore();
  }

  // ── Layered drawing (1/2/3 concentric rings by size) ──

  void _drawLayered(
    Canvas canvas,
    double baseRadius,
    double strokeWeight,
    double baseAlpha,
    Color color,
    void Function(Canvas, double, Paint) drawFn,
  ) {
    final layers = _sizeLayers(baseRadius);
    for (final (radius, alphaFactor) in layers) {
      final paint = _makePaint(color, baseAlpha * alphaFactor, strokeWeight);
      drawFn(canvas, radius, paint);
    }
  }

  // ── Composite types (hybrid/synergy/composite/decorative) ──

  void _drawComposite(
    Canvas canvas,
    double baseRadius,
    double strokeWeight,
    double baseAlpha,
    Color color,
    List<void Function(Canvas, double, Paint)> drawFns, {
    double innerScale = 0.71,
  }) {
    final outerRadius = _singleLayerSize * baseRadius;
    final alpha = baseAlpha * 0.7;

    // First shape at full radius, remaining at inner scale.
    for (var i = 0; i < drawFns.length; i++) {
      final r = i == 0 ? outerRadius : outerRadius * innerScale;
      final paint = _makePaint(color, alpha, strokeWeight);
      drawFns[i](canvas, r, paint);
    }
  }

  // Returns (radius, alphaFactor) layers based on weapon size.
  List<(double, double)> _sizeLayers(double baseRadius) {
    return switch (weaponSize) {
      'LARGE' => [
        (baseRadius * 1.0, 1.0),
        (baseRadius * 0.75, 0.5),
        (baseRadius * 0.5, 0.25),
      ],
      'MEDIUM' => [(baseRadius * 0.75, 1.0), (baseRadius * 0.5, 0.5)],
      _ => [
        // SMALL
        (baseRadius * 0.5, 1.0),
      ],
    };
  }

  // Size factor for mixed-type mounts, which have no size rings.
  double get _singleLayerSize => switch (weaponSize) {
    'LARGE' => 1.0,
    'MEDIUM' => 0.75,
    _ => 0.5,
  };

  // ── Shape primitives ──

  /// Diamond (rotated square) — represents Missile.
  static void _drawDiamond(Canvas canvas, double radius, Paint paint) {
    final path = Path()
      ..moveTo(-radius, 0)
      ..lineTo(0, radius)
      ..lineTo(radius, 0)
      ..lineTo(0, -radius)
      ..close();
    canvas.drawPath(path, paint);
  }

  /// Axis-aligned square — represents Ballistic.
  static void _drawSquare(Canvas canvas, double radius, Paint paint) {
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset.zero,
        width: radius * 2,
        height: radius * 2,
      ),
      paint,
    );
  }

  /// Circle — represents Energy.
  static void _drawCircle(Canvas canvas, double radius, Paint paint) {
    canvas.drawCircle(Offset.zero, radius, paint);
  }

  // ── Helpers ──

  static Paint _makePaint(Color color, double alpha, double strokeWidth) {
    return Paint()
      ..color = color.withValues(alpha: alpha.clamp(0.0, 1.0))
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
  }

  @override
  bool shouldRepaint(_MountShapePainter oldDelegate) =>
      weaponType != oldDelegate.weaponType ||
      weaponSize != oldDelegate.weaponSize;
}
