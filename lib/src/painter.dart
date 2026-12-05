import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'custom_material.dart';
import 'definition.dart';
import 'eyes.dart';
import 'flat_canvas_live.dart';
import 'flat_canvas_stub.dart'
    if (dart.library.js_interop) 'flat_canvas_web.dart' show rasterizeEyeSocket;
import 'fluffy_socket.dart';
import 'flat_resolve.dart';
import 'surface_renderer.dart';
import 'motion.dart';
import 'marks.dart';
import 'ribbons.dart';
import 'render_resources.dart';
import 'ribbon_canvas_live.dart';
import 'srgb.dart';
import 'volume.dart';

part 'render_svg.dart';
part 'flat_canvas_frame.dart';
part 'render_scene.dart';

/// Surface finish for the silhouette and state marks.
enum AvatarMaterial { flat, fluffy, glass }

/// Chooses the canvas or layered scene rendering of a live avatar.
enum AvatarRenderer { canvas, scene }

/// Depth that preserves the natural proportions of the inferred volume.
const double avatarDefaultDepth = 6;

/// Normalizes and quantizes the depth shared by widgets and exports.
double avatarRenderDepth(double depth) => depth.isFinite
    ? (depth.clamp(0.0, 14.0) * 2).round() / 2
    : avatarDefaultDepth;

/// A square in viewBox units that contains the built-in poses and ribbons
/// across rotations. [material] includes the finish's drawing margin,
/// including when only the marks use that finish at zero depth.
/// Add room for custom marks drawn outside this box.
Rect avatarExtent(
  AvatarDefinition definition, {
  double depth = avatarDefaultDepth,
  AvatarMaterial material = AvatarMaterial.flat,
  AvatarCustomMaterial? customMaterial,
}) {
  depth = avatarRenderDepth(depth);
  final extent = AvatarGeometry(definition).extent(depth);
  if (customMaterial != null) return extent.inflate(customMaterial.margin);
  // Both reference surface finishes reserve three units around the frame.
  return material == AvatarMaterial.flat ? extent : extent.inflate(3);
}

typedef _GeometryKey = (
  String id,
  String path,
  double x,
  double y,
  double spacing,
  double scale
);

typedef AvatarEyeShapeInputs = ({
  Offset gaze,
  double left,
  double right,
  double arc,
  double slit
});

class AvatarGeometry {
  factory AvatarGeometry(AvatarDefinition definition) {
    final eyes = definition.eyes;
    final key = (
      definition.id,
      definition.path,
      eyes.x,
      eyes.y,
      eyes.spacing,
      eyes.scale
    );
    final geometry = _geometries.remove(key) ?? AvatarGeometry._(definition);
    _geometries[key] = geometry;
    if (_geometries.length > 12) _geometries.remove(_geometries.keys.first);
    return geometry;
  }

  static final _geometries = <_GeometryKey, AvatarGeometry>{};

  AvatarGeometry._(AvatarDefinition definition)
      : sourcePath = definition.path,
        eyes = definition.eyes,
        seed = avatarSeed(definition.id) {
    // Reuse the exact canonical path computed by the version 1 validator.
    _normalizedSource = validatedAvatarPath(definition) ?? _normalizeSource();
    path = parseAvatarPath(_normalizedSource,
        polygons: _polygons, reversedContours: _reversedContours);
    var scale = eyes.scale;
    for (final boost in [1.45, 1.38, 1.3, 1.22, 1.15, 1.08]) {
      if (_fits(eyes.scale * boost, Offset.zero, 3)) {
        scale = eyes.scale * boost;
        break;
      }
    }
    eyeScale = scale;
  }

  final String sourcePath;
  late final String _normalizedSource;

  String _normalizeSource() {
    final canonical = StringBuffer();
    parseAvatarPath(sourcePath, canonical: canonical);
    return canonical.toString();
  }

  late final _svgSource = _canonicalSvgPath(_normalizedSource);
  late final _svgContours = RegExp('M[^M]*')
      .allMatches(_svgSource)
      .map((match) => match[0]!)
      .toList();
  late final Path path;
  final _reversedContours = <Path>[];
  final _polygons = <List<Offset>>[];
  final AvatarEyes eyes;
  final int seed;
  late final double eyeScale;
  late final _left = _reach(const Offset(-1, 0));
  late final _right = _reach(const Offset(1, 0));
  late final _up = _reach(const Offset(0, -1));
  late final _down = _reach(const Offset(0, 1));
  final _volumes = <double, AvatarVolume>{};
  final _customMarkVolumes = <AvatarMarkOutlineKey, AvatarVolume?>{};
  Rect? _bounds;
  double? _depthPerUnit;
  RibbonRim? _rim;
  Color? _ribbonColor;
  List<List<Color>>? _ribbonPalette;

  RibbonRim _rims(Rect bounds) => _rim ??= RibbonRim(_polygons, bounds, seed);

  Rect extent(double depth) {
    // The silhouette is fixed and the thickest part scales with depth.
    // Reuse those measurements when only the export padding is requested.
    if (_bounds == null || (depth > 0 && _depthPerUnit == null)) {
      volume(depth);
    }
    final bounds = _bounds!;
    final z = depth * (_depthPerUnit ?? 0) + 3;
    final radius = math.sqrt(bounds.width * bounds.width +
            bounds.height * bounds.height +
            z * z) /
        2;
    final below = bounds.bottom - bounds.center.dy;
    final body = radius + 4 + .2 * (radius + below);
    final ribbons = _rims(bounds).maxReach + 4 + .2 * below + 1.2;
    return Rect.fromCircle(
        center: bounds.center, radius: math.max(body, ribbons));
  }

  List<RibbonPiece> ribbons(AvatarPose pose, Rect bounds) =>
      _rims(bounds).pieces(pose);

  List<List<Color>> colorsForRibbons(Color color) {
    if (_ribbonColor != color) {
      _ribbonPalette = ribbonPalette(color, seed);
      _ribbonColor = color;
    }
    return _ribbonPalette!;
  }

  AvatarVolume volume(double depth) {
    final volume = _volumes.remove(depth) ??
        AvatarVolume(path, eyes, depth,
            polygons: _polygons, reversedContours: _reversedContours);
    _volumes[depth] = volume;
    if (_volumes.length > 4) _volumes.remove(_volumes.keys.first);
    _bounds ??= volume.bounds;
    if (depth > 0) _depthPerUnit ??= volume.maxDepth / depth;
    return volume;
  }

  AvatarVolume? customMarkVolume(AvatarMarkOutlineKey key, Path outline) {
    final volume = _customMarkVolumes.containsKey(key)
        ? _customMarkVolumes.remove(key)
        : AvatarVolume.forMark(outline, svg: key.svg, box: key.bounds);
    _customMarkVolumes[key] = volume;
    if (_customMarkVolumes.length > 32) {
      _customMarkVolumes.remove(_customMarkVolumes.keys.first);
    }
    return volume;
  }

  bool _fits(double scale, Offset gaze, double margin) =>
      eyeOutlinesFit(_polygons, eyes, scale, gaze, margin, includeArc: true);

  double _reach(Offset direction) {
    for (final strength in [1.0, .8, .6, .4, .2]) {
      final offset = Offset(direction.dx * strength * 1.5 * eyeScale,
          direction.dy * strength * 1.1 * eyeScale);
      if (_fits(eyeScale, offset, 1.5)) return strength;
    }
    return 0;
  }

  Offset eyeOffset(Offset gaze) => Offset(
        gaze.dx * (gaze.dx >= 0 ? _right : _left) * 1.5 * eyeScale,
        gaze.dy * (gaze.dy >= 0 ? _down : _up) * 1.1 * eyeScale,
      );
  AvatarEyeShapeInputs eyeShapeInputs(AvatarPose pose) {
    final width = 4 * eyeScale;
    final height = 11 * eyeScale;
    final arc = unit(pose.arc);
    return (
      gaze: eyeOffset(pose.gaze),
      left: eyeOpening(width, height, pose.blink, pose.squintLeft),
      right: eyeOpening(width, height, pose.blink, pose.squintRight),
      arc: arc,
      slit: unit(pose.slit).clamp(0.0, 1 - arc),
    );
  }

  Object liveEyeKey(AvatarPose pose) {
    final eyes = eyeShapeInputs(pose);
    int snap(double value) => (value * 20 + .5).floor();
    final gaze = (snap(eyes.gaze.dx), snap(eyes.gaze.dy));
    if (eyes.arc == 1) return (gaze, 'arc');
    if (eyes.arc == 0 && eyes.slit == 0) {
      final width = 4 * eyeScale;
      return (
        gaze,
        snap(eyes.left),
        snap(eyes.right),
        snap(math.min(width, eyes.left) / 2),
        snap(math.min(width, eyes.right) / 2),
      );
    }
    // These are the serialized outlines in the eye planes before gaze.
    final data = <String>[];
    eyeShapes(pose, svgPaths: data, applyGaze: false).toList();
    return (gaze, data[0], data[1]);
  }

