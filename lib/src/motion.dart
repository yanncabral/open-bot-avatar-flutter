import 'dart:math' as math;
import 'dart:ui';

import 'marks.dart';

enum AvatarMood { neutral, happy }

/// Legacy pose presets. Use [AvatarState] and [AvatarMood] for new code.
enum AvatarMotion { idle, thinking, happy }

/// Resting yaw in radians, before sway or gaze is applied.
const avatarBaseYaw = -.3;

/// Resting pitch in radians, before animation or gaze is applied.
const avatarBasePitch = .2;

/// Duration of the celebration turn, including ribbon retraction, in seconds.
const avatarDoneTurnSeconds = 3.87;

/// Base duration of a celebration and rest in seconds. Each avatar adds a
/// seeded variation before repeating the cycle.
const avatarDoneCycleSeconds = 6.2;

/// Whether [value] is a built-in state or its canonical name.
bool isAvatarState(Object? value) => _builtInState(value) != null;

/// Whether [value] is a built-in mood or its canonical name.
bool isAvatarMood(Object? value) => _builtInMood(value) != null;

AvatarState? _builtInState(Object? value) {
  if (value is AvatarState) return value;
  if (value is! String) return null;
  for (final state in AvatarState.values) {
    if (state.name == value) return state;
  }
  return null;
}

AvatarMood? _builtInMood(Object? value) {
  if (value is AvatarMood) return value;
  if (value is! String) return null;
  for (final mood in AvatarMood.values) {
    if (mood.name == value) return mood;
  }
  return null;
}

/// Resolves names or typed values read from storage into the avatar's look.
/// A recognized state and mood independently override the legacy motion.
({AvatarBehavior state, AvatarMood mood}) resolveAvatarLook({
  Object? state,
  Object? mood,
  Object? motion,
}) {
  final preset = switch (motion) {
    AvatarMotion.thinking || 'thinking' => AvatarMotion.thinking,
    AvatarMotion.happy || 'happy' => AvatarMotion.happy,
    _ => AvatarMotion.idle,
  };
  final fallbackState =
      preset == AvatarMotion.thinking ? AvatarState.thinking : AvatarState.idle;
  final fallbackMood =
      preset == AvatarMotion.happy ? AvatarMood.happy : AvatarMood.neutral;
  return (
    state:
        state is AvatarBehavior ? state : _builtInState(state) ?? fallbackState,
    mood: _builtInMood(mood) ?? fallbackMood,
  );
}

/// Yaw and pitch offsets in radians, applied over the animated pose.
typedef AvatarView = ({double yaw, double pitch});

/// The outgoing state of a transition, with its age frozen at the change.
/// [progress] is the eased blend weight in the range 0 to 1. Explicit [state]
/// and [mood] override the corresponding defaults from the legacy preset.
class AvatarMotionBlend {
  const AvatarMotionBlend({
    AvatarBehavior? state,
    AvatarMood? mood,
    AvatarMotion? motion,
    required this.progress,
    this.stateAge,
    this.previous,
  })  : state = state ??
            (motion == AvatarMotion.thinking
                ? AvatarState.thinking
                : AvatarState.idle),
        mood = mood ??
            (motion == AvatarMotion.happy
                ? AvatarMood.happy
                : AvatarMood.neutral);

  final AvatarBehavior state;
  final AvatarMood mood;
  final double? stateAge;
  final double progress;

  /// A transition that was already in progress when this one started.
  final AvatarMotionBlend? previous;
}

