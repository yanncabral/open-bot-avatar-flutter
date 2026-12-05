part of 'painter.dart';

/// A frame in model coordinates, using SVG paths and pre-rendered bitmaps.
typedef FlatCanvasDraw = ({
  ({ui.Image image, ui.Image owner, Rect source, Rect target})? bitmap,
  String? data,
  Rect? pill,
  List<Offset>? polygon,
  bool? frontRibbon,
  FlatCanvasLayer? layer,
  AvatarAffineTransform transform,
  bool evenOdd,
  Color? color,
  double? strokeWidth,
  AvatarLinearGradient? gradient,
});

class FlatCanvasLayer {
  FlatCanvasLayer(this.opacity);

  final double opacity;
}

typedef FlatThumbnail = ({String svg, int side, int left, int top});

/// Uses the standalone SVG commands that the original flat still embeds.
FlatThumbnail captureFlatThumbnail(
    AvatarPainter painter, double scale, Offset origin,
    {int? viewportSide}) {
  final ({int left, int top, int side}) fit;
  if (viewportSide != null) {
    fit = (left: 0, top: 0, side: viewportSide);
  } else {
    final frame = FlatCanvasFrame.capture(painter, null);
    fit = frame.layout(scale, origin);
  }
  final sink = _SvgCanvas();
  AvatarPainter(
    geometry: painter.geometry,
    frame: painter.frame,
    depth: painter.depth,
    material: AvatarMaterial.flat,
    color: painter.color,
    eyeColor: painter.eyeColor,
    flatThumbnail: true,
  ).paint(sink, const Size.square(100));
  // Keep the fractional part of the fitted viewBox and its original scale.
  final left = (fit.left - origin.dx) / scale;
  final top = (fit.top - origin.dy) / scale;
  final size = fit.side / scale;
  final svg = '<svg xmlns="http://www.w3.org/2000/svg" '
      'width="${fit.side}" height="${fit.side}" '
      'viewBox="$left $top $size $size">${sink.finishContent()}</svg>';
  return (svg: svg, side: fit.side, left: fit.left, top: fit.top);
}

class FlatCanvasFrame {
  FlatCanvasFrame._(this.draws, this.bounds, this.cap,
      [this._images = const []]);

  static FlatCanvasFrame capture(AvatarPainter painter, double? sliceSize,
      {AvatarPose? retainedView,
      double? materialDensity,
      bool ribbonsOnly = false,
      List<RibbonPiece>? ribbonPieces}) {
    final sink = _FlatCanvasCapture(sliceSize,
        ribbonsOnly: ribbonsOnly, ribbonPieces: ribbonPieces);
    final viewFrame = retainedView == null
        ? null
        : ValueNotifier(AvatarFrame(
            AvatarPose(
              yaw: retainedView.yaw,
              pitch: retainedView.pitch,
              gaze: retainedView.gaze,
              blink: retainedView.blink,
              squintLeft: retainedView.squintLeft,
              squintRight: retainedView.squintRight,
              arc: retainedView.arc,
              slit: retainedView.slit,
            ),
            0,
            false));
    try {
      AvatarPainter(
        geometry: painter.geometry,
        frame: viewFrame ?? painter.frame,
        depth: painter.depth,
        material: painter.material,
        bodyImage: ribbonsOnly
            ? null
            : painter.liveBodyImage?.call() ?? painter.bodyImage,
        surface: ribbonsOnly ? null : painter.surface,
        capsuleSurface: ribbonsOnly ? null : painter.capsuleSurface,
        devicePixelRatio: materialDensity ?? painter.devicePixelRatio,
        markImages: ribbonsOnly ? const {} : painter.markImages,
        markSurfaces: ribbonsOnly ? const {} : painter.markSurfaces,
        color: painter.color,
        eyeColor: painter.eyeColor,
        flatThumbnail: painter.flatThumbnail,
      ).paint(sink, const Size.square(100));
      // Fit the flat silhouettes with the material's margin, independent
      // of the transparent pixels around its textures.
      final bounds = sink._images.isEmpty
          ? sink.bounds
          : capture(painter, sliceSize, ribbonsOnly: true).bounds?.inflate(3);
      return FlatCanvasFrame._(sink.draws, bounds,
          painter.geometry.extent(painter.depth), sink._images.values.toList());
    } catch (_) {
      for (final image in sink._images.values) {
        image.dispose();
      }
      rethrow;
    } finally {
      viewFrame?.dispose();
    }
  }

  static Rect materialViewport(
      AvatarPainter painter, double side, double density, Offset pixelOrigin,
      {AvatarPose? retainedView}) {
    final silhouette =
        capture(painter, side, retainedView: retainedView, ribbonsOnly: true);
    final fit = silhouette.layout(density, pixelOrigin, materialMargin: 3);
    return Rect.fromLTWH(fit.left.toDouble(), fit.top.toDouble(),
        fit.side.toDouble(), fit.side.toDouble());
  }

  final List<ui.Image> _images;

  bool get hasImages => _images.isNotEmpty;

  void disposeImages() {
    for (final image in _images) {
      image.dispose();
    }
  }

  final List<FlatCanvasDraw> draws;
  final Rect? bounds;
  final Rect cap;

  FlatCanvasFrame ribbons({required bool front, required double margin}) =>
      FlatCanvasFrame._(
          draws.where((draw) => draw.frontRibbon == front).toList(),
          bounds?.inflate(margin),
          cap.inflate(margin));

