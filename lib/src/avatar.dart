import 'dart:math' as math;
import 'dart:ui' show FlutterView, ViewFocusEvent, ViewFocusState;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderView;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'custom_material.dart';
import 'definition.dart';
import 'flat_canvas_live.dart';
import 'flat_resolve.dart';
import 'fluffy_body.dart';
import 'follow.dart';
import 'animator.dart';
import 'surface_renderer.dart';
import 'marks.dart';
import 'volume.dart';
import 'motion.dart';
import 'painter.dart';
import 'render_resources.dart';
import 'ribbon_canvas_live.dart';
import 'srgb.dart';

export 'painter.dart' show AvatarMaterial, AvatarRenderer;

/// Owns the live behavior, mood and gaze of one or more avatar widgets.
/// The caller owns its lifecycle and should call [dispose].
class AvatarController extends ChangeNotifier {
  AvatarController({
    AvatarBehavior? state,
    AvatarMood? mood,
    AvatarMotion? motion,
    Offset? lookAt,
    bool holdGaze = false,
    AvatarView view = (yaw: 0, pitch: 0),
  })  : _state = state ??
            (motion == AvatarMotion.thinking
                ? AvatarState.thinking
                : AvatarState.idle),
        _mood = mood ??
            (motion == AvatarMotion.happy
                ? AvatarMood.happy
                : AvatarMood.neutral),
        _lookAt = lookAt,
        _holdGaze = holdGaze,
        _view = view;

  AvatarBehavior _state;
  AvatarMood _mood;
  Offset? _lookAt;
  bool _holdGaze;
  AvatarView _view;

  AvatarBehavior get state => _state;
  set state(AvatarBehavior value) => update(state: value);

  AvatarMood get mood => _mood;
  set mood(AvatarMood value) => update(mood: value);

  /// Fixed gaze in the range −1 to 1 on each axis. Null releases the gaze.
  Offset? get lookAt => _lookAt;
  set lookAt(Offset? value) =>
      update(lookAt: value, clearLookAt: value == null);

  bool get holdGaze => _holdGaze;
  set holdGaze(bool value) => update(holdGaze: value);

  AvatarView get view => _view;
  set view(AvatarView value) => update(view: value);

  /// Applies several changes in one notification.
  ///
  /// A legacy [motion] preset supplies both state and mood. Explicit [state]
  /// and [mood] override the corresponding preset values.
  void update(
      {AvatarBehavior? state,
      AvatarMood? mood,
      AvatarMotion? motion,
      Offset? lookAt,
      bool clearLookAt = false,
      bool? holdGaze,
      AvatarView? view}) {
    final preset = motion == null ? null : resolveAvatarLook(motion: motion);
    final nextState = state ?? preset?.state ?? _state;
    final nextMood = mood ?? preset?.mood ?? _mood;
    final nextLook = clearLookAt ? null : lookAt ?? _lookAt;
    final nextHold = holdGaze ?? _holdGaze;
    final nextView = view ?? _view;
    if (identical(nextState, _state) &&
        nextMood == _mood &&
        nextLook == _lookAt &&
        nextHold == _holdGaze &&
        nextView == _view) return;
    _state = nextState;
    _mood = nextMood;
    _lookAt = nextLook;
    _holdGaze = nextHold;
    _view = nextView;
    notifyListeners();
  }
}

/// An interactive Flutter rendering of an Open Bot Avatar definition.
/// Definitions must satisfy the version 1 contract.
class OpenBotAvatar extends StatefulWidget {
  const OpenBotAvatar({
    super.key,
    required this.definition,
    this.controller,
    this.color = avatarDefaultColor,
    this.eyeColor = avatarDefaultEyeColor,
    AvatarBehavior? state,
    AvatarMood? mood,
    AvatarMotion? motion,
    this.material = AvatarMaterial.flat,
    this.renderer = AvatarRenderer.canvas,
    this.customMaterial,
    this.size = 100,
    this.depth = avatarDefaultDepth,
    this.followPointer = false,
    this.lookAt,
    this.holdGaze = false,
    this.view = (yaw: 0, pitch: 0),
    this.still = false,
    this.reducedMotion,
    this.label,
  })  : state = state ??
            (motion == AvatarMotion.thinking
                ? AvatarState.thinking
                : AvatarState.idle),
        mood = mood ??
            (motion == AvatarMotion.happy
                ? AvatarMood.happy
                : AvatarMood.neutral),
        assert(size >= 0 && size < double.infinity);

  final AvatarDefinition definition;
  final AvatarController? controller;
  final Color color, eyeColor;
  final AvatarBehavior state;
  final AvatarMood mood;
  final AvatarMaterial material;

  /// Scene draws the layered flat avatar, including its eyes and state marks.
  final AvatarRenderer renderer;

  /// Experimental finish. When supplied, it takes precedence over [material].
  final AvatarCustomMaterial? customMaterial;
  final double size;

  /// Volume depth, clamped to 0–14 and rendered to the nearest half unit.
  /// Non-finite values use the default depth.
  final double depth;

  /// Follows mouse or touch input in the same Flutter view in live mode.
  final bool followPointer;

  /// Fixed look target in normalized coordinates when no controller is set.
  final Offset? lookAt;

  /// Freezes the current look in live mode when no controller is set.
  final bool holdGaze;

  /// Extra yaw and pitch in radians when no controller is set.
  final AvatarView view;

  /// Paints a fixed pose. Controller changes still update it.
  final bool still;

  /// Null follows the nearest [MediaQuery] or the platform preference.
  final bool? reducedMotion;

  /// Null uses the definition name. An empty string makes it decorative.
  final String? label;

