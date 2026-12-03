import 'dart:math' as math;
import 'dart:ui';

/// The original avatar's default body pigment.
const Color avatarDefaultColor = Color(0xffff6a1a);

/// The original avatar's default eye ink.
const Color avatarDefaultEyeColor = Color(0xff151515);

double decodeSrgb(double value) => value <= .04045
    ? value / 12.92
    : math.pow((value + .055) / 1.055, 2.4).toDouble();

double encodeSrgb(double value) =>
    value <= .0031308 ? 12.92 * value : 1.055 * math.pow(value, 1 / 2.4) - .055;

(double, double, double) linearSrgb(Color color) {
  var r = decodeSrgb(color.r);
  var g = decodeSrgb(color.g);
  var b = decodeSrgb(color.b);
  // Convert explicitly because some Flutter engines only retag
  // Color.withValues(colorSpace: ColorSpace.sRGB).
  if (color.colorSpace == ColorSpace.displayP3) {
    (r, g, b) = (
      1.2249401 * r - .2249402 * g,
      -.0420569 * r + 1.0420571 * g,
      -.0196376 * r - .0786507 * g + 1.0982884 * b,
    );
  }
  return (r.clamp(0.0, 1.0), g.clamp(0.0, 1.0), b.clamp(0.0, 1.0));
}

Color srgbColor(Color color) {
  if (color.colorSpace == ColorSpace.displayP3) {
    final (r, g, b) = linearSrgb(color);
    return Color.from(
        alpha: color.a,
        red: encodeSrgb(r),
        green: encodeSrgb(g),
        blue: encodeSrgb(b));
  }
  if (color.colorSpace == ColorSpace.sRGB) return color;
  return Color.from(
      alpha: color.a,
      red: color.r.clamp(0.0, 1.0),
      green: color.g.clamp(0.0, 1.0),
      blue: color.b.clamp(0.0, 1.0));
}

String srgbHexByte(double channel) =>
    (channel.clamp(0.0, 1.0) * 255).round().toRadixString(16).padLeft(2, '0');
