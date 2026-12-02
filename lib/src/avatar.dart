import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'definition.dart';
import 'surface_renderer.dart';
import 'marks.dart';
import 'volume.dart';
import 'motion.dart';
import 'painter.dart';

export 'painter.dart' show AvatarMaterial;

/// Yaw and pitch offsets in radians, applied over the animated pose.
typedef AvatarView = ({double yaw, double pitch});

/// Owns the live behavior, mood and gaze of one or more avatar widgets.
/// The caller owns its lifecycle and should call [dispose].
class AvatarController extends ChangeNotifier {
  AvatarController({
    AvatarBehavior state = AvatarState.idle,
    AvatarMood mood = AvatarMood.neutral,
    Offset? lookAt,
    bool holdGaze = false,
    AvatarView view = (yaw: 0, pitch: 0),
  })  : _state = state,
        _mood = mood,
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
  void update(
      {AvatarBehavior? state,
      AvatarMood? mood,
      Offset? lookAt,
      bool clearLookAt = false,
      bool? holdGaze,
      AvatarView? view}) {
    final nextState = state ?? _state;
    final nextMood = mood ?? _mood;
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
class OpenBotAvatar extends StatefulWidget {
  const OpenBotAvatar({
    super.key,
    required this.definition,
    this.controller,
    this.color = const Color(0xffff6a1a),
    this.eyeColor = const Color(0xff151515),
    this.state = AvatarState.idle,
    this.mood = AvatarMood.neutral,
    this.material = AvatarMaterial.flat,
    this.size = 100,
    this.depth = 6,
    this.followPointer = false,
    this.still = false,
    this.reducedMotion,
    this.label,
  })  : assert(size >= 0 && size < double.infinity),
        assert(depth >= 0 && depth <= 14);

  final AvatarDefinition definition;
  final AvatarController? controller;
  final Color color, eyeColor;
  final AvatarBehavior state;
  final AvatarMood mood;
  final AvatarMaterial material;
  final double size, depth;

  /// Follows mouse or touch input in the same Flutter view. A controller target wins.
  final bool followPointer;

  /// Paints a fixed pose. Controller changes still update it.
  final bool still;

  /// Null follows the platform preference from the nearest [MediaQuery].
  final bool? reducedMotion;

  /// Null uses the definition name. An empty string makes it decorative.
  final String? label;

  @override
  State<OpenBotAvatar> createState() => _OpenBotAvatarState();
}

class _OpenBotAvatarState extends State<OpenBotAvatar>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final ValueNotifier<AvatarFrame> _frame;
  late AvatarGeometry _geometry;
  SurfaceRenderer? _surface;
  final _markSurfaces = <String, SurfaceRenderer?>{};
  ({
    AvatarGeometry geometry,
    double depth,
    bool highQuality,
    bool fluffy
  })? _surfaceRequest;
  double _devicePixelRatio = 1;
  late AvatarBehavior _state;
  late AvatarMood _mood;
  bool _reduce = false;
  double _time = 0, _began = 0, _changed = 0, _attention = 0;
  AvatarPose Function(double)? _before;
  int _blendDepth = 0;
  Duration _lastTick = Duration.zero;
  Offset? _pointerPosition;
  int? _viewId;
  int? _pointerDevice;
  Offset _gaze = Offset.zero;

  AvatarBehavior get _targetState => widget.controller?.state ?? widget.state;
  AvatarMood get _targetMood => widget.controller?.mood ?? widget.mood;
  bool get _still => _reduce || widget.still;
  static const _transition = .42;

  @override
  void initState() {
    super.initState();
    _geometry = AvatarGeometry(widget.definition);
    _state = _targetState;
    _mood = _targetMood;
    final age = _state.startAge;
    _began = age.isFinite ? -math.max(0.0, age) : 0;
    _ticker = createTicker(_tick);
    _frame = ValueNotifier(AvatarFrame(_pose(), 0, widget.still));
    widget.controller?.addListener(_refresh);
    if (widget.followPointer) _startFollowingPointer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = View.maybeOf(context);
    final viewId = view?.viewId;
    _devicePixelRatio = view?.devicePixelRatio ?? 1;
    _prepareSurface();
    if (viewId != _viewId) _pointerPosition = null;
    _viewId = viewId;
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
    if (oldWidget.definition != widget.definition)
      _geometry = AvatarGeometry(widget.definition);
    if (widget.followPointer != oldWidget.followPointer) {
      if (widget.followPointer) {
        _startFollowingPointer();
      } else {
        _stopFollowingPointer();
      }
    }
    _prepareSurface();
    _updateMotionPreference();
    _refresh();
  }

  void _prepareSurface() {
    final request = widget.material != AvatarMaterial.flat && widget.depth > 0
        ? (
            geometry: _geometry,
            depth: widget.depth,
            highQuality: widget.size * _devicePixelRatio >= 140,
            fluffy: widget.material == AvatarMaterial.fluffy
          )
        : null;
    if (request == _surfaceRequest) return;
    _surfaceRequest = request;
    _clearMarkSurfaces();
    _surface?.dispose();
    _surface = null;
    if (request == null) return;
    SurfaceRenderer.load(request.geometry.volume(request.depth),
            highQuality: request.highQuality, fluffy: request.fluffy)
        .then((renderer) {
      if (!mounted || !identical(_surfaceRequest, request)) {
        renderer.dispose();
        return;
      }
      setState(() => _surface = renderer);
    }, onError: (Object error, StackTrace stack) {
      // Backends without runtime effects keep the flat rendering.
    });
  }

  void _updateMotionPreference() {
    _reduce = widget.reducedMotion ??
        (MediaQuery.maybeOf(context)?.disableAnimations ?? false);
  }

  void _refresh() {
    final next = _targetState;
    final mood = _targetMood;
    if (next.id != _state.id || mood != _mood) {
      final previousState = _state;
      final previousMood = _mood;
      final snapshot = _blendDepth >= 4 ? _pose() : null;
      final previousBlend = snapshot == null ? _before : null;
      final began = _began;
      _blendDepth = previousBlend == null ? 1 : _blendDepth + 1;
      final progress = smooth((_time - _changed) / _transition);
      final age = _time - _began;
      final sameState = next.id == _state.id;
      _before = _still
          ? null
          : (t) {
              if (snapshot != null) return snapshot;
              final previous = _look(
                  previousState, previousMood, t, sameState ? t - began : age);
              return previousBlend == null
                  ? previous
                  : AvatarPose.blend(previousBlend(t), previous, progress);
            };
      _changed = _time;
      if (!sameState) _began = _time;
    }
    _state = next;
    _mood = mood;
    _advanceGaze(0);
    _publish();
    if (_still && _ticker.isActive) {
      _ticker.stop();
    } else if (!_still && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt =
        (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond;
    _lastTick = elapsed;
    _time += dt;
    _advanceGaze(dt);
    if (_time >= _changed + _transition) {
      _before = null;
      _blendDepth = 0;
    }
    _publish();
  }

  void _publish() {
    final frame = AvatarFrame(_pose(), _time, _still);
    final bounds = _geometry.volume(widget.depth).bounds;
    final marks = frame.layoutMarks(bounds, _geometry.seed);
    _prepareMarkSurfaces(marks);
    _frame.value =
        AvatarFrame(frame.pose, frame.time, frame.still, placedMarks: marks);
  }

  void _prepareMarkSurfaces(List<PlacedMarkPart> marks) {
    final request = _surfaceRequest;
    if (request == null) return;
    final active = <String>{
      for (final entry in marks)
        if (entry.part.svg case final path?) path,
    };
    for (final entry in marks) {
      final svg = entry.part.svg;
      final outline = entry.part.outline;
      if (svg == null ||
          outline == null ||
          outline.getBounds().isEmpty ||
          _markSurfaces.containsKey(svg)) continue;
      if (_markSurfaces.length >= 12) {
        final evicted = _markSurfaces.keys
            .where((key) => !active.contains(key))
            .firstOrNull;
        if (evicted == null) continue;
        _markSurfaces.remove(evicted)?.dispose();
      }
      _markSurfaces[svg] = null;
      final volume = AvatarVolume(outline,
          const AvatarEyes(x: 0, y: 0, spacing: 0, scale: 0), request.depth);
      SurfaceRenderer.load(volume,
              highQuality: request.highQuality, fluffy: request.fluffy)
          .then((renderer) {
        if (!mounted ||
            !identical(_surfaceRequest, request) ||
            !_markSurfaces.containsKey(svg) ||
            _markSurfaces[svg] != null) {
          renderer.dispose();
          return;
        }
        _markSurfaces[svg] = renderer;
        _frame.value = AvatarFrame(
            _frame.value.pose, _frame.value.time, _frame.value.still,
            placedMarks: _frame.value.placedMarks);
      }, onError: (Object error, StackTrace stack) {
        // The Canvas outline remains available while the shader is unavailable.
      });
    }
  }

  void _clearMarkSurfaces() {
    for (final renderer in _markSurfaces.values) {
      renderer?.dispose();
    }
    _markSurfaces.clear();
  }

  void _advanceGaze(double dt) {
    final controller = widget.controller;
    if (controller?.holdGaze ?? false) return;
    final raw = controller?.lookAt ?? _pointerTarget();
    final target = raw != null && raw.isFinite
        ? Offset(raw.dx.clamp(-1.0, 1.0), raw.dy.clamp(-1.0, 1.0))
        : null;
    final wanted = target ?? Offset.zero;
    double ease(double tau) =>
        _still ? 1 : 1 - math.exp(-math.min(dt, .1) / tau);
    _gaze = Offset.lerp(_gaze, wanted, ease(target == null ? .3 : .12))!;
    _attention += ((target == null ? 0 : 1) - _attention) * ease(.3);
    if ((_gaze - wanted).distance < .002) _gaze = wanted;
    if (target == null && _attention < .002) _attention = 0;
    if (target != null && _attention > .998) _attention = 1;
  }

  AvatarPose _look(
      AvatarBehavior state, AvatarMood mood, double time, double age) {
    final weight = smooth(_attention);
    final pose = state.pose(AvatarStateContext(
        seed: _geometry.seed,
        time: time,
        stateAge: math.max(0.0, age),
        mood: mood,
        reducedMotion: _still,
        sway: 1 - .7 * weight));
    final share = _still ? 1.0 : .7;
    pose.gaze =
        Offset.lerp(pose.gaze, _gaze * share, weight * (1 - unit(pose.arc)))!;
    if (!_still) {
      pose.yaw += weight * (_gaze.dx * .32 + .3);
      pose.pitch += weight * (-_gaze.dy * .18 - .1);
    }
    final view = widget.controller?.view;
    if (view != null && view.yaw.isFinite && view.pitch.isFinite) {
      pose.yaw += view.yaw;
      pose.pitch += view.pitch;
    }
    return pose;
  }

  AvatarPose _pose() {
    final current = _look(_state, _mood, _time, _time - _began);
    final before = _before;
    return before == null || _still
        ? current
        : AvatarPose.blend(
            before(_time), current, smooth((_time - _changed) / _transition));
  }

  void _startFollowingPointer() {
    GestureBinding.instance.pointerRouter.addGlobalRoute(_handlePointer);
  }

  void _stopFollowingPointer() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_handlePointer);
    _pointerPosition = null;
    _pointerDevice = null;
  }

  void _handlePointer(PointerEvent event) {
    if (event.viewId != _viewId) return;
    if (event is PointerHoverEvent ||
        event is PointerMoveEvent ||
        event is PointerDownEvent) {
      _pointerPosition = event.position;
      _pointerDevice = event.device;
    } else if (event.device == _pointerDevice &&
        (event is PointerRemovedEvent ||
            event is PointerCancelEvent ||
            (event is PointerUpEvent &&
                event.kind != PointerDeviceKind.mouse))) {
      _pointerPosition = null;
      _pointerDevice = null;
    } else {
      return;
    }
    if (_still) _refresh();
  }

  Offset? _pointerTarget() {
    final position = _pointerPosition;
    if (position == null) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final side = box.size.shortestSide;
    final eyes = widget.definition.eyes;
    final origin = Offset((box.size.width - side) / 2 + side * eyes.x / 100,
        (box.size.height - side) / 2 + side * eyes.y / 100);
    final delta = (box.globalToLocal(position) - origin) / math.max(160, side);
    final length = delta.distance;
    if (!length.isFinite || length < 1e-9) return Offset.zero;
    final e = math.exp(-2 * length);
    return delta * ((1 - e) / ((1 + e) * length));
  }

  @override
  Widget build(BuildContext context) {
    final result = SizedBox.square(
      dimension: widget.size,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: AvatarPainter(
              geometry: _geometry,
              frame: _frame,
              color: widget.color,
              eyeColor: widget.eyeColor,
              depth: widget.depth,
              material: widget.material,
              surface: _surface,
              markSurfaces: _markSurfaces,
              devicePixelRatio: _devicePixelRatio),
        ),
      ),
    );
    final label = widget.label ?? widget.definition.name;
    return label.isEmpty
        ? result
        : Semantics(image: true, label: label, child: result);
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_refresh);
    if (widget.followPointer) _stopFollowingPointer();
    _surfaceRequest = null;
    _clearMarkSurfaces();
    _surface?.dispose();
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }
}
