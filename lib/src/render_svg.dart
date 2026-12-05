part of 'painter.dart';

/// Renders a flat avatar frame as standalone SVG with a 100 × 100 viewBox.
///
/// Pass a [pose] from [computeAvatarPose] to freeze a particular moment.
/// Without a [pose], the state, mood, and view options compute the frame.
/// [time] is in seconds and controls animated marks. A null [label] uses the
/// avatar's name. Pass an empty label for decorative output. Use [avatarExtent]
/// as [viewBox] to include the full built-in animation envelope.
/// Throws [FormatException] if the definition fails JSON v1 validation.
String renderAvatarSvg({
  required AvatarDefinition definition,
  AvatarPose? pose,
  AvatarBehavior? state,
  AvatarMood? mood,
  AvatarMotion? motion,
  AvatarView? view,
  double? stateAge,
  AvatarMotionBlend? motionBlend,
  Offset? lookAt,
  double gazeWeight = 1,
  Color color = avatarDefaultColor,
  Color eyeColor = avatarDefaultEyeColor,
  double depth = avatarDefaultDepth,
  double time = 0,
  bool reducedMotion = false,
  String? label,
  double? size,
  Rect? viewBox,
}) {
  final box = viewBox ?? const Rect.fromLTWH(0, 0, 100, 100);
  if (box.isEmpty || !box.isFinite)
    throw ArgumentError.value(
        viewBox, 'viewBox', 'Must be a finite nonempty rectangle.');
  definition = _validatedVectorDefinition(definition);
  final sink = _SvgCanvas();
  _paintFlatFrame(
      sink,
      definition,
      pose,
      state,
      mood,
      motion,
      view,
      stateAge,
      motionBlend,
      lookAt,
      gazeWeight,
      color,
      eyeColor,
      depth,
      time,
      reducedMotion);
  return sink.finish(label ?? definition.name, size, box);
}

/// Captures a flat avatar as ordered drawing commands in its 100 × 100
/// coordinate space. Custom renderers can replay or inspect this frame.
/// Supply [size] in logical pixels to use the live widget's slice detail.
/// Throws [FormatException] if the definition fails JSON v1 validation.
AvatarVectorFrame buildAvatarFrame({
  required AvatarDefinition definition,
  AvatarPose? pose,
  AvatarBehavior? state,
  AvatarMood? mood,
  AvatarMotion? motion,
  AvatarView? view,
  double? stateAge,
  AvatarMotionBlend? motionBlend,
  Offset? lookAt,
  double gazeWeight = 1,
  Color color = avatarDefaultColor,
  Color eyeColor = avatarDefaultEyeColor,
  double depth = avatarDefaultDepth,
  double time = 0,
  double? size,
  bool reducedMotion = false,
}) {
  definition = _validatedVectorDefinition(definition);
  final commands = <AvatarDrawCommand>[];
  _paintFlatFrame(
      _SvgCanvas.vector(commands, size),
      definition,
      pose,
      state,
      mood,
      motion,
      view,
      stateAge,
      motionBlend,
      lookAt,
      gazeWeight,
      color,
      eyeColor,
      depth,
      time,
      reducedMotion);
  return AvatarVectorFrame._(definition.name, List.unmodifiable(commands));
}

AvatarDefinition _validatedVectorDefinition(AvatarDefinition definition) {
  final validation = validateTypedAvatar(definition);
  return validation.value ??
      (throw FormatException(validation.errors.join('\n')));
}