  ({int left, int top, int side}) layout(double scale, Offset origin,
      {double materialMargin = 0}) {
    final bounds = this.bounds?.inflate(materialMargin);
    var fit = cap;
    if (bounds != null) {
      final padded = bounds.inflate(8);
      final side = padded.longestSide;
      final inCap = bounds.left >= cap.left &&
          bounds.top >= cap.top &&
          bounds.right <= cap.right &&
          bounds.bottom <= cap.bottom;
      if (side < cap.width || !inCap) {
        fit = Rect.fromLTWH((padded.left + padded.right - side) / 2,
            (padded.top + padded.bottom - side) / 2, side, side);
      }
    }
    return (
      left: (fit.left * scale + origin.dx).floor(),
      top: (fit.top * scale + origin.dy).floor(),
      side: (fit.width * scale).ceil() + 1,
    );
  }
}

class _FlatCanvasCapture extends _SvgCanvas {
  _FlatCanvasCapture(double? size,
      {required this.ribbonsOnly, this.ribbonPieces})
      : super(null, size);

  final bool ribbonsOnly;
  final List<RibbonPiece>? ribbonPieces;

  final draws = <FlatCanvasDraw>[];
  final _images = Map<ui.Image, ui.Image>.identity();
  Rect? bounds;
  Rect? localBoundsOverride;
  FlatCanvasLayer? _layer;

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    assert(_layer == null);
    _saved.add((matrix: _matrix, layer: true));
    _layer = FlatCanvasLayer(paint.color.a);
  }

  @override
  void restore() {
    final saved = _saved.removeLast();
    _matrix = saved.matrix;
    if (saved.layer) _layer = null;
  }

  // Raster output uses the full composed transform for each individual draw.
  @override
  bool _beginFrameTransform(Rect bounds, AvatarPose pose) => false;

  void applyMaterialMarkTransform(
      Rect bounds, AvatarPose pose, Float64List local) {
    final previous = _matrix;
    _matrix = _SvgCanvas._identity;
    AvatarPainter._applyRoot(this, bounds, pose);
    final root = _matrix;
    final (a: a, b: b, c: c, d: d, x: x, y: y) = root;
    final determinant = a * d - b * c;
    if (!determinant.isFinite || determinant == 0) {
      _matrix = previous;
      transform(local);
      return;
    }
    // Compose root * (inverse(root) * mark), as the source painter does.
    // Rounding that product to an axis-aligned transform changes sampling.
    _matrix = (
      a: d / determinant,
      b: -b / determinant,
      c: -c / determinant,
      d: a / determinant,
      x: (c * y - d * x) / determinant,
      y: (b * x - a * y) / determinant,
    );
    transform(local);
    final mark = _matrix;
    _matrix = root;
    _apply(mark.a, mark.b, mark.c, mark.d, mark.x, mark.y);
    final result = _matrix;
    _matrix = previous;
    _apply(result.a, result.b, result.c, result.d, result.x, result.y);
  }

  void _capture(Rect localBounds,
      {({ui.Image image, ui.Image owner, Rect source, Rect target})? bitmap,
      String? data,
      Rect? pill,
      List<Offset>? polygon,
      bool? frontRibbon,
      bool evenOdd = false,
      Color? color,
      double? strokeWidth,
      AvatarLinearGradient? gradient}) {
    final m = _matrix;
    for (final point in [
      localBounds.topLeft,
      localBounds.topRight,
      localBounds.bottomLeft,
      localBounds.bottomRight,
    ]) {
      final x = m.a * point.dx + m.c * point.dy + m.x;
      final y = m.b * point.dx + m.d * point.dy + m.y;
      final pointBounds = Rect.fromLTRB(x, y, x, y);
      bounds = bounds?.expandToInclude(pointBounds) ?? pointBounds;
    }
    if (ribbonsOnly && frontRibbon == null) return;
    draws.add((
      bitmap: bitmap,
      data: data,
      pill: pill,
      polygon: polygon,
      frontRibbon: frontRibbon,
      layer: _layer,
      transform: m,
      evenOdd: evenOdd,
      color: color,
      strokeWidth: strokeWidth,
      gradient: gradient,
    ));
  }

  @override
  void _drawSolidPath(Path path, Color color,
      {String? source, String? Function()? pathData}) {
    if (color.a <= 0) return;
    final data = ribbonsOnly
        ? null
        : source == null
            ? pathData?.call() ?? _svgPath(path)
            : _canonicalSvgPath(source);
    _capture(localBoundsOverride ?? path.getBounds(),
        data: data,
        color: color,
        evenOdd: path.fillType == PathFillType.evenOdd);
  }

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) {
    if (ribbonsOnly) return;
    // A later capsule can evict this texture before the browser reads it.
    final retained = _images.putIfAbsent(image, image.clone);
    _capture(dst,
        bitmap: (image: retained, owner: image, source: src, target: dst),
        color: paint.color);
  }

  @override
  void drawEyePill(Rect rect, Color color) {
    _capture(rect, pill: rect, color: color);
  }

  @override
  void drawEyeArc(String data, double width, Color color) {
    _capture(_svgPointBounds(data).inflate(width),
        data: data, color: color, strokeWidth: width);
  }

  void drawRibbon(
      List<Offset> points, Offset from, Offset to, List<Color> colors,
      {required bool front}) {
    _capture(sliceContourBounds([points]),
        polygon: points,
        frontRibbon: front,
        gradient: AvatarLinearGradient._(from, to, colors));
  }

  static final _coordinate = RegExp(r'-?\d+(?:\.\d+)?');

  static Rect _svgPointBounds(String path) {
    final numbers =
        _coordinate.allMatches(path).map((m) => double.parse(m[0]!)).iterator;
    Rect? bounds;
    while (numbers.moveNext()) {
      final x = numbers.current;
      if (!numbers.moveNext()) break;
      final y = numbers.current;
      final point = Rect.fromLTRB(x, y, x, y);
      bounds = bounds?.expandToInclude(point) ?? point;
    }
    return bounds ?? Rect.zero;
  }
}
