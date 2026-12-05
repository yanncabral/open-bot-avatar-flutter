import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;

import 'volume.dart';
import 'render_resources.dart';
import 'fiber_texture.dart';
import 'fluffy_socket.dart';
import 'fluffy_webgl_stub.dart' if (dart.library.js_interop) 'fluffy_webgl.dart'
    show glassQuantizesVolumeWeights;
import 'dye_ramp.dart';
import 'srgb.dart';

typedef _AtlasKey = (AvatarVolume volume, bool highQuality, bool fluffy);
typedef _GlassView = ({double cy, double sy, double cp, double sp});
typedef _SurfaceRaster = ({
  Image image,
  List<double> uniforms,
  _GlassView? glassView,
});
typedef _AtlasData = ({Image image, SurfaceField field});
typedef _CapsuleKey = (bool fluffy, double aspect, double density, Color color);

class _SurfaceAtlas {
  _SurfaceAtlas(this.key);

  static final _live = <_AtlasKey, _SurfaceAtlas>{};
  final _AtlasKey key;
  late final Future<RenderLoadResult<_AtlasData>> data =
      loadInRenderZone(_upload);
  Image? _image;
  int _users = 0;

  static _SurfaceAtlas acquire(_AtlasKey key) {
    final atlas = _live.putIfAbsent(key, () => _SurfaceAtlas(key));
    atlas._users++;
    return atlas;
  }

  Future<_AtlasData> _upload() async {
    final (volume, highQuality, fluffy) = key;
    final field = fluffy
        ? await SurfaceField.bakeFluffyOffThread(volume)
        : SurfaceField.bake(volume, highQuality: highQuality);
    final image = await decodeRenderPixels(
        field.takeBytes(), field.textureWidth, field.textureHeight);
    _image = image;
    return (image: image, field: field);
  }

  void release() {
    _users--;
    if (_users == 0) {
      _live.remove(key);
      _image?.dispose();
    }
  }
}

class _SurfaceRequestCancelled implements Exception {
  const _SurfaceRequestCancelled();
}

/// Owns a pair of shader instances and shares their immutable volume texture.
class SurfaceRenderer {
  SurfaceRenderer._(FragmentProgram program, this._image, this._field,
      this._volume, this._fibers, this._atlas)
      : _body = program.fragmentShader(),
        _capsule = program.fragmentShader();

  final Image _image;
  final Image? _fibers;
  final _SurfaceAtlas _atlas;
  final SurfaceField _field;
  final AvatarVolume _volume;
  final FragmentShader _body, _capsule;
  _SurfaceRaster? _bodyRaster;
  ({Object key, Image image})? _retainedGlass;
  Image? _glassSockets;
  List<String>? _glassSocketShape;
  final _glassEyeTiles = <String, FluffySocket>{};
  // Capsules have an analytic field, independent of their avatar's atlas.
  static final _capsuleImages = <_CapsuleKey, Image>{};
  DyeRamp? _dye;
  Color? _dyeColor;

  static final _programs = <bool, Future<RenderLoadResult<FragmentProgram>>>{};

  static Future<FragmentProgram> _loadProgram(bool fluffy) async {
    final asset = fluffy ? 'shaders/fluffy.frag' : 'shaders/glass.frag';
    try {
      return await FragmentProgram.fromAsset('packages/open_bot_avatar/$asset');
    } on Exception {
      return FragmentProgram.fromAsset(asset);
    }
  }