void _paintFlatFrame(
    _SvgCanvas sink,
    AvatarDefinition definition,
    AvatarPose? pose,
    AvatarBehavior? state,
    AvatarMood? mood,
    AvatarMotion? motion,
    AvatarView? view,
    double? stateAge,
    AvatarMotionBlend? motionBlend,
    Offset? lookAt,
    double gazeWeight,
    Color color,
    Color eyeColor,
    double depth,
    double time,
    bool reducedMotion) {
  depth = avatarRenderDepth(depth);
  final clock = time.isFinite ? time : 0.0;
  final frame = ValueNotifier(AvatarFrame(
    pose ??
        computeAvatarPose(
            avatarId: definition.id,
            state: state,
            mood: mood,
            motion: motion,
            view: view,
            stateAge: stateAge,
            motionBlend: motionBlend,
            lookAt: lookAt,
            gazeWeight: gazeWeight,
            time: clock,
            reducedMotion: reducedMotion),
    clock,
    reducedMotion,
  ));
  try {
    AvatarPainter(
            geometry: AvatarGeometry(definition),
            frame: frame,
            color: color,
            eyeColor: eyeColor,
            depth: depth,
            material: AvatarMaterial.flat)
        .paint(sink, const Size.square(100));
  } finally {
    frame.dispose();
  }
}

/// An immutable sequence of drawing operations in avatar model coordinates.
class AvatarVectorFrame {
  AvatarVectorFrame._(this.name, this.commands);

  final String name;
  final List<AvatarDrawCommand> commands;

  /// Bounds of the transformed paths in viewBox units, including ribbons
  /// and state marks. Inflate when fitting a clip around antialiased edges.
  late final Rect bounds = _computeBounds();

  Rect _computeBounds() {
    Rect? result;
    for (final command in commands.whereType<AvatarPathCommand>()) {
      var box = command._path.transform(command._matrix()).getBounds();
      if (command.strokeWidth case final width?) {
        final m = command.transform;
        final dx = width / 2 * math.sqrt(m.a * m.a + m.c * m.c);
        final dy = width / 2 * math.sqrt(m.b * m.b + m.d * m.d);
        box = Rect.fromLTRB(
            box.left - dx, box.top - dy, box.right + dx, box.bottom + dy);
      }
      if (!box.isFinite || box.isEmpty) continue;
      result = result?.expandToInclude(box) ?? box;
    }
    return result ?? Rect.zero;
  }

  /// Draws the frame under the canvas's current transform and clip.
  void paint(Canvas canvas) {
    for (final command in commands) {
      command._paint(canvas);
    }
  }
}

/// One operation in a captured frame, in paint order.
sealed class AvatarDrawCommand {
  const AvatarDrawCommand();

  void _paint(Canvas canvas);
}

/// A filled or stroked path with its local transformation and paint.
final class AvatarPathCommand extends AvatarDrawCommand {
  AvatarPathCommand._(Path path, this.transform,
      {this.color, this.gradient, this.strokeWidth, String? sourcePath})
      : _sourcePath = sourcePath,
        _path = Path.from(path);

  final Path _path;
  final String? _sourcePath;
  Path get path => Path.from(_path);

  /// SVG path data in local coordinates. Apply [transform] and [fillType]
  /// when reproducing this command outside Flutter.
  late final String svgPath = _sourcePath ?? _svgPath(_path);

  /// Fill rule used by both the Flutter path and its SVG equivalent.
  PathFillType get fillType => _path.fillType;
  final AvatarAffineTransform transform;
  final Color? color;
  final AvatarLinearGradient? gradient;

  /// Width of a round-capped stroke, or null for a filled path.
  final double? strokeWidth;

  @override
  void _paint(Canvas canvas) {
    final fill = gradient;
    final paint = Paint();
    if (fill == null) {
      paint.color = color!;
    } else {
      paint.shader =
          ui.Gradient.linear(fill.from, fill.to, fill.colors, fill.stops);
    }
    if (strokeWidth case final width?) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round;
    }
    canvas.save();
    canvas.transform(_matrix());
    canvas.drawPath(_path, paint);
    canvas.restore();
  }

  Float64List _matrix() {
    final (:a, :b, :c, :d, :x, :y) = transform;
    return Float64List.fromList([
      a,
      b,
      0,
      0,
      c,
      d,
      0,
      0,
      0,
      0,
      1,
      0,
      x,
      y,
      0,
      1,
    ]);
  }
}

