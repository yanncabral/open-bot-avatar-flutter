part of 'painter.dart';

const _sceneFill = 'position:absolute;left:0;top:0;width:100%;height:100%;';

double _sceneRound(double value, int scale) =>
    (value * scale + .5).floorToDouble() / scale;

String _sceneRounded(double value, [int scale = 100]) =>
    _svgNumber(_sceneRound(value, scale));

String _sceneUnit(double value) => '${_sceneRounded(value)}cqw';

/// Retains the unprojected CSS-like layers of one mounted Flutter scene.
class AvatarSceneLayerCache {
  static const _maxPixels = 1024 * 1024;
  final _layers = <Path, ({ui.Image image, Rect bounds})>{};
  (AvatarVolume, double, Color)? _style;
  int _pixels = 0;

  void prepare(AvatarVolume volume, double density, Color color) {
    final style = (volume, density, color);
    if (style == _style) return;
    clear();
    _style = style;
  }

  void draw(Canvas canvas, Path path, Paint paint, double density) {
    var layer = _layers[path];
    if (layer == null) {
      final box = path.getBounds().inflate(.3);
      final origin =
          Offset(eyePathCoordinate(box.left), eyePathCoordinate(box.top));
      // Keep one transparent pixel for filtering beyond the SVG box.
      final width = (eyePathCoordinate(box.width) * density).ceil() + 2;
      final height = (eyePathCoordinate(box.height) * density).ceil() + 2;
      if (width > 1024 ||
          height > 1024 ||
          _pixels + width * height > _maxPixels) {
        canvas.drawPath(path, paint);
        return;
      }
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..translate(1, 1)
        ..scale(density)
        ..translate(-origin.dx, -origin.dy)
        ..drawPath(path, paint);
      final picture = recorder.endRecording();
      try {
        final image = picture.toImageSync(width, height);
        final bounds = (origin - Offset(1 / density, 1 / density)) &
            Size(width / density, height / density);
        layer = (image: image, bounds: bounds);
      } finally {
        picture.dispose();
      }
      _layers[path] = layer;
      _pixels += width * height;
    }
    final image = layer.image;
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        layer.bounds,
        Paint()..filterQuality = FilterQuality.low);
  }

  void clear() {
    for (final layer in _layers.values) {
      layer.image.dispose();
    }
    _layers.clear();
    _pixels = 0;
    _style = null;
  }
}