  static Future<SurfaceRenderer> load(AvatarVolume volume,
      {required bool highQuality,
      bool fluffy = false,
      bool Function()? isObsolete}) async {
    if (isObsolete?.call() == true) throw const _SurfaceRequestCancelled();
    final pending = _programs.putIfAbsent(
        fluffy, () => loadInRenderZone(() => _loadProgram(fluffy)));
    final (program, error, stack) = await pending;
    if (program == null) {
      if (identical(_programs[fluffy], pending)) _programs.remove(fluffy);
      Error.throwWithStackTrace(error!, stack!);
    }
    final fibers = fluffy ? await FiberTexture.image : null;
    if (isObsolete?.call() == true) throw const _SurfaceRequestCancelled();
    final atlas =
        _SurfaceAtlas.acquire((volume, !fluffy && highQuality, fluffy));
    try {
      final (data, atlasError, atlasStack) = await atlas.data;
      if (data == null) Error.throwWithStackTrace(atlasError!, atlasStack!);
      if (isObsolete?.call() == true) throw const _SurfaceRequestCancelled();
      return SurfaceRenderer._(
          program, data.image, data.field, volume, fibers, atlas);
    } catch (_) {
      atlas.release();
      rethrow;
    }
  }

  void body(Canvas canvas,
      {required List<Path> eyes,
      Rect? materialViewport,
      double materialViewportPixelRatio = 1,
      List<Rect>? socketBounds,
      Uint8List? Function(int, Rect)? socketCoverage,
      Offset socketOffset = Offset.zero,
      bool plainPill = false,
      required double eyeScale,
      required Color color,
      required Color ink,
      required double pixelsPerUnit,
      required double cy,
      required double sy,
      required double cp,
      required double sp}) {
    final center = _volume.bounds.center;
    _paint(
      canvas,
      _body,
      center: center,
      radius: _field.radius,
      bottom: _volume.bounds.bottom,
      halfDepth: _field.halfDepth,
      capsuleRadius: 0,
      capsuleStem: 0,
      pixelsPerUnit: pixelsPerUnit,
      view: [cy, sy * sp, -sy * cp, 0, cp, sp, sy, -cy * sp, cy * cp],
      glassView: _fibers == null ? (cy: cy, sy: sy, cp: cp, sp: sp) : null,
      color: color,
      ink: ink,
      eyes: eyes,
      materialViewport: materialViewport,
      materialViewportPixelRatio: materialViewportPixelRatio,
      socketBounds: socketBounds,
      socketCoverage: socketCoverage,
      socketOffset: socketOffset,
      plainPill: plainPill,
      eyeScale: eyeScale,
    );
  }

  Image retainGlassFrame(Object key, int side, void Function(Canvas) paint) {
    final previous = _retainedGlass;
    if (previous?.key == key) return previous!.image;

    final recorder = PictureRecorder();
    Picture? picture;
    try {
      paint(Canvas(recorder));
      picture = recorder.endRecording();
      final image = picture.toImageSync(side, side);
      previous?.image.dispose();
      _retainedGlass = (key: key, image: image);
      return image;
    } finally {
      (picture ?? recorder.endRecording()).dispose();
    }
  }

  bool get highQuality => _atlas.key.$2;

  static bool markHighQuality(AvatarVolume model, double pixelsPerUnit) =>
      outlineDensity(model, pixelsPerUnit) >= 1.4;

  void outlineMark(Canvas canvas, Color color, double pixelsPerUnit) {
    final placement = _volume.markPlacement!;
    canvas.save();
    canvas.translate(placement.center.dx, placement.center.dy);
    canvas.scale(1 / placement.scale);
    canvas.translate(-50, -50);
    try {
      body(canvas,
          eyes: const [],
          eyeScale: 1,
          color: color,
          ink: const Color(0),
          pixelsPerUnit: outlineDensity(_volume, pixelsPerUnit),
          cy: 1,
          sy: 0,
          cp: 1,
          sp: 0);
    } finally {
      canvas.restore();
    }
  }

  static double outlineDensity(AvatarVolume model, double pixelsPerUnit) =>
      _markDensity(1.12 * pixelsPerUnit / model.markPlacement!.scale);

  static double capsuleDensity(Rect bounds, double pixelsPerUnit) =>
      _markDensity(1.12 * pixelsPerUnit * (bounds.width / 24));

  // The reference rounds up to a power of two. Compare directly to avoid
  // promoting a sprite at the boundary due to reciprocal or logarithm error.
  static double _markDensity(double requested) {
    for (final density in const [.5, 1.0, 2.0, 4.0]) {
      if (requested <= density) return density;
    }
    return 8;
  }