  // The reference sizes a happy socket from the control hull of the
  // stroked quadratic, including a full stroke of padding on each side.
  List<Rect>? happySocketBounds(AvatarPose pose, {bool applyGaze = true}) {
    if (unit(pose.arc) < 1) return null;
    final w = 4 * eyeScale;
    final h = 11 * eyeScale;
    final gaze = applyGaze ? eyeOffset(pose.gaze) : Offset.zero;
    final stroke = w * .6;
    // Canvas derives the control hull from coordinates serialized to .01.
    return [
      for (final x in [eyes.x - eyes.spacing / 2, eyes.x + eyes.spacing / 2])
        Rect.fromLTRB(
                eyePathCoordinate(x - w * .72),
                eyePathCoordinate(eyes.y - h * .42),
                eyePathCoordinate(x + w * .72),
                eyePathCoordinate(eyes.y + h * .1))
            .inflate(stroke)
            .shift(gaze),
    ];
  }

  Path happySocketArc(int side) => _happyArc(
      Offset(eyes.x + side * eyes.spacing / 2, eyes.y),
      4 * eyeScale,
      11 * eyeScale);

  List<({Rect bounds, String? outline, double strokeWidth})>?
      webMaterialSockets(AvatarPose pose) {
    if (!kIsWeb) return null;
    final inputs = eyeShapeInputs(pose);
    final width = 4 * eyeScale, height = 11 * eyeScale;
    if (inputs.arc == 1) {
      final bounds = happySocketBounds(pose, applyGaze: false)!;
      return [
        for (final (i, side) in [-1, 1].indexed)
          (
            bounds: bounds[i],
            outline: _happyArcPath(
                Offset(eyes.x + side * eyes.spacing / 2, eyes.y),
                width,
                height),
            strokeWidth: width * .6,
          ),
      ];
    }
    if (inputs.arc == 0 && inputs.slit == 0) {
      return [
        for (final (side, opening) in [(-1, inputs.left), (1, inputs.right)])
          (
            bounds: Rect.fromCenter(
              center: Offset(eyes.x + side * eyes.spacing / 2,
                  eyes.y + (height - opening) * .18),
              width: width,
              height: opening,
            ),
            outline: null,
            strokeWidth: 0.0,
          ),
      ];
    }
    final paths = <String>[];
    eyeShapes(pose, svgPaths: paths, applyGaze: false).toList();
    return [
      for (final path in paths)
        (
          bounds: _FlatCanvasCapture._svgPointBounds(path),
          outline: path,
          strokeWidth: 0.0,
        ),
    ];
  }

  static Uint8List? materialSocketAlpha(
          ({Rect bounds, String? outline, double strokeWidth}) socket) =>
      rasterizeEyeSocket(FluffySocket.tileSide, socket.bounds,
          FluffySocket.exposure(socket.bounds.size),
          outline: socket.outline,
          strokeWidth: socket.strokeWidth,
          padding: FluffySocket.padding);

  Iterable<Path> eyeShapes(AvatarPose pose,
      {List<String>? svgPaths,
      bool materialSockets = false,
      bool applyGaze = true}) sync* {
    final inputs = eyeShapeInputs(pose);
    final gaze = applyGaze ? inputs.gaze : Offset.zero;
    for (final side in [-1, 1]) {
      final origin = Offset(eyes.x + side * eyes.spacing / 2, eyes.y);
      if (materialSockets && inputs.arc == 1) {
        yield happySocketOutline(origin, 4 * eyeScale, 11 * eyeScale)
            .shift(gaze);
        continue;
      }
      final center = origin + gaze;
      final open = side < 0 ? inputs.left : inputs.right;
      final svg = svgPaths == null ? null : StringBuffer();
      final shape = eyeShape(
              4 * eyeScale, 11 * eyeScale, open, inputs.arc, inputs.slit,
              svg: svg,
              svgOrigin: center,
              svgCoordinate: _sceneRounded,
              roundedOrigin: materialSockets ? origin : center)
          .shift(center);
      if (svg != null) svgPaths!.add(svg.toString());
      yield shape;
    }
  }
}

class AvatarFrame {
  const AvatarFrame(this.pose, this.time, this.still, {this.placedMarks});
  final List<PlacedMarkPart>? placedMarks;

  List<PlacedMarkPart> layoutMarks(Rect bounds, int seed) {
    final context = (
      unit: bounds.shortestSide.clamp(34.0, 78.0),
      time: still ? 0.0 : time + noise(seed, 9) * 10,
      still: still
    );
    final placed = <PlacedMarkPart>[];
    for (final entry in pose.marks) {
      if (entry.weight <= .45) continue;
      final growth = smooth((entry.weight - .45) / .55);
      for (final part in entry.mark.parts(context)) {
        if (part.scale == 0) continue;
        final bounds = part.bounds;
        if (!bounds.isFinite ||
            !bounds.width.isFinite ||
            !bounds.height.isFinite ||
            bounds.isEmpty) continue;
        placed.add(
            (part: part, growth: growth, builtIn: entry.mark is AvatarMark));
      }
    }
    return placed;
  }

  final AvatarPose pose;
  final double time;
  final bool still;
}

// A callback owns its source image. Retain independent handles for mark
// sprites so a callback can reuse its own resources between paints.
class AvatarMaterialMarkCache {
  final _images =
      <(AvatarCustomMaterial, Object, Color, double), AvatarMaterialImage>{};

  AvatarMaterialImage? render(
    (AvatarCustomMaterial, Object, Color, double) key,
    AvatarMaterialImage? Function() create,
  ) {
    final known = _images[key];
    if (known != null) return known;
    final source = create();
    if (source == null) return null;

    final retained = (image: source.image.clone(), bounds: source.bounds);
    if (_images.length >= 32) {
      _images.remove(_images.keys.first)!.image.dispose();
    }
    _images[key] = retained;
    return retained;
  }

  void clear() {
    for (final entry in _images.values) {
      entry.image.dispose();
    }
    _images.clear();
  }
}

class AvatarPainter extends CustomPainter {
  AvatarPainter(
      {required this.geometry,
      required this.frame,
      required this.color,
      required this.eyeColor,
      required this.depth,
      required this.material,
      this.renderer = AvatarRenderer.canvas,
      this.flatThumbnail = false,
      this.sceneLayerCache,
      this.customMaterial,
      this.customMarkCache,
      this.flatResolver,
      this.flatBitmapCache,
      this.flatCanvasLive,
      this.retainLiveView = false,
      this.materialViewport,
      this.flatPixelPhase = Offset.zero,
      this.surface,
      this.capsuleSurface,
      this.bodyImage,
      this.ribbonImages = const {},
      this.ribbonCanvasLive,
      this.liveBodyImage,
      this.liveBodyPose,
      this.fittedCoatBitmap,
      this.liveCoatPending,
      this.markSurfaces = const {},
      this.markImages = const {},
      this.devicePixelRatio = 1})
      : super(
            repaint: flatCanvasLive == null && ribbonCanvasLive == null
                ? frame
                : Listenable.merge([frame, flatCanvasLive, ribbonCanvasLive]));

  final AvatarGeometry geometry;
  final ValueListenable<AvatarFrame> frame;
  final Color color, eyeColor;
  final double depth;
  final AvatarMaterial material;
  final AvatarRenderer renderer;
  final bool flatThumbnail;
  final AvatarSceneLayerCache? sceneLayerCache;
  bool get _liveScene => renderer == AvatarRenderer.scene && !flatThumbnail;
  final AvatarCustomMaterial? customMaterial;
  final AvatarMaterialMarkCache? customMarkCache;
  final FlatBodyResolver? flatResolver;
  final FlatBodyBitmapCache? flatBitmapCache;
  final FlatCanvasLive? flatCanvasLive;
  final bool retainLiveView;
  final Rect? materialViewport;
  final Offset flatPixelPhase;
  final SurfaceRenderer? surface;
  final SurfaceRenderer? capsuleSurface;
  final ({ui.Image image, Rect bounds})? bodyImage;
  final RibbonBitmaps ribbonImages;
  final RibbonCanvasLive? ribbonCanvasLive;
  final ({ui.Image image, Rect bounds})? Function()? liveBodyImage;
  final AvatarPose? Function()? liveBodyPose;
  final FittedMaterialBitmapCache? fittedCoatBitmap;
  final bool Function()? liveCoatPending;
  final Map<AvatarMarkOutlineKey, SurfaceRenderer?> markSurfaces;
  final Map<Object, ({ui.Image image, Rect bounds})> markImages;
  final double devicePixelRatio;
  ({
    _Projection projection,
    AvatarPose eyePose,
    Object eyes,
    double side,
  })? _liveView;

  ({Object key, Rect viewport})? _retainedMaterialViewport;