/// Evaluates an avatar pose at a fixed time. Time and state age are in seconds.
/// A working pose with no explicit age uses [time]. A completed pose without
/// an age starts after the first celebration. Explicit [state] and [mood]
/// independently take precedence over the legacy [motion] preset.
AvatarPose computeAvatarPose({
  required String avatarId,
  AvatarBehavior? state,
  AvatarMood? mood,
  AvatarMotion? motion,
  double time = 0,
  double? stateAge,
  AvatarMotionBlend? motionBlend,
  Offset? lookAt,
  double gazeWeight = 1,
  bool reducedMotion = false,
  AvatarView? view,
}) {
  state ??=
      motion == AvatarMotion.thinking ? AvatarState.thinking : AvatarState.idle;
  mood ??= motion == AvatarMotion.happy ? AvatarMood.happy : AvatarMood.neutral;
  final clock = time.isFinite ? time : 0.0;
  final fallbackAge = state == AvatarState.working ? clock : state.startAge;
  final age = stateAge != null && stateAge.isFinite
      ? stateAge
      : fallbackAge.isFinite
          ? math.max(0.0, fallbackAge)
          : 0.0;
  final target = lookAt != null && lookAt.isFinite
      ? Offset(lookAt.dx.clamp(-1.0, 1.0), lookAt.dy.clamp(-1.0, 1.0))
      : null;
  final weight = target == null
      ? 0.0
      : gazeWeight.isFinite
          ? unit(gazeWeight)
          : 1.0;
  final context = AvatarStateContext(
    seed: avatarSeed(avatarId),
    time: clock,
    stateAge: state is AvatarState ? math.max(0.0, age) : age,
    explicitStateAge: stateAge,
    mood: mood,
    reducedMotion: reducedMotion,
    sway: 1 - .7 * weight,
  );
  final raw = state.pose(context);
  final pose = state is AvatarState ? raw : _finitePose(raw, context.base);
  if (target != null && weight > 0) {
    final share = reducedMotion ? 1.0 : .7;
    pose.gaze += (target * share - pose.gaze) * (weight * (1 - pose.arc));
    if (!reducedMotion) {
      pose.yaw += weight * (target.dx * .32 + .3);
      pose.pitch += weight * (-target.dy * .18 - .1);
    }
  }
  if (view != null && view.yaw.isFinite && view.pitch.isFinite) {
    pose.yaw += view.yaw;
    pose.pitch += view.pitch;
  }
  if (motionBlend == null ||
      !motionBlend.progress.isFinite ||
      motionBlend.progress >= 1) {
    return pose;
  }
  final previous = computeAvatarPose(
    avatarId: avatarId,
    state: motionBlend.state,
    mood: motionBlend.mood,
    time: clock,
    stateAge:
        motionBlend.state.id == state.id ? stateAge : motionBlend.stateAge,
    motionBlend: motionBlend.previous,
    lookAt: lookAt,
    gazeWeight: gazeWeight,
    reducedMotion: reducedMotion,
    view: view,
  );
  return AvatarPose.blend(previous, pose, motionBlend.progress);
}

AvatarPose _finitePose(AvatarPose pose, AvatarPose base) {
  double or(double value, double fallback) => value.isFinite ? value : fallback;
  return AvatarPose(
    yaw: or(pose.yaw, base.yaw),
    pitch: or(pose.pitch, base.pitch),
    roll: or(pose.roll, base.roll),
    lift: or(pose.lift, base.lift),
    sx: or(pose.sx, base.sx),
    sy: or(pose.sy, base.sy),
    gaze:
        Offset(or(pose.gaze.dx, base.gaze.dx), or(pose.gaze.dy, base.gaze.dy)),
    blink: or(pose.blink, base.blink),
    squintLeft: or(pose.squintLeft, base.squintLeft),
    squintRight: or(pose.squintRight, base.squintRight),
    arc: or(pose.arc, base.arc),
    slit: or(pose.slit, base.slit),
    ribbons: or(pose.ribbons, base.ribbons),
    cage: or(pose.cage, base.cage),
    sweep: or(pose.sweep, base.sweep),
  ).._copyMarks(pose);
}

abstract interface class AvatarBehavior {
  String get id;
  double get startAge;
  AvatarPose pose(AvatarStateContext context);
}

enum AvatarState implements AvatarBehavior {
  idle,
  thinking,
  working,
  waiting,
  blocked,
  done;

  @override
  String get id => name;
  @override
  double get startAge => this == done ? avatarDoneTurnSeconds : 0;
  @override
  AvatarPose pose(AvatarStateContext context) => _builtIn(this, context);
}

class AvatarStateDefinition implements AvatarBehavior {
  const AvatarStateDefinition(
      {required this.id, required this.builder, this.startAge = 0});

  @override
  final String id;
  @override
  final double startAge;
  final AvatarPose Function(AvatarStateContext) builder;

  @override
  AvatarPose pose(AvatarStateContext context) => builder(context);
}

/// A frame in viewBox units. Yaw and pitch are radians, roll is degrees.
class AvatarPose {
  AvatarPose({
    this.yaw = avatarBaseYaw,
    this.pitch = avatarBasePitch,
    this.roll = 0,
    this.lift = 0,
    this.sx = 1,
    this.sy = 1,
    this.gaze = Offset.zero,
    this.blink = 0,
    this.squintLeft = 0,
    this.squintRight = 0,
    this.arc = 0,
    this.slit = 0,
    this.ribbons = 0,
    this.cage = 0,
    this.sweep = 0,
    this.dots = 0,
    this.bang = 0,
  });

