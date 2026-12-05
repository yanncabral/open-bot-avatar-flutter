import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'custom_material.dart';
import 'definition.dart';
import 'flat_canvas_stub.dart'
    if (dart.library.js_interop) 'flat_canvas_web.dart';
import 'flat_resolve.dart';
import 'fluffy_body.dart';
import 'marks.dart';
import 'motion.dart';
import 'painter.dart';
import 'ribbon_canvas_live.dart';
import 'srgb.dart';
import 'surface_renderer.dart';
import 'volume.dart';

/// Rasterizes a frame using the same pose and geometry as OpenBotAvatar.
///
/// On the web, flat exports use the
/// browser renderer when available. Animated frames use Canvas2D paths.
/// Thumbnails rasterize the standalone SVG.
///
/// Pass a [pose] from [computeAvatarPose] to capture a fixed point in an
/// animation. Without a [pose], state, mood, and view compute the frame.
/// [time] is in seconds and controls the mark layout. The caller
/// owns the resulting image and should dispose it after use. For pixel
/// comparisons across Flutter backends, request [ImageByteFormat.rawRgba] and
/// unpremultiply the RGB channels if straight alpha is needed. Pass a [viewBox]
/// from [avatarExtent] to fit the full animation envelope inside the image.
/// An explicit view box is clipped and centered in the square output. [size]
/// is the logical side length. [pixelRatio] scales the output pixels and material
/// density while preserving the logical slice selection. Fractional output
/// dimensions round up, as in a Flutter repaint boundary capture.
/// Pass [AvatarRenderer.scene] as [renderer] to capture the layered flat scene.
/// Set [still] to match a widget thumbnail, with a static pose and full slice
/// detail for the flat finish.
Future<Image> renderAvatarImage({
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
  AvatarMaterial material = AvatarMaterial.flat,
  AvatarRenderer renderer = AvatarRenderer.canvas,
  AvatarCustomMaterial? customMaterial,
  Color color = avatarDefaultColor,
  Color eyeColor = avatarDefaultEyeColor,
  int size = 100,
  double pixelRatio = 1,
  double depth = avatarDefaultDepth,
  double time = 0,
  bool reducedMotion = false,
  bool still = false,
  Rect? viewBox,
}) async {
  if (size < 1) throw ArgumentError.value(size, 'size', 'Must be positive.');
  final scaledSize = size * pixelRatio;
  if (!scaledSize.isFinite || scaledSize <= 0) {
    throw ArgumentError.value(pixelRatio, 'pixelRatio',
        'Must produce a finite, positive image size.');
  }
  final pixelSize = scaledSize.ceil();
  if (viewBox != null && (viewBox.isEmpty || !viewBox.isFinite))
    throw ArgumentError.value(
        viewBox, 'viewBox', 'Must be a finite nonempty rectangle.');
  final scale = size / (viewBox?.longestSide ?? 100);
  final scene = renderer == AvatarRenderer.scene;
  if (scene) {
    material = AvatarMaterial.flat;
    customMaterial = null;
  }
  if (still) reducedMotion = true;
  final logicalSize = viewBox == null ? size.toDouble() : 100 * scale;
  final density = logicalSize / 100 * pixelRatio;
  final center = Offset(size / 2, size / 2);
  final offset =
      viewBox == null ? Offset.zero : center - viewBox.center * scale;
  final clip = viewBox == null
      ? null
      : Rect.fromCenter(
          center: center,
          width: viewBox.width * scale,
          height: viewBox.height * scale,
        );
  final pixelClip = clip == null
      ? null
      : Rect.fromPoints(
          clip.topLeft * pixelRatio, clip.bottomRight * pixelRatio);
  final pixelOrigin = offset * pixelRatio;
  depth = avatarRenderDepth(depth);
  final clock = !still && time.isFinite ? time : 0.0;
  final geometry = AvatarGeometry(definition);
  final current = AvatarFrame(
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
  );
  final volume = geometry.volume(depth);
  final marks = current.layoutMarks(volume.bounds, geometry.seed);
  final frame = ValueNotifier(
      AvatarFrame(current.pose, clock, reducedMotion, placedMarks: marks));
  SurfaceRenderer? surface;
  SurfaceRenderer? capsuleSurface;
  FluffyBodyImage? bodyImage;
  Image? viewportMask;
  RibbonBitmaps ribbonImages = const {};
  final markImages = <Object, FluffyBodyImage>{};
  final markSurfaces = <AvatarMarkOutlineKey, SurfaceRenderer>{};
  final customMarkCache =
      customMaterial == null ? null : AvatarMaterialMarkCache();
  final sceneLayerCache = scene ? AvatarSceneLayerCache() : null;
  try {
    if (customMaterial == null &&
        material != AvatarMaterial.flat &&
        (depth > 0 || marks.isNotEmpty)) {
      final fluffy = material == AvatarMaterial.fluffy;
      final highQuality = density >= 1.4;
      Future<SurfaceRenderer?> prepare(AvatarVolume volume, bool highQuality,
          {bool capsuleOnly = false}) async {
        try {
          return await SurfaceRenderer.load(volume,
              highQuality: highQuality,
              fluffy: fluffy,
              capsuleOnly: capsuleOnly);
        } catch (_) {
          return null;
        }
      }

      Future<SurfaceRenderer?>? capsuleLoad;
      Future<void> prepareCapsules() async {
        if (surface != null) return;
        // The analytic capsule only needs a texture to bind to its sampler.
        capsuleSurface =
            await (capsuleLoad ??= prepare(volume, false, capsuleOnly: true));
      }

      final showBody =
          depth > 0 && AvatarPainter.scaleForBody(current.pose) > .001;
      if (!fluffy) {
        if (showBody) {
          surface = await prepare(volume, highQuality);
        }
        if (marks.any((entry) => entry.part.capsule != null)) {
          await prepareCapsules();
        }
      } else if (showBody) {
        try {
          bodyImage = await renderFluffyBody(
              geometry, volume, current.pose, color, eyeColor, density);
        } on Exception {
          // The same shader can back both image export and the live widget.
          surface = await prepare(volume, highQuality);
        }
      }
      final outlines = <AvatarMarkOutlineKey, Path>{};
      final capsules = <Rect>{};
      for (final entry in marks) {
        final part = entry.part;
        final capsule = part.capsule;
        if (fluffy && capsule != null && !capsule.isEmpty && capsule.isFinite) {
          if (capsule.height / capsule.width > 32) {
            await prepareCapsules();
            continue;
          }
          capsules.add(capsule);
          continue;
        }
        final key = part.outlineKey;
        final path = part.outline;
        if (key == null || path == null) continue;
        outlines[key] = path;
      }
      for (final capsule in capsules) {
        try {
          markImages[capsule] =
              await renderFluffyCapsule(capsule, color, density);
        } on Exception {
          await prepareCapsules();
        }
      }
      for (final MapEntry(key: key, value: path) in outlines.entries) {
        final model = AvatarVolume.forMark(path, svg: key.svg, box: key.bounds);
        if (model == null) continue;
        if (fluffy) {
          try {
            markImages[key] = await renderFluffyMark(model, color, density);
            continue;
          } on Exception {
            // Render the outline with the shader when the mesh fails.
          }
        }
        final renderer = await prepare(
            model, SurfaceRenderer.markHighQuality(model, density));
        if (renderer != null) markSurfaces[key] = renderer;
      }
    }
    if (kIsWeb &&
        (!scene || still) &&
        (material == AvatarMaterial.flat ||
            (!still && depth == 0 && marks.isEmpty)) &&
        customMaterial == null) {
      final painter = AvatarPainter(
        geometry: geometry,
        frame: frame,
        depth: depth,
        material: material,
        color: color,
        eyeColor: eyeColor,
        flatThumbnail: still,
      );
      if (still) {
        final thumbnail = captureFlatThumbnail(painter, density, pixelOrigin,
            viewportSide: clip == null ? null : pixelSize);
        final image =
            await rasterizeFlatThumbnail(thumbnail, pixelSize, clip: pixelClip);
        if (image != null) return image;
      } else {
        final flat = FlatCanvasFrame.capture(painter, logicalSize);
        final image = rasterizeFlatCanvas(flat, pixelSize, density,
            origin: pixelOrigin, clip: pixelClip);
        if (image != null) return await image;
      }
    }
    // Compose the material and its ribbons with the browser's image sampling.
    if (kIsWeb &&
        !still &&
        customMaterial == null &&
        (bodyImage != null ||
            surface != null ||
            capsuleSurface != null ||
            markImages.isNotEmpty ||
            markSurfaces.isNotEmpty)) {
      final capture = FlatCanvasFrame.capture(
          AvatarPainter(
            geometry: geometry,
            frame: frame,
            depth: depth,
            material: material,
            color: color,
            eyeColor: eyeColor,
            bodyImage: bodyImage,
            surface: surface,
            capsuleSurface: capsuleSurface,
            devicePixelRatio: density,
            markImages: markImages,
            markSurfaces: markSurfaces,
          ),
          logicalSize);
      try {
        final image = await rasterizeMaterialCanvas(capture, pixelSize, density,
            origin: pixelOrigin, clip: pixelClip);
        if (image != null) return image;
      } finally {
        capture.disposeImages();
      }
    }
    if (kIsWeb &&
        !current.still &&
        customMaterial == null &&
        material != AvatarMaterial.flat &&
        current.pose.ribbons > .01) {
      final capture = FlatCanvasFrame.capture(
          AvatarPainter(
            geometry: geometry,
            frame: frame,
            depth: depth,
            material: AvatarMaterial.flat,
            color: color,
            eyeColor: eyeColor,
          ),
          logicalSize,
          ribbonsOnly: true);
      ribbonImages = await uploadRibbonLayers(capture, density, pixelOrigin,
          viewportSide: clip == null ? null : pixelSize);
    }
    final flatResolver = scene && !still ? null : await FlatBodyResolver.load();
    var logicalClip = clip;
    Rect? maskBounds;
    var isolateClipCoverage = false;
    if (pixelClip != null && pixelClip.isFinite) {
      final pixelBounds = Rect.fromLTRB(
          pixelClip.left.floorToDouble(),
          pixelClip.top.floorToDouble(),
          pixelClip.right.ceilToDouble(),
          pixelClip.bottom.ceilToDouble());
      if (pixelBounds != pixelClip && kIsWeb) {
        viewportMask = await rasterizeViewportMask(pixelClip, pixelSize);
        if (viewportMask != null) {
          maskBounds = pixelBounds;
          logicalClip = Rect.fromPoints(pixelBounds.topLeft / pixelRatio,
              pixelBounds.bottomRight / pixelRatio);
        }
      } else if (pixelBounds != pixelClip) {
        isolateClipCoverage = true;
      }
    }
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    if (maskBounds != null) {
      canvas
        ..saveLayer(maskBounds, Paint())
        ..save();
    }
    canvas.scale(pixelRatio);
    var flatPixelPhase = Offset.zero;
    // Let the image bounds crop the default viewport, as a repaint boundary
    // does. An extra clip can change image filtering on fractional Web frames.
    if (logicalClip != null) {
      // The sample grid stays anchored to the output pixels as the crop moves.
      flatPixelPhase = Offset(pixelOrigin.dx % 1, pixelOrigin.dy % 1);
      canvas.clipRect(logicalClip);
      // Blend the completed frame against the clip once. Independent scene
      // slices otherwise accumulate coverage on the fractional clip edge.
      if (isolateClipCoverage) canvas.saveLayer(logicalClip, Paint());
      canvas.translate(offset.dx, offset.dy);
    }
    Rect? materialViewport;
    if (!kIsWeb &&
        (bodyImage != null ||
            surface != null && material == AvatarMaterial.glass) &&
        !still) {
      if (clip != null) {
        materialViewport =
            Rect.fromLTWH(0, 0, pixelSize.toDouble(), pixelSize.toDouble());
      } else {
        materialViewport = FlatCanvasFrame.materialViewport(
            AvatarPainter(
                geometry: geometry,
                frame: frame,
                depth: depth,
                material: material,
                color: color,
                eyeColor: eyeColor),
            logicalSize,
            density,
            pixelOrigin);
      }
    }
    final picture = _paintFrame(
        canvas,
        recorder,
        AvatarPainter(
          geometry: geometry,
          frame: frame,
          depth: depth,
          material: material,
          renderer: renderer,
          flatThumbnail: still &&
              material == AvatarMaterial.flat &&
              customMaterial == null,
          sceneLayerCache: sceneLayerCache,
          customMaterial: customMaterial,
          customMarkCache: customMarkCache,
          flatResolver: flatResolver,
          flatPixelPhase: flatPixelPhase,
          color: color,
          eyeColor: eyeColor,
          surface: surface,
          capsuleSurface: capsuleSurface,
          materialViewport: materialViewport,
          bodyImage: bodyImage,
          ribbonImages: ribbonImages,
          markSurfaces: markSurfaces,
          markImages: markImages,
          devicePixelRatio: pixelRatio,
        ),
        logicalSize,
        viewportMask: viewportMask,
        isolateClipCoverage: isolateClipCoverage);
    try {
      return await picture.toImage(pixelSize, pixelSize);
    } finally {
      picture.dispose();
    }
  } finally {
    sceneLayerCache?.clear();
    customMarkCache?.clear();
    surface?.dispose();
    capsuleSurface?.dispose();
    bodyImage?.image.dispose();
    viewportMask?.dispose();
    disposeRibbonLayers(ribbonImages);
    for (final mark in markImages.values) {
      mark.image.dispose();
    }
    for (final renderer in markSurfaces.values) {
      renderer.dispose();
    }
    frame.dispose();
  }
}

Picture _paintFrame(
    Canvas canvas, PictureRecorder recorder, AvatarPainter painter, double size,
    {Image? viewportMask, required bool isolateClipCoverage}) {
  try {
    final bounds = Size.square(size);
    if ((painter.flatResolver == null || painter.color.a < 1) &&
        painter.depth == 0 &&
        (painter.frame.value.placedMarks!.isEmpty ||
            (painter.customMaterial == null &&
                painter.surface == null &&
                painter.markImages.isEmpty &&
                painter.markSurfaces.isEmpty))) {
      painter.paintVector(canvas, bounds);
    } else {
      painter.paint(canvas, bounds);
    }
    if (isolateClipCoverage) canvas.restore();
    if (viewportMask != null) {
      // Apply fractional viewport coverage once to the composed avatar.
      canvas
        ..restore()
        ..drawImage(
            viewportMask, Offset.zero, Paint()..blendMode = BlendMode.dstIn)
        ..restore();
    }
  } catch (_) {
    recorder.endRecording().dispose();
    rethrow;
  }
  return recorder.endRecording();
}