  static double scaleForBody(AvatarPose pose) {
    final marks = pose.marks;
    final totalWeight = marks.fold(0.0, (sum, entry) => sum + entry.weight);
    final scale = 1 - smooth(totalWeight / .55);
    return marks.any((entry) => entry.weight > .45)
        ? scale
        : math.max(scale, 1 - smooth(.45 / .55));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) return;
    final current = frame.value;
    final pose = current.pose;
    final volume = geometry.volume(depth);
    final density = side / 100 * devicePixelRatio;
    final bounds = volume.bounds;
    final visibility = _Projection(pose, bounds.center);
    var project =
        _liveScene ? _Projection.scene(pose, bounds.center) : visibility;
    var eyePose = pose;
    final bodyScale = scaleForBody(pose);
    final compositeRoot = retainLiveView &&
        !current.still &&
        customMaterial == null &&
        bodyScale == 1 &&
        pose.ribbons <= .01 &&
        pose.marks.isEmpty;
    // Keep the last sampled view for subpixel turns, while the current pose
    // still supplies lift, roll, and squash to Flutter's canvas.
    if (compositeRoot && (material != AvatarMaterial.fluffy || depth == 0)) {
      final eyes = geometry.liveEyeKey(pose);
      final previous = _liveView;
      // Without a volume the live canvas uses its nominal 70 × 70 × 24 box.
      final motionSize = depth == 0 ? const Size.square(70) : bounds.size;
      final motionDepth = depth == 0 ? 24.0 : volume.maxDepth;
      if (previous != null &&
          previous.side == side &&
          previous.eyes == eyes &&
          project.displacementFrom(
                      previous.projection, motionSize, motionDepth) *
                  side /
                  100 <
              .6) {
        project = previous.projection;
        eyePose = previous.eyePose;
      } else {
        _liveView =
            (projection: project, eyePose: pose, eyes: eyes, side: side);
      }
    } else {
      _liveView = null;
      flatBitmapCache?.clear();
    }
    final hasRibbons = !current.still && pose.ribbons > .01;
    if (!hasRibbons) ribbonCanvasLive?.clear();
    if (flatCanvasLive case final live? when canvas is! _SvgCanvas) {
      final retainedView =
          material == AvatarMaterial.flat ? _liveView?.eyePose : null;
      if (live.paint(this, canvas, size,
          retainedView: retainedView,
          applyRoot: retainedView == null
              ? null
              : (canvas) {
                  canvas.scale(side / 100);
                  _applyBitmapRoot(canvas, bounds, pose, side);
                  canvas.scale(100 / side);
                })) return;
    }
    final inset = Offset((size.width - side) / 2, (size.height - side) / 2);
    // Centering a square in a rectangular layout can shift the sample grid.
    final phase = flatPixelPhase + inset * devicePixelRatio;
    final pixelPhase = Offset(phase.dx % 1, phase.dy % 1);
    canvas.save();
    canvas.translate(inset.dx, inset.dy);
    canvas.scale(side / 100);
    if (_liveView != null &&
        (surface == null || depth == 0) &&
        _paintRetainedFlat(canvas, volume, project, pose, eyePose, side,
            density, pixelPhase)) {
      canvas.restore();
      return;
    }
    final capturedRibbons =
        canvas is _FlatCanvasCapture ? canvas.ribbonPieces : null;
    final ribbons = hasRibbons
        ? capturedRibbons ?? geometry.ribbons(pose, bounds)
        : const <RibbonPiece>[];
    final layers = ribbons.isEmpty
        ? ribbonImages
        : ribbonCanvasLive?.resolve(this, side, density, pixelPhase,
                ribbons: ribbons) ??
            ribbonImages;
    final svg = canvas is _SvgCanvas && canvas.commands == null ? canvas : null;
    final svgRoot = svg?._beginFrameTransform(bounds, pose) ?? false;
    final useMaterial = depth > 0 && bodyScale > .001;
    final renderedSurface = useMaterial ? surface : null;
    final image = useMaterial ? liveBodyImage?.call() ?? bodyImage : null;
    final usesCoat = image != null || renderedSurface != null;
    final transform = !kIsWeb && usesCoat && canvas is! _SvgCanvas
        ? canvas.getTransform()
        : null;
    var origin =
        transform == null ? Offset.zero : Offset(transform[12], transform[13]);
    var viewport = materialViewport;
    var viewportPixelRatio = 1.0;
    if (!kIsWeb &&
        retainLiveView &&
        !current.still &&
        !compositeRoot &&
        customMaterial == null &&
        (image != null ||
            material == AvatarMaterial.glass && renderedSurface != null) &&
        canvas is! _SvgCanvas) {
      viewportPixelRatio = devicePixelRatio;
      origin *= viewportPixelRatio;
      viewport = FlatCanvasFrame.materialViewport(this, side, density, origin);
    }
    final markParts = !kIsWeb &&
            !_liveScene &&
            !flatThumbnail &&
            material == AvatarMaterial.flat &&
            customMaterial == null &&
            flatResolver != null &&
            canvas is! _SvgCanvas &&
            color.a == 1 &&
            (bodyScale > 0 || ribbons.isNotEmpty) &&
            pose.marks.isNotEmpty
        ? current.placedMarks ?? current.layoutMarks(bounds, geometry.seed)
        : const <PlacedMarkPart>[];
    // Canvas2D samples round marks on the same grid as the body. SVG
    // outlines use path coverage and keep their original compositing order.
    final shareMarks = markParts.isNotEmpty &&
        markParts.every((entry) => entry.part.capsule != null);
    // Resolve the body and overlays on one multisample surface. The two
    // ribbon layers can still overlap while a state mark replaces the body.
    final unified = flatResolver != null &&
        !kIsWeb &&
        !_liveScene &&
        canvas is! _SvgCanvas &&
        customMaterial == null &&
        color.a == 1 &&
        (ribbons.isNotEmpty || shareMarks) &&
        layers.isEmpty &&
        (!usesCoat || viewport != null) &&
        (bodyScale <= 0 || _usesNormalEyeBounds(eyePose));
    Rect? unifiedBounds;
    if (unified) {
      Rect? extent;
      if (ribbons.isNotEmpty) {
        extent =
            sliceContourBounds([for (final ribbon in ribbons) ribbon.points]);
      }
      if (bodyScale > 0) {
        final Rect bodyExtent;
        if (usesCoat) {
          final localViewport = viewport!.shift(-origin);
          bodyExtent = Rect.fromPoints(localViewport.topLeft / density,
              localViewport.bottomRight / density);
        } else {
          bodyExtent = _flatBodyExtent(volume, project, pose, bodyScale);
        }
        extent = extent?.expandToInclude(bodyExtent) ?? bodyExtent;
      }
      if (shareMarks) {
        final marksExtent = _markExtent(markParts, bounds.center);
        extent = extent?.expandToInclude(marksExtent) ?? marksExtent;
      }
      unifiedBounds = FlatBodyResolver.pixelBounds(
          extent!.intersect(canvas.getLocalClipBounds()), density, pixelPhase);
    }
    final unifiedRecorder = unifiedBounds == null ? null : ui.PictureRecorder();
    final unifiedCanvas =
        unifiedRecorder == null ? canvas : Canvas(unifiedRecorder);
    _ribbons(unifiedCanvas, ribbons,
        sampleTogether: unifiedRecorder != null,
        front: false,
        image: layers[false],
        samplingDensity: density,
        samplingPhase: pixelPhase);
    ui.Image? coatStamp;
    if (bodyScale > 0) {
      final finish = customMaterial;
      final customImage = finish != null && useMaterial && canvas is! _SvgCanvas
          ? _customBody(finish, volume, pose, project, density)
          : null;
      final resolver = flatResolver;
      final modelBounds = unifiedRecorder == null &&
              resolver != null &&
              canvas is! _SvgCanvas &&
              renderedSurface == null &&
              image == null &&
              customImage == null &&
              color.a == 1 &&
              _usesNormalEyeBounds(eyePose)
          ? FlatBodyResolver.pixelBounds(
              _flatBodyExtent(volume, project, pose, bodyScale)
                  .intersect(canvas.getLocalClipBounds()),
              density,
              pixelPhase)
          : null;
      final fittedCache = image != null
          ? fittedCoatBitmap
          : material == AvatarMaterial.glass
              ? renderedSurface?.fittedBitmapCache
              : null;
      final texturePose =
          image == null ? eyePose : liveBodyPose?.call() ?? eyePose;
      if (!kIsWeb &&
          compositeRoot &&
          fittedCache != null &&
          canvas is! _SvgCanvas &&
          _paintRetainedMaterial(canvas, fittedCache, renderedSurface, image,
              project, texturePose, pose, bounds, side, density, pixelPhase)) {
        canvas.restore();
        return;
      }
      final sampleAtFive = !kIsWeb &&
          modelBounds != null &&
          FlatBodyResolver.sampleScale(modelBounds, preferred: 5) == 5;
      final recorder = modelBounds == null ? null : ui.PictureRecorder();
      // Bake the transformed material at output resolution. Each ribbon
      // sample then sees the same material color within that output pixel.
      final stampBounds =
          unifiedBounds != null && (image != null || renderedSurface != null)
              ? FlatBodyResolver.boundsOf(unifiedBounds, density, pixelPhase)
              : null;
      final stampRecorder = stampBounds == null ? null : ui.PictureRecorder();
      if (stampBounds != null && viewport != null) {
        viewport = viewport.shift(-stampBounds.topLeft * density - origin);
        viewportPixelRatio = 1;
      }
      final bodyCanvas = stampRecorder != null
          ? (Canvas(stampRecorder)
            ..scale(density)
            ..translate(-stampBounds!.left, -stampBounds.top))
          : recorder == null
              ? unifiedCanvas
              : Canvas(recorder);
      bodyCanvas.save();
      if (svgRoot) {
        svg!._matrix = _SvgCanvas._identity;
      } else if (_liveScene) {
        _applySceneRoot(bodyCanvas, bounds, pose);
      } else if (compositeRoot && (renderedSurface != null || image != null)) {
        _applyBitmapRoot(bodyCanvas, bounds, pose, side);
      } else {
        _applyRoot(bodyCanvas, bounds, pose);
      }
      bodyCanvas.save();
      final scale = _liveScene ? _sceneRound(bodyScale, 10000) : bodyScale;
      _about(bodyCanvas, project.center, () => bodyCanvas.scale(scale));
      if (customImage != null) {
        _drawMaterialImage(bodyCanvas, customImage, opacity: 1);
      } else if (image != null) {
        _drawMaterialImage(bodyCanvas, image,
            opacity: color.a,
            viewport: viewport,
            viewportPixelRatio: viewportPixelRatio);
      } else if (renderedSurface != null) {
        flatBitmapCache?.clear();
        _paintSurface(bodyCanvas, renderedSurface, project, eyePose, density,
            viewport: viewport, viewportPixelRatio: viewportPixelRatio);
      } else {
        _flatVolume(
            bodyCanvas,
            project,
            volume,
            eyePose,
            bodyCanvas is _SvgCanvas
                ? bodyCanvas.sliceSize
                : flatThumbnail
                    ? null
                    : side,
            sampleDensity: density,
            samplePhase: pixelPhase,
            antialias: recorder == null && unifiedRecorder == null,
            eyeAntialias: unifiedRecorder == null &&
                !sampleAtFive &&
                (!kIsWeb ||
                    modelBounds != null &&
                        FlatBodyResolver.sampleScale(modelBounds) > 1),
            visibility: _liveScene ? visibility : null);
      }
      bodyCanvas.restore();
      bodyCanvas.restore();
      if (stampRecorder != null) {
        final picture = stampRecorder.endRecording();
        try {
          final stamp = picture.toImageSync(
              unifiedBounds!.width.toInt(), unifiedBounds.height.toInt());
          coatStamp = stamp;
          unifiedCanvas.drawImageRect(stamp, Offset.zero & unifiedBounds.size,
              stampBounds!, Paint()..isAntiAlias = false);
        } finally {
          picture.dispose();
        }
      }
      if (recorder != null) {
        final picture = recorder.endRecording();
        try {
          resolver!.paint(canvas, picture, modelBounds!, density, pixelPhase,
              precision: sampleAtFive ? 5 : null,
              roundCoverageUp: sampleAtFive);
        } finally {
          picture.dispose();
        }
      }
    }
    _ribbons(unifiedCanvas, ribbons,
        sampleTogether: unifiedRecorder != null,
        front: true,
        image: layers[true],
        samplingDensity: density,
        samplingPhase: pixelPhase);
    final resolveMarksTogether = unifiedRecorder != null && shareMarks;
    if (resolveMarksTogether) {
      _marks(unifiedCanvas, current, bounds, density,
          parts: markParts, antialias: false);
    }
    if (unifiedRecorder != null) {
      final picture = unifiedRecorder.endRecording();
      try {
        flatResolver!.paint(
            canvas, picture, unifiedBounds!, density, pixelPhase,
            precision: FlatBodyResolver.sampleScale(unifiedBounds,
                preferred: ribbons.isEmpty ? 5 : 7),
            roundCoverageUp: true);
      } finally {
        picture.dispose();
        coatStamp?.dispose();
      }
    }
    if (!resolveMarksTogether) {
      _paintMarks(canvas, current, bounds, density, pixelPhase);
    }
    if (svgRoot) svg!._endFrameTransform();
    canvas.restore();
  }

  void _paintSurface(Canvas canvas, SurfaceRenderer surface,
      _Projection project, AvatarPose eyePose, double density,
      {Rect? viewport, double viewportPixelRatio = 1}) {
    final glass = material == AvatarMaterial.glass;
    final sockets = glass ? geometry.webMaterialSockets(eyePose) : null;
    surface.body(canvas,
        materialViewport: viewport,
        materialViewportPixelRatio: viewportPixelRatio,
        eyes: geometry
            .eyeShapes(eyePose, materialSockets: glass, applyGaze: !glass)
            .toList(),
        socketBounds: sockets?.map((socket) => socket.bounds).toList() ??
            (glass
                ? geometry.happySocketBounds(eyePose, applyGaze: false)
                : null),
        socketOffset: glass ? geometry.eyeOffset(eyePose.gaze) : Offset.zero,
        socketCoverage: sockets == null
            ? null
            : (index, _) => AvatarGeometry.materialSocketAlpha(sockets[index]),
        plainPill: glass && eyePose.arc <= 0 && eyePose.slit <= 0,
        eyeScale: geometry.eyeScale,
        color: color,
        ink: eyeColor,
        pixelsPerUnit: density,
        cy: project.cy,
        sy: project.sy,
        cp: project.cp,
        sp: project.sp);
  }

  bool _paintRetainedMaterial(
      Canvas canvas,
      FittedMaterialBitmapCache cache,
      SurfaceRenderer? surface,
      AvatarMaterialImage? image,
      _Projection project,
      AvatarPose eyePose,
      AvatarPose pose,
      Rect bounds,
      double side,
      double density,
      Offset pixelPhase) {
    final viewKey = (
      eyePose.yaw,
      eyePose.pitch,
      geometry.eyeShapeInputs(eyePose),
      side,
      density,
      pixelPhase,
    );
    final previous = _retainedMaterialViewport;
    final viewport = previous?.key == viewKey
        ? previous!.viewport
        : FlatCanvasFrame.materialViewport(this, side, density, pixelPhase,
            retainedView: eyePose);
    _retainedMaterialViewport = (key: viewKey, viewport: viewport);
    final pixels = viewport.width.toInt();
    if (pixels <= 0 || pixels > 4096) return false;
    // Canvas2D clips and samples the texture before the DOM applies the root.
    // Reuse that fitted bitmap when only lift, roll, or squash has changed.
    final origin = viewport.topLeft - pixelPhase;
    final layer = cache.obtain((viewKey, image?.image, color, eyeColor), pixels,
        (layerCanvas) {
      layerCanvas
        ..translate(-origin.dx, -origin.dy)
        ..scale(density);
      final clip = Offset.zero & viewport.size;
      if (image == null) {
        _paintSurface(layerCanvas, surface!, project, eyePose, density,
            viewport: clip);
      } else {
        _drawMaterialImage(layerCanvas, image,
            opacity: color.a, viewport: clip);
      }
    });
    canvas.save();
    _applyBitmapRoot(canvas, bounds, pose, side);
    canvas
      ..scale(1 / density)
      ..drawImage(layer, origin, Paint()..filterQuality = FilterQuality.low)
      ..restore();
    return true;
  }

  static void _applyRoot(Canvas canvas, Rect bounds, AvatarPose pose) {
    canvas.translate(0, pose.lift);
    _about(canvas, Offset(bounds.center.dx, bounds.bottom), () {
      canvas.rotate(pose.roll * math.pi / 180);
      canvas.scale(pose.sx, pose.sy);
    });
  }

  static void _applySceneRoot(Canvas canvas, Rect bounds, AvatarPose pose) {
    canvas.translate(0, eyePathCoordinate(pose.lift));
    final pivot = Offset(
        eyePathCoordinate(bounds.center.dx), eyePathCoordinate(bounds.bottom));
    _about(canvas, pivot, () {
      canvas.rotate(eyePathCoordinate(pose.roll) * math.pi / 180);
      canvas.scale(_sceneRound(pose.sx, 10000), _sceneRound(pose.sy, 10000));
    });
  }

  static void _applyBitmapRoot(
      Canvas canvas, Rect bounds, AvatarPose pose, double side) {
    final radians = pose.roll * math.pi / 180;
    final cos = math.cos(radians);
    final sin = math.sin(radians);
    final a = cos * pose.sx, b = sin * pose.sx;
    final c = -sin * pose.sy, d = cos * pose.sy;
    final x = bounds.center.dx, y = bounds.bottom;
    final tx = x - (a * x + c * y);
    final ty = y - (b * x + d * y) + pose.lift;
    final logicalScale = side / 100;
    double round(double value, double scale) =>
        (value * scale + .5).floorToDouble() / scale;
    // The original applies a CSS matrix to the already-rendered bitmap.
    // Its linear terms have four decimals and translations have two in pixels.
    canvas.transform(Float64List.fromList([
      round(a, 10000),
      round(b, 10000),
      0,
      0,
      round(c, 10000),
      round(d, 10000),
      0,
      0,
      0,
      0,
      1,
      0,
      round(tx * logicalScale, 100) / logicalScale,
      round(ty * logicalScale, 100) / logicalScale,
      0,
      1,
    ]));
  }

  bool _paintRetainedFlat(
      Canvas canvas,
      AvatarVolume volume,
      _Projection project,
      AvatarPose pose,
      AvatarPose eyePose,
      double side,
      double density,
      Offset pixelPhase) {
    final resolver = flatResolver;
    final cache = flatBitmapCache;
    if (canvas is _SvgCanvas ||
        resolver == null ||
        cache == null ||
        color.a != 1 ||
        !_usesNormalEyeBounds(eyePose)) {
      cache?.clear();
      return false;
    }
    // Keep the full untransformed body. Cropping to the current clip would
    // lose pixels that might become visible when the root moves.
    final pixels = FlatBodyResolver.pixelBounds(
        _flatBodyExtent(volume, project, AvatarPose(), 1), density, pixelPhase);
    if (pixels == null) {
      cache.clear();
      return false;
    }
    final key = (project, pixels, density, pixelPhase);
    var bitmap = cache.find(key);
    if (bitmap == null) {
      final recorder = ui.PictureRecorder();
      _flatVolume(Canvas(recorder), project, volume, eyePose, side,
          sampleDensity: density,
          samplePhase: pixelPhase,
          antialias: false,
          eyeAntialias: kIsWeb && FlatBodyResolver.sampleScale(pixels) > 1);
      final picture = recorder.endRecording();
      try {
        bitmap = resolver.resolve(picture, pixels, density, pixelPhase);
        cache.replace(key, bitmap);
      } finally {
        picture.dispose();
      }
    }
    _applyBitmapRoot(canvas, volume.bounds, pose, side);
    canvas.drawImageRect(
        bitmap,
        Offset.zero & pixels.size,
        FlatBodyResolver.boundsOf(pixels, density, pixelPhase),
        Paint()..filterQuality = FilterQuality.low);
    return true;
  }

  // Custom poses may extend their eyes beyond the body's sample texture.
  bool _usesNormalEyeBounds(AvatarPose pose) =>
      pose.gaze.dx.abs() <= 1 &&
      pose.gaze.dy.abs() <= 1 &&
      pose.blink >= 0 &&
      pose.blink <= 1 &&
      pose.squintLeft >= 0 &&
      pose.squintLeft <= 1 &&
      pose.squintRight >= 0 &&
      pose.squintRight <= 1;

  Rect _flatBodyExtent(AvatarVolume volume, _Projection project,
      AvatarPose pose, double bodyScale) {
    final bounds = volume.bounds;
    final pivot = Offset(bounds.center.dx, bounds.bottom);
    final rotation = pose.roll * math.pi / 180;
    final ca = math.cos(rotation), sa = math.sin(rotation);
    final padded = bounds.inflate(4);
    final halfDepth = volume.maxDepth / 2 + 4;
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (final x in [padded.left, padded.right]) {
      for (final y in [padded.top, padded.bottom]) {
        for (final z in [-halfDepth, halfDepth]) {
          final projected = project.point(Offset(x, y), z);
          final delta =
              (bounds.center + (projected - bounds.center) * bodyScale) - pivot;
          final dx = delta.dx * pose.sx, dy = delta.dy * pose.sy;
          final sx = pivot.dx + dx * ca - dy * sa;
          final sy = pivot.dy + dx * sa + dy * ca + pose.lift;
          left = math.min(left, sx);
          right = math.max(right, sx);
          top = math.min(top, sy);
          bottom = math.max(bottom, sy);
        }
      }
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  // Replay flat sheets through the same commands as the vector export.
  void paintVector(Canvas canvas, Size size) {
    final commands = <AvatarDrawCommand>[];
    paint(_SvgCanvas(commands), size);
    for (final command in commands) {
      command._paint(canvas);
    }
  }

  void _flatVolume(Canvas canvas, _Projection project, AvatarVolume volume,
      AvatarPose pose, double? logicalSize,
      {bool antialias = true,
      double sampleDensity = 0,
      Offset samplePhase = Offset.zero,
      bool eyeAntialias = false,
      _Projection? visibility}) {
    final view = visibility ?? project;
    final side = view.cy.abs() < view.sy.abs();
    final slices = volume.projectedSlices(
      axis: side ? VolumeAxis.horizontal : VolumeAxis.depth,
      sweep: Offset(view.sy, view.cy * view.sp).distance,
      insetScale: math.min(view.cy.abs(), view.cp.abs()),
      logicalSize: logicalSize,
      screenSpacing: renderer == AvatarRenderer.canvas,
    );
    final order = side ? -project.sy * project.cp : project.cy * project.cp;
    final objects = <({
      double depth,
      Path path,
      Path? winding,
      List<List<Offset>>? contours,
      String? eyeSvg,
      Rect? eyePill,
      Rect? sliceBounds,
      Float64List matrix,
      bool eye
    })>[];
    for (final slice in slices) {
      var at = slice.at;
      var localX = 0.0;
      if (_liveScene && side) {
        // The side layer rounds its left edge and rotation origin separately.
        final left = _sceneSliceBox(slice).left;
        final origin = eyePathCoordinate(-left);
        at = eyePathCoordinate(at + left) + origin;
        localX = -eyePathCoordinate(left) - origin;
      } else if (_liveScene) {
        at = eyePathCoordinate(at);
      }
      objects.add((
        depth: at * order,
        path: slice.outline,
        winding: slice.windingOutline,
        contours: slice.contours,
        eyeSvg: null,
        eyePill: null,
        sliceBounds: canvas is _FlatCanvasCapture
            ? slice.contours == null
                ? slice.authoredBounds ?? slice.outline.getBounds()
                : sliceContourBounds(slice.contours!)
            : null,
        matrix:
            side ? project.sideMatrix(at, localX: localX) : project.matrix(at),
        eye: false
      ));
    }
    final happy = pose.arc >= 1;
    final plain = pose.arc <= 0 && pose.slit <= 0;
    final sceneEyes = _liveScene;
    final eyeInputs = geometry.eyeShapeInputs(pose);
    final gaze = sceneEyes
        ? Offset(eyePathCoordinate(eyeInputs.gaze.dx),
            eyePathCoordinate(eyeInputs.gaze.dy))
        : eyeInputs.gaze;
    final width = 4 * geometry.eyeScale, height = 11 * geometry.eyeScale;
    final eyePaths = canvas is _SvgCanvas &&
            (canvas.commands == null || canvas._captureSvgPaths)
        ? <String>[]
        : null;
    // An invisible eye must not split the body into separately composited
    // runs, which would darken overlapping translucent slices.
    final shapes = eyeColor.a == 0
        ? const <Path>[]
        : geometry
            .eyeShapes(pose, svgPaths: eyePaths, applyGaze: !sceneEyes)
            .toList();
    for (var i = 0; i < shapes.length; i++) {
      final plane = volume.eyePlanes[i];
      if (view.cy * view.cp - view.normalDepth(plane.slope) <= 1e-6) continue;
      // The CSS eye layer sits above the body and pivots on its rounded box.
      final paintedPlane = sceneEyes
          ? (
              center: Offset(
                  eyePathCoordinate(plane.center.dx - width / 2) +
                      eyePathCoordinate(width) / 2,
                  eyePathCoordinate(plane.center.dy - height / 2) +
                      eyePathCoordinate(height) / 2),
              height: eyePathCoordinate(plane.height + 1.5),
              slope: Offset(_sceneRound(plane.slope.dx, 10000),
                  _sceneRound(plane.slope.dy, 10000)),
            )
          : plane;
      // CSS also hides backfaces after rounding the scene's transforms.
      if (sceneEyes &&
          project.cy * project.cp - project.normalDepth(paintedPlane.slope) <
              0) {
        continue;
      }
      final halfWidth = width * (plain ? .5 : 1.02);
      final open = i == 0 ? eyeInputs.left : eyeInputs.right;
      final pill = plain && (eyePaths != null || flatThumbnail)
          ? Rect.fromCenter(
              center: plane.center + gaze + Offset(0, (height - open) * .18),
              width: width,
              height: open)
          : null;
      final Path shape;
      if (sceneEyes && plain) {
        shape = Path()
          ..addRRect(sceneEyePill(plane.center, width, height, open, gaze));
      } else if (flatThumbnail && pill != null) {
        shape = Path()
          ..addRRect(RRect.fromRectAndRadius(
              Rect.fromLTWH(
                  eyePathCoordinate(pill.left),
                  eyePathCoordinate(pill.top),
                  eyePathCoordinate(pill.width),
                  eyePathCoordinate(pill.height)),
              Radius.circular(eyePathCoordinate(pill.shortestSide / 2))));
      } else if (happy) {
        shape = sceneEyes
            ? _happyArc(plane.center, width, height).shift(gaze)
            : _happyArc(plane.center + gaze, width, height);
      } else {
        shape = sceneEyes ? shapes[i].shift(gaze) : shapes[i];
      }
      final x = plane.center.dx + gaze.dx;
      final z = paintedPlane.height +
          paintedPlane.slope.dx * gaze.dx +
          paintedPlane.slope.dy * gaze.dy;
      final front = side
          ? x * order + order.abs() * halfWidth
          : order * z +
              order.abs() *
                  (paintedPlane.slope.dx.abs() * halfWidth +
                      paintedPlane.slope.dy.abs() * height / 2);
      objects.add((
        depth: front + 1e-6,
        path: shape,
        winding: null,
        contours: null,
        eyeSvg: eyePaths == null
            ? null
            : pose.arc >= 1
                ? _happyArcPath(plane.center + gaze, width, height)
                : eyePaths[i],
        eyePill: pill,
        sliceBounds: null,
        matrix: project.eyeMatrix(paintedPlane),
        eye: true
      ));
    }
    mergeSort(objects, compare: (a, b) => a.depth.compareTo(b.depth));
    final fill = srgbColor(color);
    final colorAlpha = fill.a;
    final bodyPaint = Paint()
      ..color = _liveScene ? fill : fill.withValues(alpha: 1)
      ..isAntiAlias = antialias;
    final eyePaint = Paint()
      ..color = srgbColor(eyeColor)
      // Preserve partial eye coverage in the enlarged sample atlas.
      ..isAntiAlias = antialias || eyeAntialias;
    if (happy) {
      eyePaint
        ..style = PaintingStyle.stroke
        ..strokeWidth = sceneEyes || flatThumbnail
            ? eyePathCoordinate(width * .6)
            : width * .6
        ..strokeCap = StrokeCap.round;
    }
    // Canvas resolves coverage once per run. In a live scene the original
    // composites each antialiased layer separately, including overlapping edges.
    if (!_liveScene &&
        canvas is! _SvgCanvas &&
        objects.every((object) => object.eye || object.winding != null)) {
      final flatPaint = Paint()
        ..color = fill
        ..isAntiAlias = antialias;
      // Generated quadratic slice edges use the same physical subpixel grid
      // as the reference paths. Keep the authored center slice as a path.
      final root = sampleDensity > 0 && !antialias && !kIsWeb
          ? canvas.getTransform()
          : null;
      final det = root == null ? 0.0 : root[0] * root[5] - root[4] * root[1];
      double snap(double point, double phase) =>
          _snapSampleCoordinate(point, sampleDensity, phase);
      Path? outline;
      for (final object in objects) {
        if (object.eye) {
          if (outline case final body?) canvas.drawPath(body, flatPaint);
          outline = null;
          canvas.save();
          canvas.transform(object.matrix);
          canvas.drawPath(object.path, eyePaint);
          canvas.restore();
        } else {
          final path = outline ??= Path();
          final contour = object.contours;
          final m = object.matrix;
          if (root != null && det.abs() > 1e-10 && contour != null) {
            addProjectedSliceContours(path, contour, (p) {
              final x = m[0] * p.dx + m[4] * p.dy + m[12];
              final y = m[1] * p.dx + m[5] * p.dy + m[13];
              final px =
                  snap(root[0] * x + root[4] * y + root[12], samplePhase.dx) -
                      root[12];
              final py =
                  snap(root[1] * x + root[5] * y + root[13], samplePhase.dy) -
                      root[13];
              return Offset((root[5] * px - root[4] * py) / det,
                  (root[0] * py - root[1] * px) / det);
            });
          } else {
            path.addPath(object.winding!, Offset.zero, matrix4: m);
          }
        }
      }
      if (outline case final body?) canvas.drawPath(body, flatPaint);
      return;
    }
    // Canvas applies the tint once to a run. Scene layers each use the tint.
    final density = (logicalSize ?? 100) / 100 * devicePixelRatio;
    final layers =
        _liveScene && canvas is! _SvgCanvas && density.isFinite && density > 0
            ? sceneLayerCache
            : null;
    layers?.prepare(volume, density, bodyPaint.color);
    var groupOpen = false;
    for (final object in objects) {
      if (object.eye && groupOpen) {
        canvas.restore();
        groupOpen = false;
      }
      if (!_liveScene && !object.eye && !groupOpen && colorAlpha < 1) {
        canvas.saveLayer(
            null,
            Paint()
              ..color =
                  Color.from(alpha: colorAlpha, red: 1, green: 1, blue: 1));
        groupOpen = true;
      }
      canvas.save();
      canvas.transform(object.matrix);
      if (canvas is _FlatCanvasCapture) {
        canvas.localBoundsOverride = object.sliceBounds;
      }
      if (object.contours case final contours? when canvas is _SvgCanvas) {
        canvas.drawSlicePath(object.path, bodyPaint, contours);
      } else if (object.eyeSvg case final data? when canvas is _SvgCanvas) {
        if (canvas.commands != null) {
          canvas.drawPath(object.path, eyePaint, pathData: () => data);
        } else if (pose.arc >= 1) {
          canvas.drawEyeArc(data, 4 * geometry.eyeScale * .6, eyePaint.color);
        } else if (object.eyePill case final pill?) {
          canvas.drawEyePill(pill, eyePaint.color);
        } else {
          canvas.drawPath(object.path, eyePaint, pathData: () => data);
        }
      } else if (canvas is _SvgCanvas && !object.eye) {
        canvas.drawPath(object.path, bodyPaint,
            pathData: () => volume.coreSvgOutline(
                object.path, geometry._svgContours, geometry._svgSource));
      } else if (layers != null && !object.eye) {
        layers.draw(canvas, object.path, bodyPaint, density);
      } else {
        canvas.drawPath(object.path, object.eye ? eyePaint : bodyPaint);
      }
      canvas.restore();
    }
    if (groupOpen) canvas.restore();
    if (canvas is _FlatCanvasCapture) {
      canvas.localBoundsOverride = null;
    }
  }

  AvatarMaterialImage? _customBody(
      AvatarCustomMaterial finish,
      AvatarVolume volume,
      AvatarPose pose,
      _Projection project,
      double density) {
    final outlines = geometry.eyeShapes(pose).toList();
    return finish.render((
      shape: AvatarMaterialVolume(volume),
      view: (
        cosYaw: project.cy,
        sinYaw: project.sy,
        cosPitch: project.cp,
        sinPitch: project.sp
      ),
      color: color,
      eyeColor: eyeColor,
      eyes: List.unmodifiable([
        for (var i = 0; i < outlines.length; i++)
          (outline: outlines[i], plane: volume.eyePlanes[i])
      ]),
      pixelsPerUnit: density,
    ));
  }

  AvatarMaterialImage? _customMark(
      AvatarCustomMaterial finish, AvatarMarkPart part, double density) {
    if (density <= 0 || !density.isFinite) return null;
    final AvatarMaterialShape shape;
    final Offset center;
    final double unit;
    final double modelDensity;
    final capsule = part.capsule;
    if (capsule != null && !capsule.isEmpty && capsule.isFinite) {
      unit = capsule.width / 24;
      modelDensity = SurfaceRenderer.capsuleDensity(capsule, density);
      final halfHeight = (1000 * capsule.height / capsule.width).round() * .012;
      shape = AvatarMaterialCapsule(
          Rect.fromLTRB(-12, -halfHeight, 12, halfHeight));
      center = Offset.zero;
    } else {
      final key = part.outlineKey;
      final outline = part.outline;
      if (key == null || outline == null) return null;
      final volume = geometry.customMarkVolume(key, outline);
      if (volume == null) return null;
      shape = AvatarMaterialVolume(volume);
      final placement = volume.markPlacement!;
      unit = 1 / placement.scale;
      modelDensity = SurfaceRenderer.outlineDensity(volume, density);
      center = placement.center - const Offset(50, 50) * unit;
    }
    final image = finish.render((
      shape: shape,
      view: (cosYaw: 1.0, sinYaw: 0.0, cosPitch: 1.0, sinPitch: 0.0),
      color: color,
      eyeColor: color,
      eyes: const [],
      pixelsPerUnit: modelDensity,
    ));
    if (image == null) return null;
    final rect = image.bounds;
    return (
      image: image.image,
      bounds: Rect.fromLTWH(center.dx + rect.left * unit,
          center.dy + rect.top * unit, rect.width * unit, rect.height * unit)
    );
  }

  void _drawMaterialImage(Canvas canvas, AvatarMaterialImage image,
      {required double opacity,
      Rect? viewport,
      double viewportPixelRatio = 1}) {
    final paint = Paint()
      ..filterQuality = FilterQuality.low
      ..color = Color.from(alpha: opacity, red: 1, green: 1, blue: 1);
    if (viewport != null &&
        drawMaterialQuad(canvas, image.image, image.bounds, viewport, paint,
            pixelRatio: viewportPixelRatio)) {
      return;
    }
    canvas.drawImageRect(
        image.image,
        Rect.fromLTWH(
            0, 0, image.image.width.toDouble(), image.image.height.toDouble()),
        image.bounds,
        paint);
  }

  Rect _markExtent(List<PlacedMarkPart> parts, Offset center) {
    Rect? extent;
    for (final (:part, :growth, builtIn: _) in parts) {
      // Bound the capsule and its offset by their distance from the rotation
      // origin so that an angled exclamation mark still fits the sample atlas.
      final radius = (_markOffset(part).distance +
              part.bounds.bottomRight.distance * _markScale(part).abs()) *
          growth;
      final partExtent = Rect.fromCircle(center: center, radius: radius);
      extent = extent?.expandToInclude(partExtent) ?? partExtent;
    }
    return extent!;
  }

  static Offset _markOffset(AvatarMarkPart part) => Offset(
      part.offset.dx.isFinite ? part.offset.dx : 0.0,
      part.offset.dy.isFinite ? part.offset.dy : 0.0);

  static double _markScale(AvatarMarkPart part) =>
      part.scale.isFinite ? part.scale : 1.0;

  void _paintMarks(Canvas canvas, AvatarFrame current, Rect bounds,
      double density, Offset pixelPhase) {
    final resolver = flatResolver;
    if (kIsWeb ||
        _liveScene ||
        (material != AvatarMaterial.flat && customMaterial == null) ||
        resolver == null ||
        canvas is _SvgCanvas ||
        color.a != 1) {
      _marks(canvas, current, bounds, density);
      return;
    }
    final placed =
        current.placedMarks ?? current.layoutMarks(bounds, geometry.seed);
    if (placed.isEmpty) return;
    if (placed.any((entry) => entry.part.capsule == null)) {
      _marks(canvas, current, bounds, density, parts: placed);
      return;
    }
    final pixels = FlatBodyResolver.pixelBounds(
        _markExtent(placed, bounds.center)
            .intersect(canvas.getLocalClipBounds()),
        density,
        pixelPhase);
    if (pixels == null) {
      _marks(canvas, current, bounds, density, parts: placed);
      return;
    }
    final finish = customMaterial;
    // Sample a custom finish's flat fallback only if every part falls back.
    // Forward resolved results so the renderer calls each custom part once.
    final images = finish == null ? null : <AvatarMaterialImage?>[];
    if (finish != null) {
      for (final entry in placed) {
        final image =
            _customMarkImage(finish, entry.part, entry.part.capsule!, density);
        images!.add(image);
        if (image != null) {
          _marks(canvas, current, bounds, density,
              parts: placed, customImages: images);
          return;
        }
      }
    }
    final recorder = ui.PictureRecorder();
    _marks(Canvas(recorder), current, bounds, density,
        parts: placed, customImages: images, antialias: false);
    final picture = recorder.endRecording();
    try {
      // Built-in marks in standalone SVG resolve three covered samples to
      // alpha 191. Custom round marks retain the canvas coverage convention.
      resolver.paint(canvas, picture, pixels, density, pixelPhase,
          precision: FlatBodyResolver.sampleScale(pixels, preferred: 7),
          roundCoverageUp:
              !flatThumbnail || placed.every((entry) => !entry.builtIn));
    } finally {
      picture.dispose();
    }
  }

  void _marks(
      Canvas canvas, AvatarFrame current, Rect bounds, double pixelsPerUnit,
      {List<PlacedMarkPart>? parts,
      List<AvatarMaterialImage?>? customImages,
      bool antialias = true}) {
    final placed = parts ??
        current.placedMarks ??
        current.layoutMarks(bounds, geometry.seed);
    final fill = srgbColor(color);
    for (final (index, entry) in placed.indexed) {
      final (:part, :growth, :builtIn) = entry;
      final turn = part.turn.isFinite ? part.turn : 0.0;
      final offset = _markOffset(part) * growth;
      final scale = _markScale(part) * growth;
      final dx = offset.dx;
      final dy = offset.dy;
      canvas.save();
      if (_liveScene || canvas is _SvgCanvas && canvas.commands == null) {
        final cos = math.cos(turn), sin = math.sin(turn);
        final center = bounds.center;
        final position = center + Offset(dx, dy);
        // Compose rotation about the body center before applying the inverse
        // root in standalone SVG or rounding the standalone scene overlay.
        final pivotX = center.dx + (cos * -center.dx - sin * -center.dy);
        final pivotY = center.dy + (sin * -center.dx + cos * -center.dy);
        final round =
            _liveScene || canvas is _SvgCanvas && canvas._sceneOverlay;
        double linear(double value) =>
            round ? _sceneRound(value, 10000) : value;
        double translation(double value) =>
            round ? eyePathCoordinate(value) : value;
        final a = linear(cos * scale);
        final b = linear(sin * scale);
        final c = linear(-sin * scale);
        final x = translation(cos * position.dx - sin * position.dy + pivotX);
        final y = translation(sin * position.dx + cos * position.dy + pivotY);
        final matrix = Float64List.fromList([
          a,
          b,
          0,
          0,
          c,
          a,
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
        if (canvas is _FlatCanvasCapture &&
            !canvas.ribbonsOnly &&
            material != AvatarMaterial.flat) {
          canvas.applyMaterialMarkTransform(bounds, current.pose, matrix);
        } else {
          canvas.transform(matrix);
        }
      } else {
        canvas.translate(bounds.center.dx, bounds.center.dy);
        canvas.rotate(turn);
        canvas.translate(dx, dy);
        canvas.scale(scale);
      }
      final capsule = part.capsule;
      final outline = part.outline;
      final outlineKey = part.outlineKey;
      final shapeKey = capsule ?? outlineKey;
      final image = markImages[shapeKey];
      final finish = customMaterial;
      final customImage = customImages != null && index < customImages.length
          ? customImages[index]
          : finish != null && shapeKey != null && canvas is! _SvgCanvas
              ? _customMarkImage(finish, part, shapeKey, pixelsPerUnit)
              : null;
      if (canvas is _FlatCanvasCapture) {
        canvas.localBoundsOverride = part.bounds;
      }
      if (customImage != null) {
        _drawMaterialImage(canvas, customImage, opacity: 1);
      } else if (image != null) {
        _drawMaterialImage(canvas, image, opacity: color.a);
      } else if (capsule != null && !capsule.isEmpty && capsule.isFinite) {
        final renderer = surface ?? capsuleSurface;
        final shaded = (canvas is! _SvgCanvas ||
                canvas is _FlatCanvasCapture) &&
            (renderer?.capsule(canvas, capsule, color, pixelsPerUnit) ?? false);
        if (!shaded) {
          if (canvas is _SvgCanvas) {
            canvas.drawMarkCapsule(capsule, fill, builtIn: builtIn);
          } else {
            final shape = _markCapsuleOutline(capsule, builtIn: builtIn);
            final paint = Paint()
              ..color = fill
              ..isAntiAlias = antialias;
            if (antialias || (flatThumbnail && builtIn)) {
              canvas.drawRRect(shape, paint);
            } else {
              canvas.drawPath(
                  _sampledCapsule(shape, pixelsPerUnit * scale.abs(),
                      builtIn: builtIn),
                  paint);
            }
          }
        }
      } else if (outline != null) {
        final renderer = markSurfaces[outlineKey];
        if (renderer != null && canvas is _FlatCanvasCapture) {
          renderer.outlineMark(canvas, color, pixelsPerUnit);
        } else if (part.svg case final source? when canvas is _SvgCanvas) {
          canvas.drawSourcePath(outline, Paint()..color = fill, source);
        } else if (renderer == null) {
          canvas.drawPath(outline, Paint()..color = fill);
        } else {
          renderer.outlineMark(canvas, color, pixelsPerUnit);
        }
      }
      if (canvas is _FlatCanvasCapture) canvas.localBoundsOverride = null;
      canvas.restore();
    }
  }

  AvatarMaterialImage? _customMarkImage(AvatarCustomMaterial finish,
      AvatarMarkPart part, Object shapeKey, double density) {
    final cache = customMarkCache;
    return cache == null
        ? _customMark(finish, part, density)
        : cache.render((finish, shapeKey, color, density),
            () => _customMark(finish, part, density));
  }

  static double _snapSampleCoordinate(
      double point, double density, double phase) {
    final pixel = point * density + phase;
    return ((pixel * 16 + .5).floorToDouble() / 16 - phase) / density;
  }

  void _ribbons(Canvas canvas, List<RibbonPiece> pieces,
      {required bool front,
      bool sampleTogether = false,
      ({ui.Image image, Rect bounds})? image,
      double samplingDensity = 0,
      Offset samplingPhase = Offset.zero}) {
    if (pieces.isEmpty) return;
    if (image != null) {
      _drawMaterialImage(canvas, image, opacity: 1);
      return;
    }
    // The CSS scene uses an SVG overlay with coordinates serialized to two
    // decimals. The live canvas uses the original floating-point vertices.
    Offset scenePoint(Offset point) =>
        Offset(eyePathCoordinate(point.dx), eyePathCoordinate(point.dy));
    final resolver = !sampleTogether &&
            !kIsWeb &&
            !_liveScene &&
            samplingDensity > 0 &&
            canvas is! _SvgCanvas
        ? flatResolver
        : null;
    final layer = pieces.where((piece) => piece.front == front).toList();
    if (layer.isEmpty) return;
    Rect? layerPixels;
    if (resolver != null) {
      final bounds =
          sliceContourBounds([for (final piece in layer) piece.points]);
      layerPixels =
          FlatBodyResolver.pixelBounds(bounds, samplingDensity, samplingPhase);
    }
    final layerRecorder = layerPixels == null ? null : ui.PictureRecorder();
    final layerCanvas = layerRecorder == null ? canvas : Canvas(layerRecorder);

    // SwiftShader snaps Canvas2D polygon vertices to sixteenths of a pixel.
    double snap(double point, double phase) =>
        _snapSampleCoordinate(point, samplingDensity, phase);

    final palette = geometry.colorsForRibbons(color);
    for (final piece in layer) {
      final run = palette[piece.lane];
      Color colorAt(double t) {
        final x = t * (run.length - 1);
        final i = math.min(x.floor(), run.length - 2);
        final mixed = Color.lerp(run[i], run[i + 1], x - i)!;
        double channel(double value) => (255 * value).round() / 255;
        return Color.from(
            alpha: mixed.a,
            red: channel(mixed.r),
            green: channel(mixed.g),
            blue: channel(mixed.b));
      }

      final middle = colorAt((piece.from + piece.to) / 2);
      final short = (piece.end - piece.start).distance <= .01;
      final end = short ? piece.start + const Offset(.01, 0) : piece.end;
      final colors = short
          ? [middle, middle, middle]
          : [colorAt(piece.from), middle, colorAt(piece.to)];
      if (canvas is _FlatCanvasCapture) {
        canvas.drawRibbon(piece.points, piece.start, end, colors, front: front);
        continue;
      }
      final List<Offset> points;
      if (layerRecorder != null || sampleTogether) {
        points = [
          for (final point in piece.points)
            Offset(snap(point.dx, samplingPhase.dx),
                snap(point.dy, samplingPhase.dy)),
        ];
      } else {
        points =
            _liveScene ? piece.points.map(scenePoint).toList() : piece.points;
      }
      final path = Path()..addPolygon(points, true);
      if (canvas is _SvgCanvas) {
        canvas.drawGradient(path, piece.start, end, colors,
            pathData: () => _svgRibbonPolygon(piece.points));
      } else {
        final paint = Paint();
        if (short) {
          paint.color = middle;
        } else {
          paint.shader = ui.Gradient.linear(
              _liveScene ? scenePoint(piece.start) : piece.start,
              _liveScene ? scenePoint(end) : end,
              colors,
              [0, .5, 1]);
        }
        if (layerRecorder != null || sampleTogether) {
          layerCanvas.drawPath(path, paint..isAntiAlias = false);
          continue;
        }
        final pixels = resolver == null
            ? null
            : FlatBodyResolver.pixelBounds(
                path.getBounds(), samplingDensity, samplingPhase);
        if (pixels == null) {
          canvas.drawPath(path, paint);
        } else {
          // Resolve before compositing so different ribbons keep independent
          // edge coverage where their polygons overlap.
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawPath(path, paint);
          final picture = recorder.endRecording();
          try {
            resolver!.paint(
                canvas, picture, pixels, samplingDensity, samplingPhase,
                precision: 5);
          } finally {
            picture.dispose();
          }
        }
      }
    }
    if (layerRecorder != null) {
      final picture = layerRecorder.endRecording();
      final pixels = layerPixels!;
      final precision = FlatBodyResolver.sampleScale(pixels, preferred: 7) == 7
          ? 7
          : FlatBodyResolver.sampleScale(pixels, preferred: 5);
      try {
        // Overlapping ribbons share opaque samples until the layer resolves.
        resolver!.paint(canvas, picture, pixels, samplingDensity, samplingPhase,
            precision: precision, roundCoverageUp: true);
      } finally {
        picture.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(AvatarPainter oldDelegate) =>
      oldDelegate.geometry != geometry ||
      oldDelegate.frame != frame ||
      oldDelegate.color != color ||
      oldDelegate.eyeColor != eyeColor ||
      oldDelegate.depth != depth ||
      oldDelegate.material != material ||
      oldDelegate.renderer != renderer ||
      oldDelegate.flatThumbnail != flatThumbnail ||
      oldDelegate.sceneLayerCache != sceneLayerCache ||
      oldDelegate.customMaterial != customMaterial ||
      oldDelegate.flatResolver != flatResolver ||
      oldDelegate.flatBitmapCache != flatBitmapCache ||
      oldDelegate.flatCanvasLive != flatCanvasLive ||
      oldDelegate.retainLiveView != retainLiveView ||
      oldDelegate.materialViewport != materialViewport ||
      oldDelegate.fittedCoatBitmap != fittedCoatBitmap ||
      oldDelegate.flatPixelPhase != flatPixelPhase ||
      oldDelegate.bodyImage != bodyImage ||
      oldDelegate.ribbonImages != ribbonImages ||
      oldDelegate.ribbonCanvasLive != ribbonCanvasLive ||
      liveBodyImage != null ||
      oldDelegate.surface != surface ||
      oldDelegate.capsuleSurface != capsuleSurface ||
      oldDelegate.markSurfaces != markSurfaces ||
      oldDelegate.markImages != markImages ||
      oldDelegate.devicePixelRatio != devicePixelRatio;
}

RRect _markCapsuleOutline(Rect box, {required bool builtIn}) {
  final radius = box.width / 2;
  if (!builtIn) {
    return RRect.fromRectAndRadius(box, Radius.circular(radius));
  }
  // The upstream flat Canvas fills the capsule from its SVG arcs. The
  // material renderers instead use the original, unrounded box.
  final r = eyePathCoordinate(radius);
  final top = eyePathCoordinate(box.top + radius);
  final bottom = eyePathCoordinate(box.bottom - radius);
  return RRect.fromLTRBR(-r, top - r, r, bottom + r, Radius.circular(r));
}

Path _sampledCapsule(RRect capsule, double density, {required bool builtIn}) {
  final radius = capsule.tlRadiusX;
  final top = Offset(capsule.center.dx, capsule.top + radius);
  final bottom = Offset(capsule.center.dx, capsule.bottom - radius);
  // The reference uses fewer conic subdivisions for small authored circles.
  // Refine the arcs as the output grows to limit the chord error.
  final radiusInPixels = radius * density;
  var segments = !builtIn && radiusInPixels <= 2 ? 2 : 4;
  while (radiusInPixels * (1 - math.cos(math.pi / (4 * segments))) > .25) {
    if (segments == 128) {
      // Let Flutter rasterize the exact curve when a tiny viewport would
      // otherwise require tessellating thousands of offscreen vertices.
      return Path()..addRRect(capsule);
    }
    segments *= 2;
  }
  final vertices = <Offset>[];
  for (final (center, start, end) in [
    (top, const Offset(-1, 0), const Offset(0, -1)),
    (top, const Offset(0, -1), const Offset(1, 0)),
    (bottom, const Offset(1, 0), const Offset(0, 1)),
    (bottom, const Offset(0, 1), const Offset(-1, 0)),
  ]) {
    for (var i = 0; i <= segments; i++) {
      final t = i / segments;
      final u = 1 - t;
      final weight = math.sqrt2 * u * t;
      final point = (start * (u * u) + (start + end) * weight + end * (t * t)) /
          (u * u + weight + t * t);
      vertices.add(center + point * radius);
    }
  }
  return Path()..addPolygon(vertices, true);
}

void _about(Canvas canvas, Offset center, void Function() transform) {
  canvas.translate(center.dx, center.dy);
  transform();
  canvas.translate(-center.dx, -center.dy);
}

class _Projection {
  _Projection(AvatarPose pose, Offset center)
      : this._angles(pose.yaw, pose.pitch, center);

  _Projection.scene(AvatarPose pose, Offset center)
      : this._angles(
            _sceneRound(pose.yaw, 10000),
            _sceneRound(pose.pitch, 10000),
            Offset(eyePathCoordinate(center.dx), eyePathCoordinate(center.dy)));

  _Projection._angles(double yaw, double pitch, this.center)
      : cy = math.cos(yaw),
        sy = math.sin(yaw),
        cp = math.cos(pitch),
        sp = math.sin(pitch);
  final Offset center;
  final double cy, sy, cp, sp;

  double displacementFrom(_Projection previous, Size size, double depth) {
    final dx = size.width / 2 * (cy - previous.cy).abs() +
        depth / 2 * (sy - previous.sy).abs();
    final dy = size.height / 2 * (cp - previous.cp).abs() +
        size.width / 2 * (sy * sp - previous.sy * previous.sp).abs() +
        depth / 2 * (cy * sp - previous.cy * previous.sp).abs();
    return Offset(dx, dy).distance;
  }

  Offset point(Offset p, double z) => Offset(
      center.dx + cy * (p.dx - center.dx) + sy * z,
      center.dy +
          sy * sp * (p.dx - center.dx) +
          cp * (p.dy - center.dy) -
          cy * sp * z);
  double normalDepth(Offset normal) => normal.dy * sp - normal.dx * sy * cp;

  Float64List sideMatrix(double x, {double localX = 0}) {
    final origin = point(Offset(x, 0), -localX);
    return Float64List.fromList([
      -sy,
      cy * sp,
      0,
      0,
      0,
      cp,
      0,
      0,
      0,
      0,
      1,
      0,
      origin.dx,
      origin.dy,
      0,
      1
    ]);
  }

  Float64List eyeMatrix(EyePlane plane) {
    final slope = plane.slope;
    final planar = matrix(
        plane.height - plane.center.dx * slope.dx - plane.center.dy * slope.dy);
    planar[0] += sy * slope.dx;
    planar[1] -= cy * sp * slope.dx;
    planar[4] += sy * slope.dy;
    planar[5] -= cy * sp * slope.dy;
    return planar;
  }

  Float64List matrix(double z) {
    final origin = point(Offset.zero, z);
    return Float64List.fromList([
      cy,
      sy * sp,
      0,
      0,
      0,
      cp,
      0,
      0,
      0,
      0,
      1,
      0,
      origin.dx,
      origin.dy,
      0,
      1
    ]);
  }
}