  bool capsule(Canvas canvas, Rect bounds, Color color, double pixelsPerUnit) {
    // Use the same model-space capsule for marks at every display size.
    const r = 12.0;
    final aspect = (1000 * bounds.height / bounds.width).roundToDouble() / 1000;
    final halfHeight = r * aspect;
    final h = math.max(0.0, halfHeight - r);
    final unit = bounds.width / (2 * r);
    final density = capsuleDensity(bounds, pixelsPerUnit);
    final radius =
        (math.sqrt(2 * r * r + halfHeight * halfHeight) + 4).ceilToDouble();
    // The shader takes its model dimensions as float32 uniforms.
    if (!radius.isFinite || radius > 3.4028234663852886e38) return false;
    final key = (_fibers != null, aspect, density, color.withValues(alpha: 1));
    canvas.save();
    canvas.translate(bounds.center.dx, bounds.center.dy);
    canvas.scale(unit);
    try {
      _paint(canvas, _capsule,
          center: Offset.zero,
          radius: radius,
          bottom: halfHeight,
          halfDepth: r,
          capsuleRadius: r,
          capsuleStem: h,
          pixelsPerUnit: density,
          view: const [1, 0, 0, 0, 1, 0, 0, 0, 1],
          color: color,
          ink: const Color(0),
          eyes: const [],
          eyeScale: 1,
          capsuleKey: key);
    } finally {
      canvas.restore();
    }
    return true;
  }

