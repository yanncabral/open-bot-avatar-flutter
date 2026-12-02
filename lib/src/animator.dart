import 'dart:math' as math;
import 'dart:ui';

import 'follow.dart';
import 'motion.dart';

/// A frame of state, gaze and transition timing. Evaluate it at an animation
/// time with [poseAt], independently of the clock used to ease transitions.
class AvatarAnimationStep {
  AvatarAnimationStep._(
    this._look,
    this.gaze,
    this.gazeWeight,
    this.moving,
    this._reduced,
  );

  final _Look _look;
  final bool _reduced;

  final Offset? gaze;
  final double gazeWeight;
  final bool moving;

  AvatarBehavior get state => _look.state;
  AvatarMood get mood => _look.mood;
  bool get reducedMotion => _reduced;
  double get stateAge => _look.age;
  double get transition => _look.blend?.progress ?? 1;

  /// The outgoing transition history for deterministic rendering or export.
  late final AvatarMotionBlend? motionBlend = _snapshot(_look.blend);

  static AvatarMotionBlend? _snapshot(_Blend? blend) {
    if (blend == null) return null;
    final before = blend.from;
    return AvatarMotionBlend(
      state: before.state,
      mood: before.mood,
      stateAge: before.age,
      progress: blend.progress,
      previous: _snapshot(before.blend),
    );
  }

  AvatarPose poseAt(
          {required String avatarId, double time = 0, AvatarView? view}) =>
      computeAvatarPose(
        avatarId: avatarId,
        state: state,
        mood: mood,
        time: time,
        stateAge: stateAge,
        motionBlend: motionBlend,
        lookAt: gaze,
        gazeWeight: gazeWeight,
        reducedMotion: reducedMotion,
        view: view,
      );
}

/// Maintains gaze and state transitions for one avatar. Use a monotonic
/// [step] clock in seconds. OpenBotAvatar manages one for each widget.
class AvatarAnimator {
  static const _duration = .42;
  double? _time;
  double _began = 0, _changed = 0;
  AvatarFollowState _follow = avatarFollowRest;
  AvatarBehavior? _state;
  AvatarMood _mood = AvatarMood.neutral;
  _Look? _before;

  AvatarAnimationStep step({
    required double now,
    AvatarBehavior state = AvatarState.idle,
    AvatarMood mood = AvatarMood.neutral,
    Offset? target,
    bool holdGaze = false,
    bool reducedMotion = false,
  }) {
    final previousTime = _time;
    final clock =
        now.isFinite ? math.max(previousTime ?? now, now) : previousTime ?? 0.0;
    _time = clock;

    var following = false;
    if (!holdGaze) {
      final next = stepAvatarFollow(
          _follow, target, clock - (previousTime ?? clock),
          reducedMotion: reducedMotion);
      following = next.moving;
      _follow = next.state;
    }

    final old = _state;
    if (old == null) {
      final age = state.startAge;
      _began = clock - (age.isFinite ? math.max(0.0, age) : 0.0);
      _changed = clock;
    } else if (state.id != old.id || mood != _mood) {
      final same = state.id == old.id;
      final snapshot =
          _Look(same ? state : old, _mood, clock - _began, _blendAt(clock));
      _before = reducedMotion ? null : _settle(snapshot);
      _changed = clock;
      if (!same) _began = clock;
    }
    _state = state;
    _mood = mood;

    final blend = reducedMotion ? null : _blendAt(clock);
    if (blend == null) _before = null;
    final gaze = avatarFollowGaze(_follow);
    return AvatarAnimationStep._(
      _Look(state, mood, clock - _began, blend),
      gaze?.target,
      gaze?.weight ?? 0,
      following || blend != null,
      reducedMotion,
    );
  }

  _Blend? _blendAt(double clock) {
    final before = _before;
    final progress = smooth((clock - _changed) / _duration);
    return before == null || progress >= 1
        ? null
        : (from: before, progress: progress);
  }

  static _Look _settle(_Look look, [double share = 1, int depth = 0]) {
    final blend = look.blend;
    if (blend == null) return look;
    final remaining = share * (1 - blend.progress);
    return _Look(
        look.state,
        look.mood,
        look.age,
        remaining < .02 || depth >= 3
            ? null
            : (
                from: _settle(blend.from, remaining, depth + 1),
                progress: blend.progress
              ));
  }

  /// Clears gaze and transition history before beginning another animation.
  void reset() {
    _time = null;
    _state = null;
    _before = null;
    _follow = avatarFollowRest;
  }
}

typedef _Blend = ({_Look from, double progress});

class _Look {
  const _Look(this.state, this.mood, this.age, this.blend);
  final AvatarBehavior state;
  final AvatarMood mood;
  final double age;
  final _Blend? blend;
}
