// Pointer following adapted from Open Bot Avatar by Dominik Scholz (MIT).
import 'dart:math' as math;
import 'dart:ui';

/// Look direction and attention carried over from the previous frame.
typedef AvatarFollowState = ({Offset direction, double attention});

/// A relaxed look, ready to start tracking a target.
const AvatarFollowState avatarFollowRest =
    (direction: Offset.zero, attention: 0);

/// Converts a pointer position to a normalized look direction.
///
/// [pointer] and [bounds] use the same pixel coordinates. [origin] is a
/// fraction of the bounds and can be placed at the avatar's eye line.
Offset avatarPointerGaze(Offset pointer, Rect bounds,
    {Offset origin = const Offset(.5, .5)}) {
  final center = Offset(bounds.left + bounds.width * origin.dx,
      bounds.top + bounds.height * origin.dy);
  final delta = (pointer - center) / math.max(bounds.longestSide, 160);
  final length = delta.distance;
  if (!length.isFinite || length < 1e-9) return Offset.zero;
  final e = math.exp(-2 * length);
  return delta * ((1 - e) / ((1 + e) * length));
}

/// Steps gaze in seconds toward [target], or toward rest.
/// The pose clamps the resulting direction to the visible range.
///
/// Use the returned state on the next frame. With reduced motion enabled,
/// the state immediately reaches the target.
({AvatarFollowState state, bool moving}) stepAvatarFollow(
    AvatarFollowState state, Offset? target, double dt,
    {bool reducedMotion = false}) {
  final valid = target != null && target.isFinite;
  final wanted = valid ? target : Offset.zero;
  final goal = valid ? 1.0 : 0.0;
  final elapsed = dt.isNaN ? 0.0 : dt.clamp(0.0, .1);
  double ease(double tau) => reducedMotion ? 1 : 1 - math.exp(-elapsed / tau);
  final weight = ease(valid ? .12 : .3);
  double approach(double current, double next) {
    final delta = next - current;
    // Opposite finite coordinates can overflow when subtracted.
    return delta.isFinite
        ? current + delta * weight
        : current * (1 - weight) + next * weight;
  }

  final direction = reducedMotion
      ? wanted
      : Offset(approach(state.direction.dx, wanted.dx),
          approach(state.direction.dy, wanted.dy));
  final attention = state.attention + (goal - state.attention) * ease(.3);
  final moving = (wanted.dx - direction.dx).abs() > .002 ||
      (wanted.dy - direction.dy).abs() > .002 ||
      (goal - attention).abs() > .002;
  return (
    state: moving
        ? (direction: direction, attention: attention)
        : (direction: wanted, attention: goal),
    moving: moving,
  );
}

/// Returns a pose's look direction and eased weight while attention is active.
({Offset target, double weight})? avatarFollowGaze(AvatarFollowState state) {
  final a = state.attention.clamp(0.0, 1.0);
  return a > 0 ? (target: state.direction, weight: a * a * (3 - 2 * a)) : null;
}
