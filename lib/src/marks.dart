import 'dart:math' as math;
import 'dart:ui';

import 'definition.dart';

/// Geometry and time available to a mark's layout callback.
typedef AvatarMarkContext = ({double unit, double time, bool still});
typedef AvatarMarkOutlineKey = ({String svg, Rect bounds});

Path parseAvatarMarkPath(String source, {StringBuffer? canonical}) {
  Path parse({required bool compactArcFlags}) => parseAvatarPath(source,
      centered: true,
      canonical: canonical,
      preserveCanonicalPrecision: true,
      splitContinuations: canonical != null,
      compactArcFlags: compactArcFlags);

  try {
    // Interpret valid SVG first. Repeated arcs with joined flags can also
    // look like a shorter sequence when read as groups of seven numbers.
    return parse(compactArcFlags: true);
  } on FormatException {
    canonical?.clear();
    return parse(compactArcFlags: false);
  }
}

/// Shape that can replace the body in an avatar pose.
abstract interface class AvatarMarkShape {
  String get id;
  List<AvatarMarkPart> parts(AvatarMarkContext context);
}

/// User-defined mark, assembled from one or more silhouettes.
class AvatarMarkDefinition implements AvatarMarkShape {
  const AvatarMarkDefinition({required this.id, required this.builder});

  @override
  final String id;

  /// Lay out the parts at their full size, relative to the mark's center.
  final List<AvatarMarkPart> Function(AvatarMarkContext) builder;

  @override
  List<AvatarMarkPart> parts(AvatarMarkContext context) => builder(context);
}

/// One silhouette in a mark. Keep the outline stable during animation and
/// animate its [offset], [turn] or [scale] in the layout callback.
class AvatarMarkPart {
  /// A closed SVG path drawn in coordinates local to the part. The part is
  /// attached to the mark at the origin of those coordinates.
  /// An explicit [bounds] sets the box used to build the material model.
  /// Omit it to use the path bounds.
  AvatarMarkPart.svg(
    String path, {
    Rect? bounds,
    this.offset = Offset.zero,
    this.turn = 0,
    this.scale = 1,
  })  : _authoredBounds = bounds,
        svg = path,
        outline = parseAvatarMarkPath(path),
        capsule = null;

  /// A circle or vertical capsule centered at the origin.
  AvatarMarkPart.capsule({
    required double width,
    required double height,
    this.offset = Offset.zero,
    this.turn = 0,
    this.scale = 1,
  })  : assert(width > 0 && height >= width && height < double.infinity),
        _authoredBounds = null,
        svg = null,
        outline = null,
        capsule =
            Rect.fromCenter(center: Offset.zero, width: width, height: height);

  /// Distance from the mark center, in viewBox units.
  final Offset offset;

  /// Rotation about the mark's center, in radians.
  final double turn;

  /// Scale applied in the part's local coordinates.
  final double scale;

  final String? svg;
  final Path? outline;
  final Rect? capsule;
  final Rect? _authoredBounds;

  /// The box used to size and place the part's material model.
  late final Rect bounds = _authoredBounds ?? capsule ?? outline!.getBounds();

  late final AvatarMarkOutlineKey? outlineKey =
      svg == null ? null : (svg: svg!, bounds: bounds);
}

enum AvatarMark implements AvatarMarkShape {
  dots,
  bang;

  @override
  String get id => name;

  @override
  List<AvatarMarkPart> parts(AvatarMarkContext context) {
    final (:unit, :time, :still) = context;
    return switch (this) {
      AvatarMark.dots => [
          for (var i = 0; i < 3; i++)
            _dot(unit, i, still ? 0 : _cycle(time - i * .17, 1.25)),
        ],
      AvatarMark.bang => _alarm(unit, still ? 1 : _cycle(time, 2.6), still),
    };
  }

  // Wrap the signed remainder in the same order as the reference animation.
  static double _cycle(double time, double period) =>
      (time.remainder(period) + period) % period / period;

  static AvatarMarkPart _dot(double unit, int i, double phase) {
    final hop = phase < .4 ? math.sin(math.pi * (phase / .4)) : 0.0;
    return AvatarMarkPart.capsule(
        width: .2 * unit,
        height: .2 * unit,
        offset: Offset((i - 1) * (.31 * unit), -.16 * unit * hop),
        scale: 1 + .12 * hop);
  }

  static List<AvatarMarkPart> _alarm(double unit, double phase, bool still) {
    final hit = phase < .3 ? phase / .3 : 1.0;
    final jump = still ? 0.0 : math.sin(math.pi * hit);
    final lift = -.09 * unit * jump;
    final turn = still ? 0.0 : .2 * math.sin(math.pi * 6 * hit) * (1 - hit);
    final barHeight = .5 * unit;
    final dotRadius = .115 * unit;
    final halfHeight = (barHeight + .1 * unit + 2 * dotRadius) / 2;
    return [
      AvatarMarkPart.capsule(
          width: .21 * unit,
          height: barHeight,
          offset: Offset(0, -halfHeight + barHeight / 2 + lift),
          turn: turn),
      AvatarMarkPart.capsule(
          width: 2 * dotRadius,
          height: 2 * dotRadius,
          offset: Offset(0, halfHeight - dotRadius + lift * .45),
          turn: turn),
    ];
  }
}

typedef WeightedMark = ({AvatarMarkShape mark, double weight});
typedef PlacedMarkPart = ({AvatarMarkPart part, double growth, bool builtIn});