/// The linear fill used by a confetti ribbon.
final class AvatarLinearGradient {
  AvatarLinearGradient._(this.from, this.to, List<Color> colors)
      : colors = List.unmodifiable(colors),
        stops = List.unmodifiable(
            List.generate(colors.length, (i) => i / (colors.length - 1)));

  final Offset from, to;
  final List<Color> colors;
  final List<double> stops;
}

/// Starts a layer whose accumulated content is composited at [opacity].
final class AvatarOpacityLayer extends AvatarDrawCommand {
  const AvatarOpacityLayer._(this.opacity);

  final double opacity;

  @override
  void _paint(Canvas canvas) => canvas.saveLayer(null,
      Paint()..color = Color.from(alpha: opacity, red: 1, green: 1, blue: 1));
}

/// Composites the most recent opacity layer.
final class AvatarEndLayer extends AvatarDrawCommand {
  const AvatarEndLayer._();

  @override
  void _paint(Canvas canvas) => canvas.restore();
}

/// A two-dimensional transform in canvas matrix order.
typedef AvatarAffineTransform = ({
  double a,
  double b,
  double c,
  double d,
  double x,
  double y
});

/// Records the affine transforms and filled geometry emitted by the flat
/// painter. The other Canvas operations are outside this vector export path.
class _SvgCanvas implements Canvas {
  _SvgCanvas([this.commands, this.sliceSize])
      : _sceneOverlay = false,
        _captureSvgPaths = false;

  _SvgCanvas.vector(this.commands, this.sliceSize)
      : _sceneOverlay = false,
        _captureSvgPaths = true;

  _SvgCanvas.sceneOverlay()
      : commands = null,
        sliceSize = null,
        _sceneOverlay = true,
        _captureSvgPaths = false;

  final List<AvatarDrawCommand>? commands;
  final double? sliceSize;
  final bool _sceneOverlay;
  final bool _captureSvgPaths;
  static const _identity = (a: 1.0, b: 0.0, c: 0.0, d: 1.0, x: 0.0, y: 0.0);
  final _defs = StringBuffer();
  final _draws = StringBuffer();
  final _saved = <({AvatarAffineTransform matrix, bool layer})>[];
  final _paths = Map<Path, String>.identity();
  final _sourcePaths = <(String, PathFillType), String>{};
  AvatarAffineTransform _matrix = _identity;
  final _gradientIds = <String>{};