/// Creates the HTML layer structure for a flat CSS 3D avatar scene.
///
/// The host supplies a square container and controls the body tint with CSS
/// `color` and the eye tint with `--avatar-ink`. The markup contains both slice
/// stacks, independent eye layers, and empty SVG overlays for animation.
/// Depth is rounded to the nearest half unit as in the reference scene.
String renderAvatarScene({
  required AvatarDefinition definition,
  double depth = avatarDefaultDepth,
}) {
  depth = avatarRenderDepth(depth);
  final geometry = AvatarGeometry(definition);
  final volume = geometry.volume(depth);
  final bounds = volume.bounds;

  String stack(List<VolumeSlice> slices, String axis) {
    final markup = StringBuffer(
        '<div data-stack="$axis" style="${_sceneFill}transform-style:preserve-3d">');
    for (final slice in slices) {
      final path = slice.outline;
      final contours = slice.contours;
      final box = _sceneSliceBox(slice);
      final source = contours != null
          ? svgSliceContours(contours)
          : volume.coreSvgOutline(
                  path, geometry._svgContours, geometry._svgSource) ??
              _svgPath(path);
      final viewBox = [box.left, box.top, box.width, box.height]
          .map(_sceneRounded)
          .join(' ');
      final place = slice.axis == VolumeAxis.depth
          ? 'left:${_sceneUnit(box.left)};top:${_sceneUnit(box.top)};'
              'transform:translateZ(${_sceneUnit(slice.at)})'
          : 'left:${_sceneUnit(slice.at + box.left)};top:${_sceneUnit(box.top)};'
              'transform-origin:${_sceneUnit(-box.left)} 50%;transform:rotateY(90deg)';
      final rule = contours != null || path.fillType == PathFillType.evenOdd
          ? ' fill-rule="evenodd"'
          : '';
      markup.write('<svg viewBox="$viewBox" style="position:absolute;'
          'width:${_sceneUnit(box.width)};height:${_sceneUnit(box.height)};'
          'overflow:visible;$place" aria-hidden="true">'
          '<path d="$source"$rule fill="currentColor"/></svg>');
    }
    return (markup..write('</div>')).toString();
  }

  String eye(int index, EyePlane plane) {
    final center = plane.center;
    final width = 4 * geometry.eyeScale, height = 11 * geometry.eyeScale;
    final x = center.dx - width / 2, y = center.dy - height / 2;
    final viewBox = [x, y, width, height].map(_sceneRounded).join(' ');
    const ink = 'var(--avatar-ink,#151515)';
    final arc = _happyArcPath(center, width, height);
    final svgStyle = '${_sceneFill}overflow:visible;display:none';
    return '<div data-eye="$index" style="position:absolute;'
        'left:${_sceneUnit(x)};top:${_sceneUnit(y)};width:${_sceneUnit(width)};'
        'height:${_sceneUnit(height)};backface-visibility:hidden;transform:${_sceneEyeTransform(plane)}">'
        '<i style="position:absolute;inset:0;border-radius:999px;background:$ink"></i>'
        '<svg viewBox="$viewBox" style="$svgStyle" aria-hidden="true">'
        '<path d="$arc" fill="none" stroke="$ink" '
        'stroke-width="${_sceneRounded(width * .6)}" stroke-linecap="round"/></svg>'
        '<svg data-morph viewBox="$viewBox" style="$svgStyle" aria-hidden="true">'
        '<path fill="$ink"/></svg></div>';
  }

  String overlay(String side) => '<svg data-fx="$side" viewBox="0 0 100 100" '
      'style="${_sceneFill}overflow:visible;pointer-events:none" '
      'fill="currentColor" aria-hidden="true"></svg>';

  return '<div data-avatar-scene="${_sceneKey(definition.id, geometry._normalizedSource, depth)}" '
      'style="position:relative;width:100%;height:100%;container-type:size">'
      '${overlay('back')}'
      '<div data-motion style="${_sceneFill}will-change:transform;'
      'transform-origin:${_sceneUnit(bounds.center.dx)} ${_sceneUnit(bounds.bottom)}">'
      '<div data-view style="${_sceneFill}transform-style:preserve-3d;'
      'transform-origin:${_sceneUnit(bounds.center.dx)} ${_sceneUnit(bounds.center.dy)}">'
      '${stack(volume.depthSlices, 'z')}${stack(volume.horizontalSlices, 'x')}'
      '${volume.eyePlanes.indexed.map((entry) => eye(entry.$1, entry.$2)).join()}'
      '</div></div>${overlay('front')}</div>';
}

({double left, double top, double width, double height}) _sceneSliceBox(
    VolumeSlice slice) {
  final contours = slice.contours;
  final bounds = contours == null
      ? slice.authoredBounds ?? slice.outline.getBounds()
      : _sceneContourBounds(contours);
  const pad = .3;
  return (
    left: bounds.left - pad,
    top: bounds.top - pad,
    width: bounds.width + 2 * pad,
    height: bounds.height + 2 * pad,
  );
}