  double yaw,
      pitch,
      roll,
      lift,
      sx,
      sy,
      blink,
      squintLeft,
      squintRight,
      arc,
      slit;
  double ribbons, cage, sweep, dots, bang;
  Offset gaze;

  final _customMarks = <String, WeightedMark>{};

  /// Makes a built-in or custom mark replace the body by the given amount.
  ///
  /// Replaces the previous mark with the same ID. A zero weight removes it.
  void showMark(AvatarMarkShape mark, [double weight = 1]) {
    final value = weight > 0 ? math.min(1.0, weight) : 0.0;
    final id = mark.id;
    if (id == AvatarMark.dots.id) {
      dots = identical(mark, AvatarMark.dots) ? value : 0;
    } else if (id == AvatarMark.bang.id) {
      bang = identical(mark, AvatarMark.bang) ? value : 0;
    }
    if (mark is! AvatarMark && value > 0) {
      _customMarks[id] = (mark: mark, weight: value);
    } else {
      _customMarks.remove(id);
    }
  }

  List<WeightedMark> get marks {
    final entries = <String, WeightedMark>{
      if (dots > 0) 'dots': (mark: AvatarMark.dots, weight: unit(dots)),
      if (bang > 0) 'bang': (mark: AvatarMark.bang, weight: unit(bang)),
      ..._customMarks,
    };
    return entries.values.toList()
      ..sort((a, b) => a.mark.id.compareTo(b.mark.id));
  }

  void _copyMarks(AvatarPose source) {
    for (final entry in source.marks) {
      showMark(entry.mark, entry.weight);
    }
  }

  static AvatarPose blend(AvatarPose a, AvatarPose b, double t) {
    final progress = t.isFinite ? unit(t) : 1.0;
    double mix(double x, double y) => x + (y - x) * progress;
    double ribbon(double x, double y) => a.ribbons > 0 && b.ribbons > 0
        ? mix(x, y)
        : a.ribbons > 0
            ? x
            : y;
    final result = AvatarPose(
      yaw: mix(a.yaw, b.yaw),
      pitch: mix(a.pitch, b.pitch),
      roll: mix(a.roll, b.roll),
      lift: mix(a.lift, b.lift),
      sx: mix(a.sx, b.sx),
      sy: mix(a.sy, b.sy),
      gaze: Offset(mix(a.gaze.dx, b.gaze.dx), mix(a.gaze.dy, b.gaze.dy)),
      blink: mix(a.blink, b.blink),
      squintLeft: mix(a.squintLeft, b.squintLeft),
      squintRight: mix(a.squintRight, b.squintRight),
      arc: mix(a.arc, b.arc),
      slit: mix(a.slit, b.slit),
      ribbons: mix(a.ribbons, b.ribbons),
      cage: ribbon(a.cage, b.cage),
      sweep: ribbon(a.sweep, b.sweep),
    );
    final start = {for (final entry in a.marks) entry.mark.id: entry};
    final end = {for (final entry in b.marks) entry.mark.id: entry};
    for (final id in {...start.keys, ...end.keys}) {
      final mark = end[id]?.mark ?? start[id]!.mark;
      final weight = mix(start[id]?.weight ?? 0, end[id]?.weight ?? 0);
      if (weight > 0) result.showMark(mark, weight);
    }
    return result;
  }
}

const tau = 2 * math.pi;
double unit(double value) => value.clamp(0.0, 1.0);
double smooth(double value) {
  final x = unit(value);
  return x * x * (3 - 2 * x);
}

// Use 16-bit halves so 32-bit multiplication also works on Dart Web.
int _mul32(int a, int b) {
  final low = (a & 65535) * (b & 65535);
  final high = ((a >>> 16) * (b & 65535) + (a & 65535) * (b >>> 16)) & 65535;
  return (low + high * 65536).toUnsigned(32);
}

int avatarSeed(String id) {
  var hash = 2166136261;
  for (final code in id.codeUnits) {
    hash = _mul32(hash ^ code, 16777619);
  }
  return hash;
}

double noise(int seed, int index) {
  var h = (seed ^ _mul32(index, 0x9e3779b1)).toUnsigned(32);
  h = _mul32(h ^ (h >>> 16), 0x85ebca6b);
  h = _mul32(h ^ (h >>> 13), 0xc2b2ae35);
  return (h ^ (h >>> 16)).toUnsigned(32) / 4294967296;
}