  @override
  State<OpenBotAvatar> createState() => _OpenBotAvatarState();
}

typedef _CoatKey = ({
  AvatarView view,
  AvatarEyeShapeInputs? eyes,
  _CoatStyle style,
});

typedef _CoatStyle = ({
  AvatarGeometry geometry,
  double depth,
  bool approximateEyes,
  Color color,
  Color ink,
  double pixelsPerUnit,
  int contextEpoch,
});

class _OpenBotAvatarState extends State<OpenBotAvatar>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  late final ValueNotifier<AvatarFrame> _frame;
  late AvatarGeometry _geometry;
  late AvatarValidation _definition;
  final _customMarkCache = AvatarMaterialMarkCache();
  SurfaceRenderer? _surface;
  SurfaceRenderer? _capsuleSurface;
  FlatBodyResolver? _flatResolver;
  final _flatBitmapCache = FlatBodyBitmapCache();
  final _fittedCoatBitmap = FittedMaterialBitmapCache();
  final _flatCanvasLive = kIsWeb ? FlatCanvasLive() : null;
  (AvatarBehavior, AvatarMood)? _browserMaterialLook;
  final _ribbonCanvasLive = kIsWeb ? RibbonCanvasLive() : null;
  final _sceneLayerCache = AvatarSceneLayerCache();
  FluffyBodyImage? _coat;
  ({_CoatKey key, FluffyBodyImage coat, AvatarPose pose})? _previousCoat;
  _CoatKey? _coatKey;
  AvatarPose? _coatPose;
  double _coatChangedAt = 0;
  double _lastCoatStart = 0;
  double _liveCoatInterval = .15;
  bool _coatPending = false;
  bool _coatAttempted = false;
  static bool _liveCoatRunning = false;

  AvatarEyeShapeInputs? _coatEyes(AvatarPose pose, {required bool reuse}) {
    if (widget.eyeColor.a == 0) return null;
    final eyes = _geometry.eyeShapeInputs(pose);
    if (!reuse) return eyes;
    // The reference keys eye offsets and simple pill dimensions in 1/20
    // viewBox units. Morphing outlines keep their full shape parameters.
    double snap(double value) => (value * 20 + .5).floorToDouble() / 20;
    final pill = eyes.arc == 0 && eyes.slit == 0;
    return (
      gaze: Offset(snap(eyes.gaze.dx), snap(eyes.gaze.dy)),
      left: pill ? snap(eyes.left) : eyes.left,
      right: pill ? snap(eyes.right) : eyes.right,
      arc: eyes.arc,
      slit: eyes.slit,
    );
  }

  // Ribbons and marks are drawn separately from the body image.
  bool get _mayReuseCoat => !_still;

  _CoatKey? _desiredCoat(AvatarPose pose, bool reuse) =>
      _customMaterial == null &&
              _material == AvatarMaterial.fluffy &&
              AvatarPainter.scaleForBody(pose) > .001 &&
              _depth > 0 &&
              _surfacePixelsPerUnit.isFinite &&
              _surfacePixelsPerUnit > 0
          ? (
              view: (yaw: pose.yaw, pitch: pose.pitch),
              eyes: _coatEyes(pose, reuse: reuse),
              style: (
                geometry: _geometry,
                depth: _depth,
                approximateEyes: reuse && widget.eyeColor.a > 0,
                color: widget.color.withValues(alpha: 1),
                ink: widget.eyeColor,
                pixelsPerUnit: _surfacePixelsPerUnit,
                contextEpoch: webFluffyContextEpoch.value
              ),
            )
          : null;

  // While a compatible replacement is being prepared, keep drawing the coat
  // from the previous view rather than briefly switching to the flat renderer.
  ({FluffyBodyImage coat, AvatarPose pose})? get _displayedCoat {
    if (_coat case final coat?) return (coat: coat, pose: _coatPose!);
    final saved = _previousCoat;
    if (!kIsWeb &&
        !_still &&
        (_coatPending || !_coatAttempted) &&
        saved != null &&
        saved.key.style == _coatKey?.style) {
      return (coat: saved.coat, pose: saved.pose);
    }
    return null;
  }

  void _prepareCoat() {
    if (!_definition.ok) return;
    final frame = _frame.value;
    final pose = frame.pose;
    final reuse = _mayReuseCoat;
    var key = _desiredCoat(pose, reuse);
    final previous = _coatKey;
    final saved = _previousCoat;
    final restored =
        saved != null && key != null && _matchesCoat(saved.key, key, reuse)
            ? saved
            : null;
    if (_coat == null && restored != null) {
      key = restored.key;
    } else if (key != null &&
        previous != null &&
        _matchesCoat(previous, key, reuse)) {
      key = previous;
    }
    if (previous != key) {
      if (previous?.style != key?.style) _fittedCoatBitmap.clear();
      if (restored != null) {
        _previousCoat = null;
      } else if (saved != null &&
          (saved.key.style != key?.style || _coat != null)) {
        saved.coat.image.dispose();
        _previousCoat = null;
      }
      if (_coat case final coat?) {
        if (key != null && previous?.style == key.style) {
          _previousCoat = (key: previous!, coat: coat, pose: _coatPose!);
        } else {
          coat.image.dispose();
        }
      }
      _coatKey = restored?.key ?? key;
      _coatPose = restored?.pose ?? (key == null ? null : pose);
      _coatChangedAt = _time;
      _coatAttempted = restored != null;
      _coat = restored?.coat;
    }
    if (key == null || _coat != null || _coatPending || _coatAttempted) return;
    if (!_canRenderCoat) return;
    _queueCoat();
  }

  bool _matchesCoat(_CoatKey cached, _CoatKey target, bool reuse) =>
      cached == target ||
      (reuse &&
          cached.style == target.style &&
          _withinCoatTolerance(cached, target));

  // Native workers and responsive WebGL can sample motion immediately.
  // The cooperative web rasterizer waits for a reusable pose.
  bool get _canRenderCoat {
    if (_still) return true;
    if (_ticker.muted || (kIsWeb && _liveCoatRunning)) return false;
    final age = _time - _coatChangedAt;
    return age >= .15 ||
        (!_liveCoatRunning &&
            (!kIsWeb || webFluffyCanAnimate || age >= .075) &&
            _time - _lastCoatStart >= _liveCoatInterval);
  }

  bool _withinCoatTolerance(_CoatKey cached, _CoatKey target) {
    final a = cached.view, b = target.view, style = target.style;
    final oldEyes = cached.eyes, newEyes = target.eyes;
    var eyeShift = 0.0;
    if (oldEyes != newEyes) {
      if (oldEyes == null ||
          newEyes == null ||
          oldEyes.arc != 0 ||
          oldEyes.slit != 0 ||
          newEyes.arc != 0 ||
          newEyes.slit != 0) return false;
      // Bound the capsule's contour displacement by its translation and
      // the full change in opening, which also covers its vertical offset.
      eyeShift = (oldEyes.gaze - newEyes.gaze).distance +
          math.max((oldEyes.left - newEyes.left).abs(),
              (oldEyes.right - newEyes.right).abs());
    }
    final volume = style.geometry.volume(style.depth);
    final rx = volume.bounds.width / 2;
    final ry = volume.bounds.height / 2;
    final rz = volume.maxDepth / 2;
    final ac = math.cos(a.yaw), bc = math.cos(b.yaw);
    final as = math.sin(a.yaw), bs = math.sin(b.yaw);
    final ap = math.sin(a.pitch), bp = math.sin(b.pitch);
    final dx = rx * (ac - bc).abs() + rz * (as - bs).abs();
    final dy = ry * (math.cos(a.pitch) - math.cos(b.pitch)).abs() +
        rx * (as * ap - bs * bp).abs() +
        rz * (ac * ap - bc * bp).abs();
    // Match the reference's 0.6 logical pixel displacement budget.
    return (Offset(dx, dy).distance + eyeShift) *
            style.pixelsPerUnit /
            _devicePixelRatio <
        .6;
  }

  void _queueCoat() {
    _coatPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final request = _coatKey;
      final pose = _coatPose;
      if (!mounted || request == null || pose == null) {
        _coatPending = false;
        return;
      }
      // Layout can move a live avatar out of view after the coat was queued.
      if (_coat != null ||
          _coatAttempted ||
          !_canRenderCoat ||
          (!_still && !_isNearViewport)) {
        _coatPending = false;
        return;
      }
      _coatAttempted = true;
      _lastCoatStart = _time;
      final holdsSlot = !_still && (kIsWeb || _time - _coatChangedAt < .15);
      if (holdsSlot) _liveCoatRunning = true;
      final style = request.style;
      final geometry = style.geometry;
      final rasterTime = Stopwatch()..start();
      final (coat, _, _) = await loadInRenderZone(() async {
        try {
          return await renderFluffyBody(geometry, geometry.volume(style.depth),
              pose, style.color, style.ink, style.pixelsPerUnit,
              isObsolete: () => !mounted || _coatKey?.style != style);
        } finally {
          if (holdsSlot) _liveCoatRunning = false;
        }
      });
      _coatPending = false;
      if (mounted && coat != null && _coatKey != request && _coat == null) {
        final frame = _frame.value;
        final reuse = _mayReuseCoat;
        final target = _desiredCoat(frame.pose, reuse);
        // A reversal may bring the current pose back into the completed
        // frame's tolerance after a different request replaced its key.
        if (target != null && _matchesCoat(request, target, reuse)) {
          _coatKey = request;
          _coatPose = pose;
          _coatAttempted = true;
        }
      }
      if (!mounted || _coatKey != request) {
        // A looping animation can revisit this view after the mesh has
        // missed its first paint window.
        if (mounted &&
            coat != null &&
            _previousCoat == null &&
            _coatKey?.style == request.style) {
          _previousCoat = (key: request, coat: coat, pose: pose);
        } else {
          coat?.image.dispose();
        }
        if (mounted) {
          _liveCoatInterval = kIsWeb && webFluffyCanAnimate ? 1 / 30 : .15;
          final displayed = _coat;
          _prepareCoat();
          if (_coat != displayed) _repaintMaterial();
          if (_coatPending) WidgetsBinding.instance.ensureVisualUpdate();
        }
        return;
      }
      if (_coat != null) {
        coat?.image.dispose();
        return;
      }
      // Leave time for other work between jobs. Use the last accepted
      // frame's turnaround so small coats can refresh sooner than large ones.
      if (kIsWeb) {
        _liveCoatInterval = webFluffyCanAnimate ? 1 / 30 : .15;
      } else {
        _liveCoatInterval = coat == null
            ? .15
            : (rasterTime.elapsedMicroseconds * .000002).clamp(.05, .25);
      }
      _coat = coat;
      _repaintMaterial();
    });
  }

  final _markImages = <Object, FluffyBodyImage>{};
  final _markImageDensity = <Object, double>{};
  final _markImageJobs = <Object, ({double density, Object token})>{};
  Color? _markImagePigment;
  int _markImageGeneration = 0;

  final _markSurfaces = <AvatarMarkOutlineKey, SurfaceRenderer?>{};
  final _markModels = <AvatarMarkOutlineKey, AvatarVolume?>{};
  final _markSurfaceRequests =
      <AvatarMarkOutlineKey, ({bool highQuality, Object token})>{};
  double _surfacePixelsPerUnit = 1;
  ({
    AvatarGeometry geometry,
    double depth,
    bool highQuality,
    bool fluffy
  })? _surfaceRequest;
  int _surfaceGeneration = 0;
  bool _surfaceRequested = false;
  bool _capsuleSurfaceRequested = false;
  FlutterView? _view;
  double _devicePixelRatio = 1;
  final _animator = AvatarAnimator();
  static double? _sharedClockOrigin;
  bool _reduce = false;
  double _time = 0;
  late final double _clockOrigin;
  double? _due;
  bool _highRefresh = false;
  Object? _lastEyes;
  Duration _lastTick = Duration.zero;
  bool _offscreen = false;
  bool _viewportCheckPending = false;
  _AvatarPointer? _pointer;
  Offset? _sampledPointerTarget;
  bool _pointerLayoutCheckPending = false;

  double get _depth => avatarRenderDepth(widget.depth);
  AvatarMaterial get _material => widget.renderer == AvatarRenderer.scene
      ? AvatarMaterial.flat
      : widget.material;
  AvatarCustomMaterial? get _customMaterial =>
      widget.renderer == AvatarRenderer.scene ? null : widget.customMaterial;

  AvatarBehavior get _targetState => widget.controller?.state ?? widget.state;
  AvatarMood get _targetMood => widget.controller?.mood ?? widget.mood;
  bool get _still => _reduce || widget.still;
  double get _hostTime =>
      SchedulerBinding.instance.currentSystemFrameTimeStamp.inMicroseconds /
      Duration.microsecondsPerSecond;
  // A stopped ticker only suspends drawing. Flutter's TickerMode can also
  // hold the sampled pose until it permits the ticker to run again.
  double get _poseTime =>
      _ticker.muted && !_still ? _time : _hostTime - _clockOrigin;
  Offset? get _lookAt =>
      widget.controller == null ? widget.lookAt : widget.controller!.lookAt;
  bool get _holdGaze => widget.controller?.holdGaze ?? widget.holdGaze;
  bool get _checkPointerLayout =>
      _still &&
      _pointer != null &&
      (_pointer!.position != null || _sampledPointerTarget != null) &&
      _lookAt == null &&
      !_holdGaze;

  @override
  void initState() {
    super.initState();
    final now = _hostTime;
    // Keep the shared timeline even when no avatars are currently mounted.
    _clockOrigin =
        _sharedClockOrigin = math.min(_sharedClockOrigin ?? now, now);
    _prepareFlatResolver();
    _ticker = createTicker(_tick);
    _frame = ValueNotifier(AvatarFrame(AvatarPose(), 0, true));
    _setDefinition();
    WidgetsBinding.instance.addObserver(this);
    widget.controller?.addListener(_refresh);
    if (kIsWeb) webFluffyContextEpoch.addListener(_restoreFluffyContext);
  }

  void _setDefinition() {
    _definition = validateTypedAvatar(widget.definition);
    final definition = _definition.value;
    if (definition == null) {
      _offscreen = false;
      _ticker.stop();
    } else {
      _geometry = AvatarGeometry(definition);
    }
  }

  void _restoreFluffyContext() {
    if (_material != AvatarMaterial.fluffy || _customMaterial != null) return;
    _clearMarkSurfaces();
    _refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = View.maybeOf(context);
    _view = view;
    _devicePixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ??
        view?.devicePixelRatio ??
        1;
    _syncPointer(view?.viewId);
    _updateMotionPreference();
    _refresh();
  }

  @override
  void didUpdateWidget(OpenBotAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_refresh);
      widget.controller?.addListener(_refresh);
    }
    if (oldWidget.customMaterial != widget.customMaterial ||
        oldWidget.renderer != widget.renderer) {
      _customMarkCache.clear();
    }
    final changedDefinition = oldWidget.definition != widget.definition;
    if (changedDefinition) _setDefinition();
    if (changedDefinition ||
        widget.followPointer != oldWidget.followPointer ||
        widget.still != oldWidget.still) {
      _syncPointer(View.maybeOf(context)?.viewId);
    }
    if (oldWidget.renderer != widget.renderer ||
        (!oldWidget.still && widget.still)) {
      _sceneLayerCache.clear();
    }
    if (oldWidget.renderer != widget.renderer ||
        oldWidget.still != widget.still) {
      _prepareFlatResolver();
    }
    _updateMotionPreference();
    _refresh();
  }

  bool get _usesFlatResolver =>
      widget.renderer == AvatarRenderer.canvas || widget.still;

  void _prepareFlatResolver() {
    if (!_usesFlatResolver || _flatResolver != null) return;
    FlatBodyResolver.load().then((resolver) {
      if (!mounted || resolver == null || _flatResolver != null) return;
      _flatResolver = resolver;
      if (_definition.ok) setState(() {});
    });
  }

  void _prepareSurface(double logicalSize) {
    final pixelsPerUnit = logicalSize / 100 * _devicePixelRatio;
    final resized = pixelsPerUnit != _surfacePixelsPerUnit;
    _surfacePixelsPerUnit = pixelsPerUnit;
    final request = _customMaterial == null && _material != AvatarMaterial.flat
        ? (
            geometry: _geometry,
            depth: _depth,
            highQuality: _material == AvatarMaterial.glass &&
                _depth > 0 &&
                pixelsPerUnit >= 1.4,
            fluffy: _material == AvatarMaterial.fluffy
          )
        : null;
    if (request == _surfaceRequest) {
      if (resized) {
        final frame = _frame.value;
        _prepareMarkSurfaces(frame.placedMarks ?? const [], frame.pose);
      }
      return;
    }
    _surfaceRequest = request;
    _surfaceGeneration++;
    _surfaceRequested = false;
    _capsuleSurfaceRequested = false;
    _clearMarkSurfaces();
    _surface?.dispose();
    _surface = null;
    _capsuleSurface?.dispose();
    _capsuleSurface = null;
    if (request == null) return;
    final frame = _frame.value;
    _prepareMarkSurfaces(frame.placedMarks ?? const [], frame.pose);
  }

  void _loadSurface({bool capsuleOnly = false}) {
    final request = _surfaceRequest;
    if (request == null) return;
    final separateCapsuleSurface = capsuleOnly && request.depth > 0;
    if (separateCapsuleSurface) {
      if (_surface != null || _capsuleSurfaceRequested) return;
      _capsuleSurfaceRequested = true;
    } else {
      if (_surfaceRequested) return;
      _surfaceRequested = true;
    }
    final generation = _surfaceGeneration;
    bool obsolete() => !mounted || generation != _surfaceGeneration;
    SurfaceRenderer.load(request.geometry.volume(request.depth),
            highQuality: !capsuleOnly && request.highQuality,
            fluffy: request.fluffy,
            capsuleOnly: capsuleOnly,
            isObsolete: obsolete)
        .then((renderer) {
      if (obsolete()) {
        renderer.dispose();
        return;
      }
      if (separateCapsuleSurface) {
        _capsuleSurface = renderer;
      } else {
        _surface = renderer;
      }
      if (_definition.ok) setState(() {});
    }, onError: (Object error, StackTrace stack) {
      // Backends without runtime effects keep the flat rendering.
    });
  }

  void _updateMotionPreference() {
    _reduce = widget.reducedMotion ??
        MediaQuery.maybeOf(context)?.disableAnimations ??
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures
            .disableAnimations;
  }

  @override
  void didChangeAccessibilityFeatures() {
    final previous = _reduce;
    _updateMotionPreference();
    if (_reduce != previous) _refresh();
  }

  void _refresh() {
    if (!_definition.ok) return;
    if (kIsWeb && _material != AvatarMaterial.flat) {
      // State and mood changes invalidate older textures. Continuous gaze
      // updates can keep displaying the last frame while the next uploads.
      final look = (_targetState, _targetMood);
      if (_browserMaterialLook != look) {
        _flatCanvasLive?.clear();
        _browserMaterialLook = look;
      }
    }
    _time = _poseTime;
    _due = null;
    _publish();
    if (_still) {
      _offscreen = false;
      if (_ticker.isActive) _ticker.stop();
    } else if (!_ticker.isActive && !_offscreen) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
    _watchPointerLayout();
  }

  void _tick(Duration elapsed) {
    final dt =
        (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond;
    _lastTick = elapsed;
    _time = _poseTime;
    if (dt > .001 && dt < .1) _highRefresh = dt < .0095;
    final due = _due;
    if (due != null && _time + .0015 < due) return;
    final render = context.findRenderObject();
    if (render is RenderBox && render.hasSize && !_nearViewport(render)) {
      _offscreen = true;
      _ticker.stop();
      _watchViewport();
      return;
    }
    final calm = _publish();
    final size = render is RenderBox && render.hasSize
        ? render.size.shortestSide
        : widget.size;
    final interval = (size > 0 && size < 128) || calm
        ? 1 / 30
        : _highRefresh
            ? 1 / 60
            : 0.0;
    final next = (due ?? _time) + interval;
    _due = interval == 0
        ? null
        : next > _time + .0015
            ? next
            : _time + interval;
  }

  void _watchViewport() {
    if (_viewportCheckPending) return;
    _viewportCheckPending = true;
    final scheduler = SchedulerBinding.instance;
    // Observe scroll and layout frames already requested by the host.
    scheduler.addPostFrameCallback((_) {
      _viewportCheckPending = false;
      if (!mounted || !_offscreen) return;
      if (!_isNearViewport) {
        _watchViewport();
        return;
      }
      _offscreen = false;
      _due = null;
      _lastTick = Duration.zero;
      _ticker.start();
    });
  }

  bool _nearViewport(RenderBox render) {
    final view = _view;
    if (view == null || !render.attached) return true;
    const margin = 100.0;
    var bounds = MatrixUtils.transformRect(
        render.getTransformTo(null), render.paintBounds);
    final viewBounds =
        (Offset.zero & (view.physicalSize / view.devicePixelRatio))
            .inflate(margin);
    if (bounds.isFinite && !viewBounds.overlaps(bounds)) return false;
    // Only the root view gets a margin. Scroll and other ancestor clips
    // still limit visibility to the part of the avatar that can be painted.
    RenderObject child = render;
    for (var parent = child.parent;
        parent != null && parent is! RenderView;
        parent = child.parent) {
      if (!parent.paintsChild(child)) return false;
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null && bounds.isFinite) {
        bounds = bounds.intersect(
            MatrixUtils.transformRect(parent.getTransformTo(null), clip));
        if (!viewBounds.overlaps(bounds) || bounds.isEmpty) return false;
      }
      child = parent;
    }
    return true;
  }

  bool _publish() {
    final current = _advance();
    final frame =
        AvatarFrame(current.pose, widget.still ? 0 : _poseTime, _still);
    final bounds = _geometry.volume(_depth).bounds;
    final marks = frame.layoutMarks(bounds, _geometry.seed);
    _prepareMarkSurfaces(marks, frame.pose);
    _frame.value =
        AvatarFrame(frame.pose, frame.time, frame.still, placedMarks: marks);
    _prepareCoat();
    final pose = current.pose;
    final calm = !current.moving &&
        _targetMood == AvatarMood.neutral &&
        const [AvatarState.idle, AvatarState.waiting, AvatarState.done]
            .contains(_targetState) &&
        pose.ribbons <= .01 &&
        pose.marks.isEmpty;
    if (widget.renderer == AvatarRenderer.scene) {
      _lastEyes = null;
      return calm;
    }
    final previousEyes = _lastEyes;
    _lastEyes = _geometry.liveEyeKey(pose);
    return calm && _lastEyes == previousEyes;
  }

  void _prepareMarkSurfaces(List<PlacedMarkPart> marks, AvatarPose pose) {
    final request = _surfaceRequest;
    final generation = _surfaceGeneration;
    if (request == null ||
        _customMaterial != null ||
        _material == AvatarMaterial.flat ||
        request.geometry != _geometry ||
        request.depth != _depth ||
        request.fluffy != (_material == AvatarMaterial.fluffy)) {
      return;
    }
    final showBody =
        request.depth > 0 && AvatarPainter.scaleForBody(pose) > .001;
    if (showBody) _loadSurface();
    // Hidden bodies do not need a distance atlas. The capsule shader uses
    // an analytic shape and can bind the empty atlas until the body returns.
    if (!showBody &&
        marks.any((entry) {
          final capsule = entry.part.capsule;
          return capsule != null &&
              capsule.isFinite &&
              !capsule.isEmpty &&
              (!request.fluffy || capsule.height / capsule.width > 32);
        })) {
      _loadSurface(capsuleOnly: true);
    }
    if (request.fluffy) {
      _prepareFluffyMarks(marks);
      return;
    }
    final active = <AvatarMarkOutlineKey>{
      for (final entry in marks)
        if (entry.part.outlineKey case final key?) key,
    };
    _markSurfaceRequests.removeWhere((key, _) {
      if (active.contains(key)) return false;
      if (_markSurfaces[key] == null) _markModels.remove(key);
      return true;
    });
    for (final entry in marks) {
      final key = entry.part.outlineKey;
      final outline = entry.part.outline;
      if (key == null || outline == null) {
        continue;
      }
      final volume = _markModels.putIfAbsent(key,
          () => AvatarVolume.forMark(outline, svg: key.svg, box: key.bounds));
      if (volume == null) continue;
      final pixelsPerUnit = _surfacePixelsPerUnit;
      final highQuality = pixelsPerUnit.isFinite &&
          pixelsPerUnit > 0 &&
          SurfaceRenderer.markHighQuality(volume, pixelsPerUnit);
      if (_markSurfaceRequests[key]?.highQuality == highQuality) continue;
      final markRequest = (highQuality: highQuality, token: Object());
      _markSurfaceRequests[key] = markRequest;
      if (_markSurfaces[key]?.highQuality == highQuality) continue;
      bool obsolete() =>
          !mounted ||
          generation != _surfaceGeneration ||
          !identical(_markModels[key], volume) ||
          _markSurfaceRequests[key] != markRequest;
      SurfaceRenderer.load(volume,
              highQuality: highQuality, isObsolete: obsolete)
          .then((renderer) {
        if (obsolete()) {
          renderer.dispose();
          return;
        }
        _markSurfaces[key]?.dispose();
        _markSurfaces[key] = renderer;
        _repaintMaterial();
      }, onError: (Object error, StackTrace stack) {
        // The Canvas outline remains available while the shader is unavailable.
      });
    }
    for (final key in _inactiveMarkOverflow(_markModels.keys, active)) {
      _markModels.remove(key);
      _markSurfaceRequests.remove(key);
      _markSurfaces.remove(key)?.dispose();
    }
  }

  void _prepareFluffyMarks(List<PlacedMarkPart> marks) {
    // AvatarPainter applies opacity when it composites each cached image.
    final color = widget.color.withValues(alpha: 1);
    if (_markImagePigment != color) {
      _clearMarkSurfaces();
      _markImagePigment = color;
    }
    final active = <Object>{
      for (final entry in marks)
        if (entry.part.capsule ?? entry.part.outlineKey case final Object key)
          key,
    };
    _markImageJobs.removeWhere((key, _) {
      if (active.contains(key)) return false;
      if (!_markImageDensity.containsKey(key)) _markModels.remove(key);
      return true;
    });
    final generation = _markImageGeneration;
    for (final entry in marks) {
      final part = entry.part;
      final pixelsPerUnit = _surfacePixelsPerUnit;
      final key = part.capsule ?? part.outlineKey;
      if (key == null || !pixelsPerUnit.isFinite || pixelsPerUnit <= 0)
        continue;
      final double density;
      final Future<FluffyBodyImage> Function(bool Function()) render;
      if (key is Rect &&
          !key.isEmpty &&
          key.isFinite &&
          key.height / key.width <= 32) {
        density = SurfaceRenderer.capsuleDensity(key, pixelsPerUnit);
        render = (obsolete) => renderFluffyCapsule(key, color, pixelsPerUnit,
            isObsolete: obsolete);
      } else if (key is AvatarMarkOutlineKey && part.outline != null) {
        final outline = part.outline!;
        final volume = _markModels.putIfAbsent(key,
            () => AvatarVolume.forMark(outline, svg: key.svg, box: key.bounds));
        // Outlines the material cannot model keep their flat fallback.
        if (volume == null) continue;
        density = SurfaceRenderer.outlineDensity(volume, pixelsPerUnit);
        render = (obsolete) => renderFluffyMark(volume, color, pixelsPerUnit,
            isObsolete: obsolete);
      } else {
        continue;
      }
      if (density == _markImageDensity[key]) {
        _markImageJobs.remove(key);
        continue;
      }
      if (_markImageJobs[key]?.density == density) continue;

      final job = (density: density, token: Object());
      _markImageJobs[key] = job;
      bool obsolete() =>
          !mounted ||
          generation != _markImageGeneration ||
          _markImageJobs[key] != job;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (obsolete()) return;
        FluffyBodyImage? mark;
        SurfaceRenderer? fallback;
        try {
          mark = await render(obsolete);
        } on Exception {
          if (obsolete()) return;
          final volume = _markModels[key];
          if (volume != null) {
            try {
              fallback = await SurfaceRenderer.load(volume,
                  highQuality:
                      SurfaceRenderer.markHighQuality(volume, pixelsPerUnit),
                  fluffy: true);
            } on Exception {
              // The outline can still be painted directly on the canvas.
            }
          }
        }
        if (obsolete()) {
          mark?.image.dispose();
          fallback?.dispose();
          return;
        }
        _markImageJobs.remove(key);
        _markImageDensity[key] = density;
        if (mark != null) {
          _markImages.remove(key)?.image.dispose();
          _markImages[key] = mark;
          _markSurfaces.remove(key)?.dispose();
        } else if (fallback != null &&
            key is AvatarMarkOutlineKey &&
            _markImages[key] == null) {
          _markSurfaces.remove(key)?.dispose();
          _markSurfaces[key] = fallback;
        } else {
          fallback?.dispose();
          if (key is Rect) _loadSurface(capsuleOnly: true);
          return;
        }
        final value = _frame.value;
        _repaintMaterial();
        _prepareFluffyMarks(value.placedMarks ?? const []);
      });
    }
    final cached = <Object>{..._markImageDensity.keys, ..._markModels.keys};
    for (final key in _inactiveMarkOverflow(cached, active)) {
      _markImageDensity.remove(key);
      _markModels.remove(key);
      _markImages.remove(key)?.image.dispose();
      _markSurfaces.remove(key)?.dispose();
    }
  }

  // Keep visible shapes even when a mark needs more than the warm cache.
  static List<T> _inactiveMarkOverflow<T>(Iterable<T> keys, Set<T> active) {
    final excess = keys.length - 12;
    if (excess <= 0) return [];
    return keys.where((key) => !active.contains(key)).take(excess).toList();
  }

  void _repaintMaterial() {
    final frame = _frame.value;
    _frame.value = AvatarFrame(frame.pose, frame.time, frame.still,
        placedMarks: frame.placedMarks);
  }

  void _clearMarkImages() {
    _markImageGeneration++;
    for (final mark in _markImages.values) {
      mark.image.dispose();
    }
    _markImages.clear();
    _markImageDensity.clear();
    _markImageJobs.clear();
  }

  void _clearMarkSurfaces() {
    _clearMarkImages();
    for (final renderer in _markSurfaces.values) {
      renderer?.dispose();
    }
    _markSurfaces.clear();
    _markModels.clear();
    _markSurfaceRequests.clear();
  }

  ({AvatarPose pose, bool moving}) _advance() {
    final lookAt = _lookAt;
    final state = _targetState;
    final mood = _targetMood;
    final view = widget.controller?.view ?? widget.view;
    if (widget.still) {
      // A snapshot does not advance the live state, transition, or gaze.
      _sampledPointerTarget = null;
      return (
        pose: computeAvatarPose(
          avatarId: widget.definition.id,
          state: state,
          mood: mood,
          lookAt: lookAt,
          reducedMotion: true,
          view: view,
        ),
        moving: false
      );
    }

    final hold = _holdGaze;
    _sampledPointerTarget = lookAt == null && !hold ? _pointerTarget() : null;
    final step = _animator.step(
      // Transitions and state age use the host clock, even when the
      // animation ticker is parked or motion is reduced.
      now: _hostTime,
      state: state,
      mood: mood,
      target: lookAt ?? _sampledPointerTarget,
      holdGaze: hold,
      reducedMotion: _reduce,
    );
    return (
      pose: step.poseAt(
          avatarId: widget.definition.id, time: _poseTime, view: view),
      moving: step.moving
    );
  }

  void _watchPointerLayout() {
    if (!_checkPointerLayout || _pointerLayoutCheckPending) return;
    _pointerLayoutCheckPending = true;
    // Observe frames driven by the host while the avatar's ticker is parked.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _pointerLayoutCheckPending = false;
      if (!mounted || !_checkPointerLayout) return;
      if (_isNearViewport && _sampledPointerTarget != _pointerTarget()) {
        _refresh();
      } else {
        _watchPointerLayout();
      }
    });
  }

  void _syncPointer(int? viewId) {
    final target =
        _definition.ok && widget.followPointer && !widget.still ? viewId : null;
    if (_pointer?.viewId == target) return;
    _pointer?.detach(_pointerChanged);
    _pointer =
        target == null ? null : _AvatarPointer.attach(target, _pointerChanged);
  }

  void _pointerChanged() {
    if (!_still || _lookAt != null || _holdGaze) return;
    if (_isNearViewport) {
      _refresh();
    } else {
      _watchPointerLayout();
    }
  }

  bool get _isNearViewport {
    final render = context.findRenderObject();
    return render is! RenderBox || !render.hasSize || _nearViewport(render);
  }

  Offset? _pointerTarget() {
    final position = _pointer?.position;
    if (position == null) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !_nearViewport(box)) return null;
    final side = box.size.shortestSide;
    final eyes = widget.definition.eyes;
    final bounds = Rect.fromLTWH(
        (box.size.width - side) / 2, (box.size.height - side) / 2, side, side);
    final viewport =
        MatrixUtils.transformRect(box.getTransformTo(null), bounds);
    if (!viewport.isFinite || viewport.isEmpty) return null;
    double origin(double coordinate) =>
        coordinate.isFinite ? (coordinate / 100).clamp(0.0, 1.0) : .5;
    return avatarPointerGaze(position, viewport,
        origin: Offset(origin(eyes.x), origin(eyes.y)));
  }

  bool get _useBrowserCanvas =>
      kIsWeb &&
      (widget.still
          ? _material == AvatarMaterial.flat
          : widget.renderer == AvatarRenderer.canvas) &&
      _customMaterial == null;

  @override
  Widget build(BuildContext context) {
    final definition = _definition.value ??
        (throw FormatException(_definition.errors.join('\n')));
    final result = SizedBox.square(
      dimension: widget.size,
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            _prepareSurface(constraints.biggest.shortestSide);
            _prepareCoat();
            final browserCanvas =
                _useBrowserCanvas && constraints.biggest.isFinite;
            if (!browserCanvas) _flatCanvasLive?.clear();
            final browserRibbons = kIsWeb &&
                widget.renderer == AvatarRenderer.canvas &&
                !widget.still &&
                _material != AvatarMaterial.flat &&
                _customMaterial == null &&
                constraints.biggest.isFinite;
            if (!browserRibbons) _ribbonCanvasLive?.clear();
            return CustomPaint(
              painter: AvatarPainter(
                geometry: _geometry,
                frame: _frame,
                color: widget.color,
                eyeColor: widget.eyeColor,
                depth: _depth,
                material: _material,
                renderer: widget.renderer,
                flatThumbnail: widget.still &&
                    _material == AvatarMaterial.flat &&
                    _customMaterial == null,
                sceneLayerCache: _sceneLayerCache,
                customMaterial: _customMaterial,
                customMarkCache: _customMarkCache,
                flatResolver: _usesFlatResolver ? _flatResolver : null,
                flatBitmapCache: _flatBitmapCache,
                flatCanvasLive: browserCanvas ? _flatCanvasLive : null,
                ribbonCanvasLive: browserRibbons ? _ribbonCanvasLive : null,
                retainLiveView: widget.renderer == AvatarRenderer.canvas,
                surface: _surface,
                capsuleSurface: _capsuleSurface,
                liveBodyImage: _customMaterial == null &&
                        _material == AvatarMaterial.fluffy
                    ? () => _displayedCoat?.coat
                    : null,
                liveBodyPose: !kIsWeb && _material == AvatarMaterial.fluffy
                    ? () => _displayedCoat?.pose
                    : null,
                fittedCoatBitmap: !kIsWeb && _material == AvatarMaterial.fluffy
                    ? _fittedCoatBitmap
                    : null,
                liveCoatPending:
                    browserCanvas && _material == AvatarMaterial.fluffy
                        ? () => _coatPending
                        : null,
                markSurfaces: _markSurfaces,
                markImages: _markImages,
                devicePixelRatio: _devicePixelRatio,
              ),
            );
          },
        ),
      ),
    );
    final label = widget.label ?? definition.name;
    return label.isEmpty
        ? result
        : Semantics(
            image: true,
            label: label,
            textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
            child: result,
          );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (kIsWeb) webFluffyContextEpoch.removeListener(_restoreFluffyContext);
    widget.controller?.removeListener(_refresh);
    _pointer?.detach(_pointerChanged);
    _surfaceRequest = null;
    _surfaceGeneration++;
    _clearMarkSurfaces();
    _customMarkCache.clear();
    _flatBitmapCache.clear();
    _fittedCoatBitmap.clear();
    _flatCanvasLive?.dispose();
    _ribbonCanvasLive?.dispose();
    _sceneLayerCache.clear();
    _surface?.dispose();
    _capsuleSurface?.dispose();
    _coat?.image.dispose();
    _previousCoat?.coat.image.dispose();
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }
}