Rect _sceneContourBounds(List<List<Offset>> contours) {
  var left = double.infinity, top = double.infinity;
  var right = double.negativeInfinity, bottom = double.negativeInfinity;
  for (final contour in contours) {
    for (final point in contour) {
      left = math.min(left, point.dx);
      top = math.min(top, point.dy);
      right = math.max(right, point.dx);
      bottom = math.max(bottom, point.dy);
    }
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

String _sceneKey(String id, String path, double depth) {
  final key = '$id|$path|${_svgNumber(depth)}';
  return 'oba-${avatarSeed(key).toRadixString(36)}';
}

String _sceneEyeTransform(EyePlane plane) =>
    'translateZ(${_sceneUnit(plane.height + 1.5)}) '
    'matrix3d(1,0,${_sceneRounded(plane.slope.dx, 10000)},0,'
    '0,1,${_sceneRounded(plane.slope.dy, 10000)},0,0,0,1,0,0,0,0,1)';

/// Per-frame data for the matching [renderAvatarScene] layer structure.
typedef AvatarSceneFrame = ({
  String scene,
  String motion,
  String view,
  double body,
  String back,
  String front,
  String stack,
  List<bool> slices,
  List<AvatarSceneEye> eyes,
});

/// CSS transforms and path data for one eye layer.
typedef AvatarSceneEye = ({
  bool visible,
  bool happy,
  String transform,
  String pill,
  String d,
});

/// Samples the CSS scene at a given time. Apply [AvatarSceneFrame] fields to
/// the corresponding data attributes from [renderAvatarScene].
/// [color] supplies the ribbon palette. State marks inherit CSS currentColor.
AvatarSceneFrame buildAvatarSceneFrame({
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
  double depth = avatarDefaultDepth,
  double? size,
  double time = 0,
  bool reducedMotion = false,
}) {
  depth = avatarRenderDepth(depth);
  final clock = time.isFinite ? time : 0.0;
  final resolved = pose ??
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
        reducedMotion: reducedMotion,
      );
  final geometry = AvatarGeometry(definition);
  final volume = geometry.volume(depth);
  final bounds = volume.bounds;
  final projected = _Projection(resolved, bounds.center);
  final side = projected.cy.abs() < projected.sy.abs();
  final visible = volume
      .projectedSlices(
        axis: side ? VolumeAxis.horizontal : VolumeAxis.depth,
        sweep: Offset(projected.sy, projected.cy * projected.sp).distance,
        insetScale: math.min(projected.cy.abs(), projected.cp.abs()),
        logicalSize: size,
        screenSpacing: false,
      )
      .toSet();
  final body = AvatarPainter.scaleForBody(resolved);
  final inputs = geometry.eyeShapeInputs(resolved);
  final width = 4 * geometry.eyeScale, height = 11 * geometry.eyeScale;
  AvatarSceneEye eye(int index, EyePlane plane) {
    final open = index == 0 ? inputs.left : inputs.right;
    final happy = inputs.arc == 1 && inputs.slit == 0;
    final data = StringBuffer();
    if (!happy && (inputs.arc > 0 || inputs.slit > 0)) {
      eyeShape(width, height, open, inputs.arc, inputs.slit,
          svg: data, svgOrigin: plane.center, svgCoordinate: _sceneRounded);
    }
    return (
      visible:
          projected.cy * projected.cp - projected.normalDepth(plane.slope) >
              1e-6,
      happy: happy,
      transform: '${_sceneEyeTransform(plane)} '
          'translate(${_sceneUnit(inputs.gaze.dx)},${_sceneUnit(inputs.gaze.dy)})',
      pill: 'translateY(${_sceneUnit((height - open) * .18)}) '
          'scaleY(${_sceneRounded(open / height, 10000)})',
      d: data.toString(),
    );
  }

  final current = AvatarFrame(resolved, clock, reducedMotion);
  final notifier = ValueNotifier(current);
  final back = _SvgCanvas.sceneOverlay(), front = _SvgCanvas.sceneOverlay();
  try {
    final painter = AvatarPainter(
      geometry: geometry,
      frame: notifier,
      color: color,
      eyeColor: avatarDefaultEyeColor,
      depth: depth,
      material: AvatarMaterial.flat,
    );
    if (!reducedMotion && resolved.ribbons > .01) {
      final ribbons = geometry.ribbons(resolved, bounds);
      painter._ribbons(back, ribbons, front: false);
      painter._ribbons(front, ribbons, front: true);
    }
    painter._marks(front, current, bounds, 1);
  } finally {
    notifier.dispose();
  }

  final stack = side ? volume.horizontalSlices : volume.depthSlices;
  return (
    scene: _sceneKey(definition.id, geometry._normalizedSource, depth),
    motion: 'translate(0,${_sceneUnit(resolved.lift)}) '
        'rotate(${_sceneRounded(resolved.roll)}deg) '
        'scale(${_sceneRounded(resolved.sx, 10000)},${_sceneRounded(resolved.sy, 10000)})',
    view: '${body < 1 ? 'scale(${_sceneRounded(body, 10000)}) ' : ''}'
        'rotateX(${_sceneRounded(resolved.pitch, 10000)}rad) '
        'rotateY(${_sceneRounded(resolved.yaw, 10000)}rad)',
    body: body,
    back: back.finishContent(),
    front: front.finishContent(),
    stack: side ? 'x' : 'z',
    slices: List.unmodifiable(stack.map(visible.contains)),
    eyes: List.unmodifiable(
        volume.eyePlanes.indexed.map((entry) => eye(entry.$1, entry.$2))),
  );
}
