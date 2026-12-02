// Coat lighting adapted from Open Bot Avatar by Dominik Scholz (MIT).
import 'dart:math' as math;
import 'dart:ui';

import 'dye_ramp.dart';

/// Lighting shared by the backing, raised shells, and visible strand samples.
class FluffyLighting {
  FluffyLighting(this.color, this.dye);

  final Color color;
  final DyeRamp dye;

  static double _smooth(double low, double high, double value) {
    final t = ((value - low) / (high - low)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  (double, double, double) shade({
    required double nx,
    required double ny,
    required double nz,
    required double height,
    double layer = 0,
    ({double tip, double across, double variation})? strand,
    double crease = 0,
    double upper = 0,
    double pileRelief = 0,
    double contact = 0,
    double lipLight = 0,
  }) {
    final norm = math.max(.00001, math.sqrt(nx * nx + ny * ny + nz * nz));
    final x = nx / norm, y = ny / norm, z = nz / norm;
    final diffuse = (-.52 * x - .83 * y + .62 * z) /
        math.sqrt(.52 * .52 + .83 * .83 + .62 * .62);
    final wrap = ((diffuse + .65) / 1.65).clamp(0.0, 1.0);
    final facingLight = (.66 + .34 * diffuse).clamp(0.0, 1.0);
    final pileFill = .925 + .075 * _smooth(.22, .81, height);
    var diffuseLevel = .87 + .13 * wrap;
    var sheen = .014 * wrap * wrap;
    var rimExposure = 1.0;
    if (strand == null) {
      diffuseLevel *= .895 + .16 * height + .035 * layer;
      sheen +=
          (.012 + .13 * _smooth(.41, .86, height) + .022 * layer) * facingLight;
      rimExposure = .80 + .34 * layer;
    } else {
      final (:tip, :across, :variation) = strand;
      final edge = math.min(1.0, across.abs());
      final glint = _smooth(.08, .82, tip) * (1 - .32 * edge * edge);
      diffuseLevel *= .935 + .11 * variation + .035 * tip.clamp(0.0, 1.0);
      sheen += (.012 + .20 * glint) * (.44 + .56 * variation) * facingLight;
    }

    final grazing = 1 - _smooth(.09, .83, z.abs());
    final backlit = _smooth(-.20, .79, .66 * x - .75 * y);
    final occlusion = crease * (.76 + .18 * upper);
    final fiberLight =
        (sheen + .46 * grazing * backlit * rimExposure) * (1 - crease) +
            lipLight;
    diffuseLevel = (diffuseLevel * (1 - .48 * occlusion) + pileRelief) *
        (1 - (.36 + .04 * upper) * contact);

    final backing = diffuseLevel * pileFill;
    final exposure =
        backing * backing * (.72 + .39 * wrap) + 1.45 * fiberLight * pileFill;
    final (r, g, b) = dye.sample(exposure);
    if (dye.yellow == 0) return (r, g, b);

    final value = math.max(color.r, math.max(color.g, color.b));
    final scale = math.max(.001, value);
    final weakest = math.min(color.r, math.min(color.g, color.b)) / scale;
    final brightness = (value * diffuseLevel + (.35 + .65 * value) * fiberLight)
        .clamp(0.0, 1.0);
    final scattering = (1.85 * fiberLight).clamp(0.0, 1.0);
    double tint(double base, double channel) {
      final pigment = channel / scale;
      final scatter =
          (1 - pigment) * (.09 + .91 * (pigment - weakest)) * scattering;
      return ((1 - dye.yellow) * base +
              dye.yellow * (pigment + scatter) * brightness * pileFill)
          .clamp(0.0, 1.0);
    }

    return (tint(r, color.r), tint(g, color.g), tint(b, color.b));
  }
}