double _blink(int seed, double t) {
  final slot = (t / 4.2).floor();
  var closure = 0.0;
  for (final s in [slot - 1, slot]) {
    final start = s * 4.2 + .5 + noise(seed, s * 2) * 2.9;
    for (final b in [start, if (noise(seed, s * 2 + 1) > .8) start + .34]) {
      final u = (t - b) / .19;
      if (u > 0 && u < 1) closure = math.max(closure, math.sin(math.pi * u));
    }
  }
  return closure;
}

Offset _wander(int seed, double t, {bool working = false}) {
  final period = working ? .62 : 1.9;
  final slot = (t / period).floor();
  Offset target(int n) {
    final k = n * 3 + (working ? 2000 : 1000);
    if (!working && noise(seed, k) < .4) return Offset.zero;
    return Offset(
        (noise(seed, k + 1) * 2 - 1) * (working ? .8 : .6),
        working
            ? .1 + noise(seed, k + 2) * .5
            : (noise(seed, k + 2) * 2 - 1) * .35);
  }

  return Offset.lerp(target(slot - 1), target(slot),
      smooth((t - slot * period) / (working ? .12 : .16)))!;
}

class AvatarStateContext {
  const AvatarStateContext({
    required this.seed,
    required this.time,
    required this.stateAge,
    this.explicitStateAge,
    required this.mood,
    required this.reducedMotion,
    required this.sway,
  });

  final int seed;
  final double time, sway;

  /// Seconds since the state began. Custom poses can use a negative explicit
  /// age to sample before the start of their animation.
  final double stateAge;

  /// The age supplied by the caller, or null for a frame with no explicit
  /// age. Use [stateAge] for the resolved clock with its default applied.
  final double? explicitStateAge;
  final AvatarMood mood;
  final bool reducedMotion;
  double get t => reducedMotion ? 0 : time + noise(seed, 7) * 10;
  double get live => reducedMotion ? 0 : 1;
  double wave(double period, [double phase = 0]) =>
      reducedMotion ? 0 : math.sin(tau * t / period + phase);
  AvatarPose get base => AvatarPose(arc: mood == AvatarMood.happy ? 1 : 0);

  /// Builds a pose by overriding only the supplied fields of [base].
  AvatarPose pose({
    double? yaw,
    double? pitch,
    double? roll,
    double? lift,
    double? sx,
    double? sy,
    Offset? gaze,
    double? blink,
    double? squintLeft,
    double? squintRight,
    double? arc,
    double? slit,
    double? ribbons,
    double? cage,
    double? sweep,
  }) {
    final result = base;
    return result
      ..yaw = yaw ?? result.yaw
      ..pitch = pitch ?? result.pitch
      ..roll = roll ?? result.roll
      ..lift = lift ?? result.lift
      ..sx = sx ?? result.sx
      ..sy = sy ?? result.sy
      ..gaze = gaze ?? result.gaze
      ..blink = blink ?? result.blink
      ..squintLeft = squintLeft ?? result.squintLeft
      ..squintRight = squintRight ?? result.squintRight
      ..arc = arc ?? result.arc
      ..slit = slit ?? result.slit
      ..ribbons = ribbons ?? result.ribbons
      ..cage = cage ?? result.cage
      ..sweep = sweep ?? result.sweep;
  }

  AvatarPose rest([double pace = 1]) {
    final breath = wave(3.4 * pace, -math.pi / 2);
    return base
      ..yaw += .07 * sway * wave(6.1 * pace)
      ..pitch += .04 * sway * wave(4.7 * pace, 1)
      ..roll = 1.6 * wave(5.3 * pace, 2)
      ..lift = -.45 * (1 - math.cos(tau * t / (3.4 * pace)))
      ..sy = 1 + .012 * breath
      ..sx = 1 - .008 * breath
      ..blink = reducedMotion ? 0 : _blink(seed, t)
      ..gaze = reducedMotion ? Offset.zero : _wander(seed, t);
  }
}

