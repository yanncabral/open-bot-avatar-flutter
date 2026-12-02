import 'dart:math' as math;
import 'dart:ui';

import 'motion.dart';

/// A frame of state, gaze and transition timing. Evaluate it at an animation
/// time with [poseAt], independently of the clock used to ease transitions.
class AvatarAnimationStep {
  const AvatarAnimationStep._(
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

  double get stateAge => _look.age;
  double get transition => _look.blend?.progress ?? 1;

  AvatarPose poseAt(
      {required String avatarId, double time = 0, AvatarView? view}) {
    AvatarPose evaluate(_Look look, double age) {
      final pose = computeAvatarPose(
        avatarId: avatarId,
        state: look.state,
        mood: look.mood,
        time: time,
        stateAge: age,
        lookAt: gaze,
        gazeWeight: gazeWeight,
        reducedMotion: _reduced,
        view: view,
      );
      final blend = look.blend;
      if (blend == null) return pose;
      final before = blend.from;
      final previousAge = before.state.id == look.state.id ? age : before.age;
      return AvatarPose.blend(
          evaluate(before, previousAge), pose, blend.progress);
    }

    return evaluate(_look, _look.age);
  }
}

/// Maintains gaze and state transitions for one avatar. Use a monotonic
/// [step] clock in seconds. OpenBotAvatar manages one for each widget.
class AvatarAnimator {
  static const _duration = .42;
  double? _time;
  double _began = 0, _changed = 0, _attention = 0;
  Offset _gaze = Offset.zero;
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
      final valid = target != null && target.isFinite;
      final wanted = valid
          ? Offset(target.dx.clamp(-1.0, 1.0), target.dy.clamp(-1.0, 1.0))
          : Offset.zero;
      final goal = valid ? 1.0 : 0.0;
      final dt = (clock - (previousTime ?? clock)).clamp(0.0, .1);
      double ease(double tau) => reducedMotion ? 1 : 1 - math.exp(-dt / tau);
      final next = Offset.lerp(_gaze, wanted, ease(valid ? .12 : .3))!;
      final attention = _attention + (goal - _attention) * ease(.3);
      following = (wanted.dx - next.dx).abs() > .002 ||
          (wanted.dy - next.dy).abs() > .002 ||
          (goal - attention).abs() > .002;
      _gaze = following ? next : wanted;
      _attention = following ? attention : goal;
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
    return AvatarAnimationStep._(
      _Look(state, mood, clock - _began, blend),
      _attention > 0 ? _gaze : null,
      smooth(_attention),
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
    _gaze = Offset.zero;
    _attention = 0;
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