  void _paint(
    Canvas canvas,
    FragmentShader shader, {
    required Offset center,
    required double radius,
    required double bottom,
    required double halfDepth,
    required double capsuleRadius,
    required double capsuleStem,
    required double pixelsPerUnit,
    required List<double> view,
    _GlassView? glassView,
    required Color color,
    required Color ink,
    required List<Path> eyes,
    required double eyeScale,
    List<Rect>? socketBounds,
    Uint8List? Function(int, Rect)? socketCoverage,
    Offset socketOffset = Offset.zero,
    bool plainPill = false,
    _CapsuleKey? capsuleKey,
    Rect? materialViewport,
    double materialViewportPixelRatio = 1,
  }) {
    final bounds = Rect.fromCircle(center: center, radius: radius);
    final sprite =
        capsuleKey == null ? null : _capsuleImages.remove(capsuleKey);
    if (sprite != null) {
      _capsuleImages[capsuleKey!] = sprite;
      _drawRaster(canvas, sprite, bounds, color.a);
      return;
    }
    final diameter = 2 * radius;
    final pixels = (diameter * pixelsPerUnit).ceil().clamp(32, 1024);
    final field = _field;
    final boxes = ink.a == 0
        ? const <Rect>[]
        : socketBounds ?? eyes.map((path) => path.getBounds()).toList();
    final socketDepths = [
      for (var i = 0; i < boxes.length; i++)
        _volume.socketDepth(_volume.eyePlanes[i].center, eyeScale) + .8,
    ];
    final usesGlassSockets = _fibers == null && boxes.isNotEmpty;
    // The atlas stays in the neutral eye coordinates. The shader moves its
    // sampling regions by the gaze offset.
    final newSockets = usesGlassSockets &&
        _prepareGlassSockets(eyes, boxes, plainPill, socketCoverage);
    final pigment = srgbColor(color).withValues(alpha: 1);
    final eyeInk = srgbColor(ink);
    if (_fibers != null && _dyeColor != pigment) {
      final dye = DyeRamp(pigment);
      _dye?.image.dispose();
      _dye = dye;
      _dyeColor = pigment;
    }
    var values = <double>[
      if (_fibers == null) glassQuantizesVolumeWeights ? 1 : 0,

      field.gridX.toDouble(),
      field.gridY.toDouble(),
      field.gridZ.toDouble(),
      field.columns.toDouble(),
      field.textureWidth.toDouble(),
      field.textureHeight.toDouble(),
      field.origin.dx,
      field.origin.dy,
      field.z0,
      field.stepXY * (field.gridX - 1),
      field.stepXY * (field.gridY - 1),
      field.stepZ * (field.gridZ - 1),
      field.stepXY,
      field.stepZ,
      center.dx,
      center.dy,
      0,
      radius,
      halfDepth,
      bottom,
      // The glass edge filter uses the spacing of the allocated bitmap.
      // Its dimensions are rounded and clamped on the CPU.
      _fibers == null ? diameter / pixels : 1 / pixelsPerUnit,
      capsuleRadius > 0 ? 1 : 0,
      capsuleRadius,
      capsuleStem,
    ];
    final viewStart = values.length;
    values.addAll([
      ...view,
      pigment.r,
      pigment.g,
      pigment.b,
      eyeInk.r,
      eyeInk.g,
      eyeInk.b,
      for (var i = 0; i < 2; i++)
        if (i < boxes.length) ...[
          boxes[i].center.dx + socketOffset.dx,
          boxes[i].center.dy + socketOffset.dy,
          boxes[i].longestSide + 7.6,
          socketDepths[i],
        ] else ...[
          0,
          0,
          0,
          0
        ],
      for (var i = 0; i < 2; i++)
        if (i < boxes.length) ...[
          boxes[i].width,
          _fibers == null
              ? boxes[i].height * FluffySocket.exposure(boxes[i].size)
              : boxes[i].height
        ] else ...[
          0,
          0
        ],
      if (_fibers != null)
        for (var i = 0; i < 2; i++)
          ..._outline(i < boxes.length ? eyes[i] : null,
              i < boxes.length ? boxes[i].center : Offset.zero, 24),
      ink.a,
      if (_dye case final dye?) dye.yellow,
    ]);
    // WebGL records glass eye regions as float32 uniforms. Compare at the
    // same precision so changes too small to reach the shader reuse the image.
    if (glassView != null) values = Float32List.fromList(values);

    final Image image;
    if (capsuleKey != null) {
      image = _rasterize(shader, values, bounds, pixels);
      if (_capsuleImages.length == 8) {
        _capsuleImages.remove(_capsuleImages.keys.first)!.dispose();
      }
      _capsuleImages[capsuleKey] = image;
    } else {
      final cached = _bodyRaster;
      if (!newSockets &&
          cached != null &&
          _sameRaster(cached, values, glassView, viewStart, view.length,
              radius * pixelsPerUnit)) {
        image = cached.image;
      } else {
        image = _rasterize(shader, values, bounds, pixels);
        cached?.image.dispose();
        _bodyRaster = (image: image, uniforms: values, glassView: glassView);
      }
    }
    if (materialViewport != null &&
        drawMaterialQuad(
            canvas,
            image,
            bounds,
            materialViewport,
            Paint()
              ..color = Color.from(alpha: color.a, red: 1, green: 1, blue: 1),
            pixelRatio: materialViewportPixelRatio)) {
      return;
    }
    _drawRaster(canvas, image, bounds, color.a);
  }

  static bool _sameRaster(_SurfaceRaster cached, List<double> uniforms,
      _GlassView? view, int viewStart, int viewLength, double pixelRadius) {
    final previous = cached.glassView;
    if (view == null || previous == null) {
      return listEquals(cached.uniforms, uniforms);
    }
    final turn = (view.cy - previous.cy).abs() +
        (view.sy - previous.sy).abs() +
        (view.sp - previous.sp).abs() +
        (view.cp - previous.cp).abs();
    if (turn >= .06 / pixelRadius) return false;
    // Compare the inputs outside the view matrix exactly, including the
    // raster spacing, pigments, and eye regions.
    for (var i = 0; i < uniforms.length; i++) {
      if (i == viewStart) i += viewLength;
      if (cached.uniforms[i] != uniforms[i]) return false;
    }
    return true;
  }