  @override
  void save() => _saved.add((matrix: _matrix, layer: false));

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    _saved.add((matrix: _matrix, layer: true));
    if (commands case final commands?) {
      commands.add(AvatarOpacityLayer._(paint.color.a));
    } else {
      _draws.write('<g opacity="${_svgNumber(paint.color.a)}">');
    }
  }

  @override
  void restore() {
    final saved = _saved.removeLast();
    _matrix = saved.matrix;
    if (saved.layer) {
      if (commands case final commands?) {
        commands.add(const AvatarEndLayer._());
      } else {
        _draws.write('</g>');
      }
    }
  }

  @override
  void translate(double dx, double dy) => _apply(1, 0, 0, 1, dx, dy);

  @override
  void scale(double sx, [double? sy]) => _apply(sx, 0, 0, sy ?? sx, 0, 0);

  @override
  void rotate(double radians) {
    final c = math.cos(radians);
    final s = math.sin(radians);
    _apply(c, s, -s, c, 0, 0);
  }

  @override
  void transform(Float64List matrix4) => _apply(
      matrix4[0], matrix4[1], matrix4[4], matrix4[5], matrix4[12], matrix4[13]);

  void _apply(double a, double b, double c, double d, double x, double y) {
    final m = _matrix;
    _matrix = (
      a: m.a * a + m.c * b,
      b: m.b * a + m.d * b,
      c: m.a * c + m.c * d,
      d: m.b * c + m.d * d,
      x: m.a * x + m.c * y + m.x,
      y: m.b * x + m.d * y + m.y,
    );
  }

  @override
  void drawPath(Path path, Paint paint, {String? Function()? pathData}) {
    if (commands case final commands?) {
      if (paint.color.a > 0) {
        commands.add(AvatarPathCommand._(path, _matrix,
            color: paint.color,
            sourcePath: _captureSvgPaths ? pathData?.call() : null,
            strokeWidth: paint.style == PaintingStyle.stroke
                ? paint.strokeWidth
                : null));
      }
    } else {
      _drawSolidPath(path, paint.color, pathData: pathData);
    }
  }

  void drawMarkCapsule(Rect rect, Color color, {required bool builtIn}) {
    final radius = rect.width / 2;
    final path = Path()..addRRect(_markCapsuleOutline(rect, builtIn: builtIn));
    if (commands != null && !_captureSvgPaths) {
      drawPath(path, Paint()..color = color);
      return;
    }
    // Match the authored dimensions in the Canvas path. Built-in marks
    // use the upstream formatter, including its two-decimal arc radii.
    String coordinate(double value) =>
        builtIn ? _sceneRounded(value) : value.toString();
    final r = coordinate(radius);
    final left = coordinate(rect.left);
    final right = coordinate(rect.right);
    final top = coordinate(rect.top + radius);
    final bottom = coordinate(rect.bottom - radius);
    final center = coordinate(rect.center.dy);
    final source = rect.width == rect.height
        ? 'M$right ${center}A$r $r 0 1 1 $left ${center}A$r $r 0 1 1 $right ${center}Z'
        : 'M$left ${top}A$r $r 0 0 1 $right ${top}L$right $bottom'
            'A$r $r 0 0 1 $left ${bottom}Z';
    if (commands != null) {
      drawPath(path, Paint()..color = color, pathData: () => source);
    } else {
      _drawSolidPath(path, color, source: source);
    }
  }

  // The reference nests the whole frame under the body transform, then
  // cancels it locally for ribbons and marks that stay in the viewport.
  bool _beginFrameTransform(Rect bounds, AvatarPose pose) {
    final previous = _matrix;
    AvatarPainter._applyRoot(this, bounds, pose);
    final (a: a, b: b, c: c, d: d, x: x, y: y) = _matrix;
    final determinant = a * d - b * c;
    if (!determinant.isFinite || determinant == 0) {
      _matrix = previous;
      return false;
    }
    double rounded(double value) => _sceneRound(value, 10000);
    // A custom pose can collapse the serialized body transform.
    if (rounded(a) * rounded(d) == rounded(b) * rounded(c)) {
      _matrix = previous;
      return false;
    }
    _draws.write('<g transform="matrix(${_matrixText()})">');
    _matrix = (
      a: d / determinant,
      b: -b / determinant,
      c: -c / determinant,
      d: a / determinant,
      x: (c * y - d * x) / determinant,
      y: (b * x - a * y) / determinant,
    );
    return true;
  }

  void _endFrameTransform() => _draws.write('</g>');

  String _matrixText() {
    final m = _matrix;
    return '${_sceneRounded(m.a, 10000)} ${_sceneRounded(m.b, 10000)} '
        '${_sceneRounded(m.c, 10000)} ${_sceneRounded(m.d, 10000)} '
        '${_sceneRounded(m.x)} ${_sceneRounded(m.y)}';
  }

  void drawEyePill(Rect rect, Color color) {
    final matrix = _matrixText();
    _draws.write('<rect x="${_sceneRounded(rect.left)}" '
        'y="${_sceneRounded(rect.top)}" width="${_sceneRounded(rect.width)}" '
        'height="${_sceneRounded(rect.height)}" '
        'rx="${_sceneRounded(rect.shortestSide / 2)}" '
        'fill="${_svgColor(color)}" fill-opacity="${_svgNumber(color.a)}" '
        'transform="matrix($matrix)"/>');
  }

  void drawEyeArc(String data, double width, Color color) {
    final matrix = _matrixText();
    _draws.write('<path d="$data" fill="none" stroke="${_svgColor(color)}" '
        'stroke-width="${_sceneRounded(width)}" stroke-linecap="round" '
        'stroke-opacity="${_svgNumber(color.a)}" transform="matrix($matrix)"/>');
  }

  void drawGradient(Path path, Offset from, Offset to, List<Color> colors,
      {required String Function() pathData}) {
    if (commands case final commands?) {
      commands.add(AvatarPathCommand._(path, _matrix,
          sourcePath: _captureSvgPaths ? pathData() : null,
          gradient: AvatarLinearGradient._(from, to, colors)));
      return;
    }
    final x1 = _svgRibbonCoordinate(from.dx);
    final y1 = _svgRibbonCoordinate(from.dy);
    final x2 = _svgRibbonCoordinate(to.dx);
    final y2 = _svgRibbonCoordinate(to.dy);
    final attributes = 'gradientUnits="userSpaceOnUse" '
        'x1="$x1" y1="$y1" x2="$x2" y2="$y2"';
    final stops = StringBuffer();
    final stopKeys = <String>[];
    for (var i = 0; i < colors.length; i++) {
      final color = colors[i];
      final hex = _svgColor(color);
      final opacity = _svgNumber(color.a);
      // The reference accepts opaque palette colors. Include the opacity
      // when a Flutter color supplies a translucent gradient.
      stopKeys.add(color.a == 1 ? hex : '$hex/$opacity');
      stops.write('<stop offset="${_svgNumber(i / (colors.length - 1))}" '
          'stop-color="$hex"');
      if (color.a != 1) stops.write(' stop-opacity="$opacity"');
      stops.write('/>');
    }
    final key = '$x1,$y1,$x2,$y2,${stopKeys.join(',')}';
    final id = 'oba-g${avatarSeed(key).toRadixString(36)}';
    if (_gradientIds.add(id)) {
      _defs.write(
          '<linearGradient id="$id" $attributes>$stops</linearGradient>');
    }
    if (_sceneOverlay) {
      _draws.write('<path d="${pathData()}" fill="url(#$id)"/>');
    } else {
      _drawPath(path, 'url(#$id)', 1, pathData: pathData);
    }
  }

  void drawSourcePath(Path path, Paint paint, String source) {
    if (commands != null) {
      drawPath(path, paint, pathData: () => _canonicalSvgPath(source));
    } else {
      _drawSolidPath(path, paint.color, source: source);
    }
  }

  void drawSlicePath(Path path, Paint paint, List<List<Offset>> contours) {
    drawPath(path, paint, pathData: () => svgSliceContours(contours));
  }

  void _drawSolidPath(Path path, Color color,
      {String? source, String? Function()? pathData}) {
    if (_sceneOverlay) {
      final data = source == null
          ? pathData?.call() ?? _svgPath(path)
          : _canonicalSvgPath(source);
      final rule =
          path.fillType == PathFillType.evenOdd ? 'evenodd' : 'nonzero';
      _draws.write('<path d="$data" fill="currentColor" '
          'fill-rule="$rule" transform="matrix(${_matrixText()})"/>');
      return;
    }
    _drawPath(path, _svgColor(color), color.a,
        source: source, pathData: pathData);
  }

  void _drawPath(Path path, String fill, double opacity,
      {String? source, String? Function()? pathData}) {
    if (opacity <= 0) return;
    final rule = path.fillType;
    String define(String id, String data) {
      final fillRule = rule == PathFillType.evenOdd ? 'evenodd' : 'nonzero';
      _defs.write('<path id="$id" fill-rule="$fillRule" d="$data"/>');
      return id;
    }

    final String id;
    if (source != null) {
      id = _sourcePaths.putIfAbsent((source, rule), () {
        return define('@@s${_sourcePaths.length}', _canonicalSvgPath(source));
      });
    } else {
      id = _paths.putIfAbsent(
          path,
          () => define(
              '@@p${_paths.length}', pathData?.call() ?? _svgPath(path)));
    }
    final matrix = _matrixText();
    final alpha = opacity < 1 ? ' opacity="${_svgNumber(opacity)}"' : '';
    _draws.write(
        '<use href="#$id" fill="$fill"$alpha transform="matrix($matrix)"/>');
  }

  String finish(String label, double? size, Rect box) {
    final semantics = label.isEmpty
        ? 'aria-hidden="true"'
        : 'role="img" aria-label="${const HtmlEscape(HtmlEscapeMode.attribute).convert(label)}"';
    final title = label.isEmpty
        ? ''
        : '<title>${const HtmlEscape(HtmlEscapeMode.element).convert(label)}</title>';
    final dimension = size != null && size.isFinite && size > 0
        ? _sceneRounded(size.clamp(8.0, 4096.0))
        : null;
    final dims =
        dimension == null ? '' : ' width="$dimension" height="$dimension"';
    final viewBox =
        [box.left, box.top, box.width, box.height].map(_svgNumber).join(' ');
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="$viewBox"$dims $semantics overflow="visible">'
        '$title${finishContent()}</svg>';
  }

  String finishContent() {
    if (_draws.isEmpty) return '';
    final content =
        _defs.isEmpty ? _draws.toString() : '<defs>$_defs</defs>$_draws';
    final prefix = 'oba-${avatarSeed(content).toRadixString(36)}-';
    return content.replaceAll('@@', prefix);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
      'SVG export cannot record ${invocation.memberName}.');
}

