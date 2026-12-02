// Pigment ramp adapted from Open Bot Avatar by Dominik Scholz (MIT).
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// The reference fluffy pigment ramp, built once per color.
class DyeRamp {
  DyeRamp(Color color) {
    final rgb = (
      color.r.clamp(0.0, 1.0),
      color.g.clamp(0.0, 1.0),
      color.b.clamp(0.0, 1.0),
    );
    final (l, a, b) = _lab(rgb);
    final value = math.max(rgb.$1, math.max(rgb.$2, rgb.$3));
    final (r, g, blue) = value > 0
        ? (rgb.$1 / value, rgb.$2 / value, rgb.$3 / value)
        : (1.0, 1.0, 1.0);
    final weakest = math.min(r, math.min(g, blue));
    double peak(double c) => c + (1 - c) * (.16 + .84 * (c - weakest));
    final top = _lab((peak(r), peak(g), peak(blue))).$1;
    final mid = math.max(.16, math.min(l, top - .025));
    final chroma = math.sqrt(a * a + b * b);
    final angle = (math.atan2(b, a) * 180 / math.pi - 90).abs();
    yellow = ((1 - _smooth(22, 32, angle)) *
                _smooth(.025, .085, chroma) *
                _smooth(.54, .75, l) *
                255)
            .round() /
        255;

    _colors = List.generate(96, (i) {
      final delta = .82 * (math.pow((i + .5) * 2.4 / 96, 1 / 3) - 1);
      final light = delta < 0
          ? mid - _shoulder(-delta, mid)
          : mid + _shoulder(delta, top - mid);
      final scale =
          math.min(1.0, mid / math.max(.001, l)) * math.min(1.0, light / mid);
      return _fit(light, a * scale, b * scale);
    });
  }

  late final List<Color> _colors;
  late final Image image = _buildImage();
  late final double yellow;

  Uint8List rgbaBytes() {
    final bytes = Uint8List(_colors.length * 4);
    final warmth = (yellow * 255).round();
    for (final (index, color) in _colors.indexed) {
      final rgb = color.toARGB32();
      final at = index * 4;
      bytes[at] = (rgb >> 16) & 255;
      bytes[at + 1] = (rgb >> 8) & 255;
      bytes[at + 2] = rgb & 255;
      bytes[at + 3] = warmth;
    }
    return bytes;
  }

  Image _buildImage() {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()..isAntiAlias = false;
    for (final (i, color) in _colors.indexed) {
      canvas.drawRect(
          Rect.fromLTWH(i.toDouble(), 0, 1, 1), paint..color = color);
    }
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(96, 1);
    } finally {
      picture.dispose();
    }
  }

  (double, double, double) sample(double exposure) {
    final i = (exposure * 40 - .5).clamp(0.0, 95.0);
    final lo = _colors[i.floor()], hi = _colors[i.ceil()];
    final fraction = i - i.floor();
    return (
      lo.r + fraction * (hi.r - lo.r),
      lo.g + fraction * (hi.g - lo.g),
      lo.b + fraction * (hi.b - lo.b),
    );
  }

  static double _smooth(double lo, double hi, double v) {
    final t = ((v - lo) / (hi - lo)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  static double _shoulder(double distance, double room) {
    final knee = room / 2;
    return distance <= knee
        ? distance
        : room - knee * math.exp((knee - distance) / knee);
  }

  static (double, double, double) _lab((double, double, double) rgb) {
    double linear(double c) =>
        c <= .04045 ? c / 12.92 : math.pow((c + .055) / 1.055, 2.4).toDouble();
    double cbrt(double c) => math.pow(c, 1 / 3).toDouble();
    final r = linear(rgb.$1), g = linear(rgb.$2), b = linear(rgb.$3);
    final l = cbrt(.4122214708 * r + .5363325363 * g + .0514459929 * b);
    final m = cbrt(.2119034982 * r + .6806995451 * g + .1073969566 * b);
    final s = cbrt(.0883024619 * r + .2817188376 * g + .6299787005 * b);
    return (
      .2104542553 * l + .793617785 * m - .0040720468 * s,
      1.9779984951 * l - 2.428592205 * m + .4505937099 * s,
      .0259040371 * l + .7827717662 * m - .808675766 * s,
    );
  }

  static Color _fit(double light, double a, double b) {
    (double, double, double) rgb(double k) {
      double cube(double x) => x * x * x;
      final l = cube(light + .3963377774 * a * k + .2158037573 * b * k);
      final m = cube(light - .1055613458 * a * k - .0638541728 * b * k);
      final s = cube(light - .0894841775 * a * k - 1.291485548 * b * k);
      return (
        4.0767416621 * l - 3.3077115913 * m + .2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - .3413193965 * s,
        -.0041960863 * l - .7034186147 * m + 1.707614701 * s,
      );
    }

    bool fits((double, double, double) color) =>
        [color.$1, color.$2, color.$3].every((c) => c >= -.0001 && c <= 1.0001);
    var color = rgb(1);
    if (!fits(color)) {
      var lo = 0.0, hi = 1.0;
      for (var i = 0; i < 20; i++) {
        final mid = (lo + hi) / 2;
        if (fits(rgb(mid))) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      color = rgb(lo);
    }
    int channel(double c) {
      final srgb =
          c <= .0031308 ? 12.92 * c : 1.055 * math.pow(c, 1 / 2.4) - .055;
      return (srgb.clamp(0.0, 1.0) * 255).round();
    }

    return Color.fromARGB(
        255, channel(color.$1), channel(color.$2), channel(color.$3));
  }
}
