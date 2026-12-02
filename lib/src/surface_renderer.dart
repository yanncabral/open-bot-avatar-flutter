import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;

import 'volume.dart';
import 'fiber_texture.dart';
import 'dye_ramp.dart';

typedef _AtlasKey = (AvatarVolume volume, bool highQuality, bool fluffy);
typedef _SurfaceRaster = ({Image image, List<double> uniforms});
typedef _AtlasData = ({Image image, SurfaceField field});
typedef _LoadResult<T> = (T?, Object?, StackTrace?);

// Shared engine callbacks outlive the first caller's zone. Carry failures as
// values so callers in other error zones can still handle them.
Future<_LoadResult<T>> _loadInRoot<T>(Future<T> Function() load) =>
    Zone.root.run(() async {
      try {
        return (await load(), null, null);
      } catch (error, stack) {
        return (null, error, stack);
      }
    });

class _SurfaceAtlas {
  _SurfaceAtlas(this.key);

  static final _live = <_AtlasKey, _SurfaceAtlas>{};
  final _AtlasKey key;
  late final Future<_LoadResult<_AtlasData>> data = _loadInRoot(_upload);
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
    final buffer = await ImmutableBuffer.fromUint8List(field.takeBytes());
    ImageDescriptor? descriptor;
    Codec? codec;
    try {
      descriptor = ImageDescriptor.raw(buffer,
          width: field.textureWidth,
          height: field.textureHeight,
          pixelFormat: PixelFormat.rgba8888);
      codec = await descriptor.instantiateCodec();
      final image = (await codec.getNextFrame()).image;
      _image = image;
      return (image: image, field: field);
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  void release() {
    _users--;
    if (_users == 0) {
      _live.remove(key);
      _image?.dispose();
    }
  }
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
  _SurfaceRaster? _bodyRaster, _capsuleRaster;
  DyeRamp? _dye;
  Color? _dyeColor;

  static final _programs = <bool, Future<_LoadResult<FragmentProgram>>>{};

  static Future<FragmentProgram> _loadProgram(bool fluffy) async {
    final asset = fluffy ? 'shaders/fluffy.frag' : 'shaders/glass.frag';
    try {
      return await FragmentProgram.fromAsset('packages/open_bot_avatar/$asset');
    } on Exception {
      return FragmentProgram.fromAsset(asset);
    }
  }

  static Future<SurfaceRenderer> load(AvatarVolume volume,
      {required bool highQuality, bool fluffy = false}) async {
    final pending = _programs.putIfAbsent(
        fluffy, () => _loadInRoot(() => _loadProgram(fluffy)));
    final (program, error, stack) = await pending;
    if (program == null) {
      if (identical(_programs[fluffy], pending)) _programs.remove(fluffy);
      Error.throwWithStackTrace(error!, stack!);
    }
    final fibers = fluffy ? await FiberTexture.image : null;
    final atlas =
        _SurfaceAtlas.acquire((volume, !fluffy && highQuality, fluffy));
    try {
      final (data, atlasError, atlasStack) = await atlas.data;
      if (data == null) Error.throwWithStackTrace(atlasError!, atlasStack!);
      return SurfaceRenderer._(
          program, data.image, data.field, volume, fibers, atlas);
    } catch (_) {
      atlas.release();
      rethrow;
    }
  }

  void body(Canvas canvas,
      {required List<Path> eyes,
      required double eyeScale,
      required Color color,
      required Color ink,
      required double pixelSize,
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
      pixelSize: pixelSize,
      view: [cy, sy * sp, -sy * cp, 0, cp, sp, sy, -cy * sp, cy * cp],
      color: color,
      ink: ink,
      eyes: eyes,
      eyeScale: eyeScale,
    );
  }

  bool get highQuality => _atlas.key.$2;

  static bool markHighQuality(AvatarVolume model, double pixelsPerUnit) =>
      markDensity(model.markPlacement!.scale / pixelsPerUnit) >= 1.4;

  void outlineMark(Canvas canvas, Color color, double pixelSize) {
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
          pixelSize: 1 / markDensity(pixelSize * placement.scale),
          cy: 1,
          sy: 0,
          cp: 1,
          sp: 0);
    } finally {
      canvas.restore();
    }
  }

  static double markDensity(double pixelSize) => math
      .pow(2, (math.log(1.12 / pixelSize) / math.ln2).ceil())
      .clamp(.5, 8.0)
      .toDouble();

  void capsule(Canvas canvas, Rect bounds, Color color, double pixelSize) {
    // Use the same model-space capsule for marks at every display size.
    const r = 12.0;
    final aspect = (1000 * bounds.height / bounds.width).round() / 1000;
    final halfHeight = r * aspect;
    final h = math.max(0.0, halfHeight - r);
    final unit = bounds.width / (2 * r);
    final density = markDensity(pixelSize / unit);
    final radius =
        (math.sqrt(2 * r * r + halfHeight * halfHeight) + 4).ceilToDouble();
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
          pixelSize: 1 / density,
          view: const [1, 0, 0, 0, 1, 0, 0, 0, 1],
          color: color,
          ink: const Color(0),
          eyes: const [],
          eyeScale: 1);
    } finally {
      canvas.restore();
    }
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
    required double pixelSize,
    required List<double> view,
    required Color color,
    required Color ink,
    required List<Path> eyes,
    required double eyeScale,
  }) {
    final field = _field;
    final boxes = ink.a == 0
        ? const <Rect>[]
        : eyes.map((path) => path.getBounds()).toList();
    final socketDepths = [
      for (var i = 0; i < boxes.length; i++)
        _volume.socketDepth(_volume.eyePlanes[i].center, eyeScale) + .8,
    ];
    final pigment = color.withValues(alpha: 1);
    if (_fibers != null && _dyeColor != pigment) {
      final dye = DyeRamp(pigment);
      _dye?.image.dispose();
      _dye = dye;
      _dyeColor = pigment;
    }
    final values = <double>[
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
      pixelSize,
      capsuleRadius > 0 ? 1 : 0,
      capsuleRadius,
      capsuleStem,
      ...view,
      color.r,
      color.g,
      color.b,
      ink.r,
      ink.g,
      ink.b,
      for (var i = 0; i < 2; i++)
        if (i < boxes.length) ...[
          boxes[i].center.dx,
          boxes[i].center.dy,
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
          boxes[i].height
        ] else ...[
          0,
          0
        ],
      for (var i = 0; i < 2; i++)
        ..._outline(i < boxes.length ? eyes[i] : null,
            i < boxes.length ? boxes[i].center : Offset.zero),
      ink.a,
      if (_dye case final dye?) dye.yellow,
    ];

    final bounds = Rect.fromCircle(center: center, radius: radius);
    final capsule = capsuleRadius > 0;
    var cached = capsule ? _capsuleRaster : _bodyRaster;
    if (cached == null || !listEquals(cached.uniforms, values)) {
      final image = _rasterize(shader, values, bounds, pixelSize);
      cached?.image.dispose();
      cached = (image: image, uniforms: values);
      if (capsule) {
        _capsuleRaster = cached;
      } else {
        _bodyRaster = cached;
      }
    }
    final image = cached.image;
    final source =
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    canvas.drawImageRect(
        image,
        source,
        bounds,
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color.from(alpha: color.a, red: 1, green: 1, blue: 1));
  }

  Image _rasterize(FragmentShader shader, List<double> values, Rect bounds,
      double pixelSize) {
    for (var i = 0; i < values.length; i++) {
      shader.setFloat(i, values[i]);
    }
    shader.setImageSampler(0, _image);
    final fibers = _fibers;
    if (fibers != null) {
      shader.setImageSampler(1, fibers);
      shader.setImageSampler(2, _dye!.image);
    }
    final pixels = (bounds.width / pixelSize).ceil().clamp(32, 1024);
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

  static Iterable<double> _outline(Path? path, Offset center) sync* {
    final metric = path?.computeMetrics().firstOrNull;
    for (var i = 0; i < 24; i++) {
      final sample =
          metric?.getTangentForOffset(metric.length * i / 24)?.position;
      final point = sample == null ? Offset.zero : sample - center;
      yield point.dx;
      yield point.dy;
    }
  }

  void dispose() {
    _dye?.image.dispose();
    _bodyRaster?.image.dispose();
    _capsuleRaster?.image.dispose();
    _body.dispose();
    _capsule.dispose();
    _atlas.release();
  }
}