AvatarPose _builtIn(AvatarState state, AvatarStateContext c) {
  final p = c.base;
  switch (state) {
    case AvatarState.idle:
      if (c.mood == AvatarMood.neutral) return c.rest();
      final phase = c.reducedMotion ? .5 : (c.t % .92) / .92;
      final air = 4 * phase * (1 - phase) * c.live;
      final land = unit(1 - math.min(phase, 1 - phase) / .12);
      return p
        ..lift = -3.2 * air
        ..sy = 1 - .09 * land + .03 * air
        ..sx = 1 + .07 * land - .015 * air
        ..roll = 4.5 * c.wave(1.84)
        ..yaw += .1 * c.wave(1.84, .6);
    case AvatarState.thinking:
      return p
        ..yaw += .12 + .05 * c.sway * c.wave(7.3)
        ..pitch += .08
        ..roll = -5 + 1.4 * c.wave(4.1)
        ..lift = -.5 * (1 - math.cos(tau * c.t / 5.2))
        ..gaze = Offset(.55 + .3 * c.wave(5.6), -.8)
        ..squintLeft = .22
        ..squintRight = .32 + .1 * c.wave(3.1)
        ..blink = c.reducedMotion ? 0 : _blink(c.seed, c.t * .7)
        ..dots = 1;
    case AvatarState.working:
      final beat = c.wave(.7);
      p
        ..yaw += .08 * c.sway * c.wave(2.3, .4)
        ..pitch -= .05
        ..roll = 3 + .6 * beat
        ..lift = -.3 * (.5 + .5 * beat) * c.live
        ..sy = .99 - .008 * beat
        ..sx = 1.005 + .005 * beat
        ..squintLeft = .25
        ..squintRight = .25
        ..blink = c.reducedMotion ? 0 : _blink(c.seed, c.t * 1.3)
        ..gaze = c.reducedMotion
            ? const Offset(.15, .3)
            : _wander(c.seed, c.t, working: true);
      final into = c.reducedMotion ? null : _workTurn(c.seed, c.stateAge);
      if (into == null) return p;
      final e = 6.2 * into;
      final turn = tau * (1 - (1 + e) * math.exp(-e));
      final swell = math.sin(turn / 2);
      return p
        ..ribbons = unit(into / .16) * unit((1.5 - into) / .5)
        ..sweep = turn
        ..yaw += .22 * swell
        ..roll += 3 * swell
        ..lift -= 1.2 * swell
        ..gaze = Offset(
            (p.gaze.dx * (1 - swell) - .85 * math.sin(turn)).clamp(-1.0, 1.0),
            p.gaze.dy * (1 - swell) - .3 * swell);
    case AvatarState.waiting:
      final sigh = math.sin(tau * unit((c.t % 6.5) / (6.5 * .33)));
      return p
        ..yaw += .04 * c.sway * c.wave(7.4)
        ..pitch += .02 + .03 * sigh
        ..roll = 7 + 1.2 * c.wave(6.4, 2)
        ..lift = -.3 * (1 - math.cos(tau * c.t / 6.5))
        ..sy = 1 + .025 * sigh
        ..sx = 1 - .012 * sigh
        ..gaze = Offset(.5 + .15 * c.wave(8.2), .1)
        ..slit = 1 - p.arc
        ..blink = c.reducedMotion ? 0 : _blink(c.seed, c.t * .6);
    case AvatarState.blocked:
      return p
        ..sy = 1.02
        ..sx = .99
        ..bang = 1;
    case AvatarState.done:
      final rest = c.rest(1.25);
      if (c.reducedMotion) return rest;
      final length = avatarDoneCycleSeconds * (1 + .15 * noise(c.seed, 31));
      final cycle = (c.stateAge / length).floor();
      final since = c.stateAge - cycle * length;
      if (since >= avatarDoneTurnSeconds) return rest;
      final swell = math.sin(math.pi * since / avatarDoneTurnSeconds);
      final way = cycle.isOdd ? -1 : 1;
      final sweep = _celebration(since);
      final yaw = sweep * way / 3;
      return rest
        ..yaw += yaw - tau * (yaw / tau + .5).floor()
        ..lift -= 2.2 * swell
        ..sy += .04 * swell
        ..ribbons =
            unit(since / .1) * unit((avatarDoneTurnSeconds - since) / .5)
        ..cage = 1
        ..sweep = way * math.max(0, sweep);
  }
}

double? _workTurn(int seed, double age) {
  final first = 1.2 + 1.2 * noise(seed, 41);
  if (age < first) return null;
  final n = ((age - first) / 7.5).floor();
  for (final k in [n, n - 1]) {
    if (k < 0) continue;
    final start = first + k * 7.5 + (k == 0 ? 0 : 1.5 * noise(seed, 60 + k));
    if (age >= start && age < start + 1.5) return age - start;
  }
  return null;
}

double _celebration(double t) {
  const speed = (9 * tau + .5) / 2.4625;
  if (t < .24) return -.25 * (1 - math.cos(math.pi * t / .24));
  if (t < .54) return -.5 + speed * math.pow(t - .24, 2) / .6;
  if (t < 2.54) return -.5 + speed * (t - .39);
  if (t < 3.79)
    return -.5 +
        speed * 2.15 +
        1.25 * speed * (1 - math.pow(1 - (t - 2.54) / 1.25, 4)) / 4;
  return 9 * tau;
}