  static void _drawRaster(
      Canvas canvas, Image image, Rect bounds, double alpha) {
    final source =
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    canvas.drawImageRect(
        image,
        source,
        bounds,
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color.from(alpha: alpha, red: 1, green: 1, blue: 1));
  }

  Image _rasterize(
      FragmentShader shader, List<double> values, Rect bounds, int pixels) {
    for (var i = 0; i < values.length; i++) {
      shader.setFloat(i, values[i]);
    }
    shader.setImageSampler(0, _image);
    final fibers = _fibers;
    if (fibers != null) {
      shader.setImageSampler(1, fibers);
      shader.setImageSampler(2, _dye!.image);
    } else {
      shader.setImageSampler(1, _glassSockets ?? _image);
    }
    final recorder = PictureRecorder();
    final raster = Canvas(recorder)
      ..scale(pixels / bounds.width)
      ..translate(-bounds.left, -bounds.top);
    raster.drawRect(bounds, Paint()..shader = shader);
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(pixels, pixels);
    } finally {
      picture.dispose();
    }
  }

  bool _prepareGlassSockets(List<Path> eyes, List<Rect> boxes, bool plainPill,
      Uint8List? Function(int, Rect)? socketCoverage) {
    final key = [
      for (var i = 0; i < boxes.length; i++)
        [
          if (plainPill && boxes[i].height < boxes[i].width) 1,
          (boxes[i].width * 10000).round(),
          (boxes[i].height * 10000).round(),
          for (final value in _outline(eyes[i], boxes[i].center, 40))
            (value * 10000).round(),
        ].join(','),
    ];
    if (listEquals(_glassSocketShape, key)) return false;
    const side = FluffySocket.tileSide;
    const width = 2 * side;
    final atlas = Uint8List(width * side)..fillRange(0, width * side, 255);
    for (var i = 0; i < eyes.length; i++) {
      final tile = _glassEyeTiles.putIfAbsent(
          key[i],
          () => FluffySocket(eyes[i], 0,
              bounds: boxes[i],
              plainPill: plainPill,
              canvasAlpha: socketCoverage?.call(i, boxes[i])));
      if (_glassEyeTiles.length > 48) {
        _glassEyeTiles.remove(_glassEyeTiles.keys.first);
      }
      tile.copyTileTo(atlas, i);
    }
    // Record one draw per gray value so the updated mask is available to
    // the runtime effect in this paint, including when exporting one frame.
    final shades = List.generate(255, (_) => <double>[]);
    for (var i = 0; i < atlas.length; i++) {
      final shade = atlas[i];
      if (shade == 255) continue;
      shades[shade].addAll([i % width + .5, i ~/ width + .5]);
    }
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawColor(const Color(0xffffffff), BlendMode.src);
    final paint = Paint()
      ..strokeWidth = 1
      ..isAntiAlias = false;
    for (var shade = 0; shade < shades.length; shade++) {
      if (shades[shade].isEmpty) continue;
      canvas.drawRawPoints(
          PointMode.points,
          Float32List.fromList(shades[shade]),
          paint..color = Color.fromARGB(255, shade, shade, shade));
    }
    final picture = recorder.endRecording();
    try {
      final image = picture.toImageSync(width, side);
      _glassSockets?.dispose();
      _glassSockets = image;
      _glassSocketShape = key;
      return true;
    } finally {
      picture.dispose();
    }
  }

  static Iterable<double> _outline(Path? path, Offset center, int count) sync* {
    final metric = path?.computeMetrics().firstOrNull;
    for (var i = 0; i < count; i++) {
      final sample =
          metric?.getTangentForOffset(metric.length * i / count)?.position;
      final point = sample == null ? Offset.zero : sample - center;
      yield point.dx;
      yield point.dy;
    }
  }

  void dispose() {
    _dye?.image.dispose();
    _bodyRaster?.image.dispose();
    _retainedGlass?.image.dispose();
    _glassSockets?.dispose();
    _glassEyeTiles.clear();
    _body.dispose();
    _capsule.dispose();
    _atlas.release();
  }
}