String _canonicalSvgPath(String source) {
  final data = StringBuffer();
  parseAvatarMarkPath(source, canonical: data);
  return data.toString();
}

Path _happyArc(Offset center, double width, double height) {
  final half = width * .72;
  final base = eyePathCoordinate(center.dy + height * .1);
  return Path()
    ..moveTo(eyePathCoordinate(center.dx - half), base)
    ..quadraticBezierTo(
        eyePathCoordinate(center.dx),
        eyePathCoordinate(center.dy - height * .42),
        eyePathCoordinate(center.dx + half),
        base);
}

String _happyArcPath(Offset center, double width, double height) {
  final half = width * .72;
  final base = _sceneRounded(center.dy + height * .1);
  return 'M${_sceneRounded(center.dx - half)} $base'
      'Q${_sceneRounded(center.dx)} ${_sceneRounded(center.dy - height * .42)} '
      '${_sceneRounded(center.dx + half)} $base';
}

String _svgRibbonCoordinate(double value) =>
    _svgNumber((value * 100 + .5).floor() / 100);

String _svgRibbonPolygon(List<Offset> points) {
  final data = StringBuffer();
  for (final (index, point) in points.indexed) {
    data.write(
        '${index == 0 ? 'M' : 'L'}${_svgRibbonCoordinate(point.dx)} ${_svgRibbonCoordinate(point.dy)}');
  }
  return (data..write('Z')).toString();
}

String _svgPath(Path path) {
  final data = StringBuffer();
  for (final contour in path.computeMetrics()) {
    if (contour.length <= 0) continue;
    // Path exposes measured contours rather than its original verbs. Sample
    // densely enough to preserve curved slices without rasterizing the frame.
    final count = (contour.length / .25).ceil();
    for (var i = 0; i <= count; i++) {
      final p =
          contour.getTangentForOffset(contour.length * i / count)!.position;
      data.write(
          '${i == 0 ? 'M' : 'L'}${_svgNumber(p.dx)} ${_svgNumber(p.dy)}');
    }
    if (contour.isClosed) data.write('Z');
  }
  return data.toString();
}

String _svgNumber(double value) {
  if (value.abs() < .000005) return '0';
  return value.toStringAsFixed(5).replaceFirst(RegExp(r'\.?0+$'), '');
}

String _svgColor(Color color) {
  final srgb = srgbColor(color);
  return '#${srgbHexByte(srgb.r)}${srgbHexByte(srgb.g)}${srgbHexByte(srgb.b)}';
}