/// Tracks the last pointer position while at least one avatar follows a view.
class _AvatarPointer with WidgetsBindingObserver {
  _AvatarPointer(this.viewId) {
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_handlePointer);
  }

  static final _views = <int, _AvatarPointer>{};
  final int viewId;
  final _listeners = <VoidCallback>{};
  Offset? position;

  static _AvatarPointer attach(int viewId, VoidCallback listener) {
    final pointer = _views.putIfAbsent(viewId, () => _AvatarPointer(viewId));
    pointer._listeners.add(listener);
    return pointer;
  }

  void detach(VoidCallback listener) {
    _listeners.remove(listener);
    if (_listeners.isNotEmpty) return;
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_handlePointer);
    _views.remove(viewId);
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.viewId == viewId && event.state == ViewFocusState.unfocused) {
      _update(null);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _update(null);
  }

  void _handlePointer(PointerEvent event) {
    if (event.viewId != viewId) return;
    if (event is PointerHoverEvent ||
        event is PointerMoveEvent ||
        event is PointerDownEvent) {
      _update(event.position);
    } else if (event is PointerRemovedEvent ||
        ((event is PointerCancelEvent || event is PointerUpEvent) &&
            event.kind != PointerDeviceKind.mouse)) {
      _update(null);
    }
  }

  void _update(Offset? next) {
    if (position == next) return;
    position = next;
    for (final listener in _listeners.toList()) {
      if (_listeners.contains(listener)) listener();
    }
  }
}
