import 'dart:math' as math;
import 'dart:ui';

import 'follow.dart';
import 'motion.dart';

/// Duration of a state or mood transition in seconds.
const avatarMoodTransitionDuration = .42;

/// Eased transition weight for [elapsed] seconds since the change.
double avatarMoodProgress(double elapsed) =>
    smooth(elapsed / avatarMoodTransitionDuration);

/// Freezes the outgoing transition history, dropping old states that no longer
/// contribute materially to the pose.
AvatarMotionBlend? settleAvatarMotionBlend(AvatarMotionBlend? blend) =>
    _settleBlend(blend, 1, 0);

AvatarMotionBlend? _settleBlend(
    AvatarMotionBlend? blend, double share, int depth) {
  if (blend == null) return null;
  final remaining = share * (1 - blend.progress);
  if (remaining < .02 || depth >= 3) return null;
  final previous = _settleBlend(blend.previous, remaining, depth + 1);
  if (identical(previous, blend.previous)) return blend;
  return AvatarMotionBlend(
    state: blend.state,
    mood: blend.mood,
    stateAge: blend.stateAge,
    progress: blend.progress,
    previous: previous,
  );
}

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
  AvatarMotionBlend? get motionBlend => _look.blend;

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
  double? _time;
  double _began = 0, _changed = 0;
  AvatarFollowState _follow = avatarFollowRest;
  AvatarBehavior? _state;
  AvatarMood _mood = AvatarMood.neutral;
  _Look? _before;

  /// Advances gaze and transitions at [now], in seconds.
  /// Explicit [state] and [mood] override the corresponding [motion] preset.
  AvatarAnimationStep step({
    required double now,
    AvatarBehavior? state,
    AvatarMood? mood,
    AvatarMotion? motion,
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

    final look = resolveAvatarLook(state: state, mood: mood, motion: motion);
    state = look.state;
    mood = look.mood;
    final old = _state;
    if (old == null) {
      final age = state.startAge;
      _began = clock - (age.isFinite ? math.max(0.0, age) : 0.0);
      _changed = clock;
    } else if (state.id != old.id || mood != _mood) {
      final same = state.id == old.id;
      _before = reducedMotion
          ? null
          : _Look(same ? state : old, _mood, clock - _began,
              settleAvatarMotionBlend(_blendAt(clock)));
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

  AvatarMotionBlend? _blendAt(double clock) {
    final before = _before;
    final progress = avatarMoodProgress(clock - _changed);
    return before == null || progress >= 1
        ? null
        : AvatarMotionBlend(
            state: before.state,
            mood: before.mood,
            stateAge: before.age,
            progress: progress,
            previous: before.blend,
          );
  }

  /// Releases the current gaze without restarting the state clock.
  void resetGaze() => _follow = avatarFollowRest;

  /// Clears gaze and transition history before beginning another animation.
  void reset() {
    _time = null;
    _state = null;
    _before = null;
    resetGaze();
  }
}

class _Look {
  const _Look(this.state, this.mood, this.age, this.blend);
  final AvatarBehavior state;
  final AvatarMood mood;
  final double age;
  final AvatarMotionBlend? blend;
}
