import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/src/eyes.dart';

void main() {
  test('the scene pill scales its original corners vertically when blinking',
      () {
    final pill =
        sceneEyePill(const Offset(42, 50), 4, 11, 2.2, const Offset(.31, -.14));
    expect(pill.center.dx, closeTo(42.31, 1e-9));
    expect(pill.center.dy, closeTo(51.44, 1e-9));
    expect(pill.height, closeTo(2.2, 1e-9));
    expect(pill.tlRadiusX, 2);
    expect(pill.tlRadiusY, closeTo(.4, 1e-9));
  });

  test('custom eye poses preserve signed blink and squint values', () {
    expect(eyeOpening(4, 11, -.25, 0), 13.75);
    expect(eyeOpening(4, 11, 0, -.5), closeTo(13.2, 1e-9));
    expect(eyeOpening(4, 11, 0, 1.5), closeTo(4.4, 1e-9));
    expect(eyeOpening(4, 11, 1.25, 0), 2.2);
  });

  test('eye contours match the reference through a blink and morph', () {
    // Samples 0, 7, 14 and 29 of the 40-point contours from upstream e10afe4.
    const fixtures = [
      (
        arc: 0.0,
        slit: 0.0,
        points: [
          Offset(0, -.702),
          Offset(2.657773309, .695088558),
          Offset(2.393585106, 3.666877725),
          Offset(-2.940884053, 2.447030199),
        ]
      ),
      (
        arc: 1.0,
        slit: 0.0,
        points: [
          Offset(0, -4.44),
          Offset(4.977721831, -.837791566),
          Offset(3.517322132, 3.224286790),
          Offset(-5.865159970, 2.504107175),
        ]
      ),
      (
        arc: 0.0,
        slit: 1.0,
        points: [
          Offset(.097528581, -.481123593),
          Offset(4.198721248, .350229318),
          Offset(3.417779420, 1.193711802),
          Offset(-5.359621162, -.619398955),
        ]
      ),
      (
        arc: .45,
        slit: .2,
        points: [
          Offset(.019505716, -2.339924719),
          Offset(4.009939732, -.063679346),
          Offset(3.104105631, 2.973078620),
          Offset(-4.740555637, 1.859429008),
        ]
      ),
    ];
    for (final (arc: arc, slit: slit, points: points) in fixtures) {
      final contour = eyeContour(6, 16.5, 5.4, arc, slit);
      expect(contour, hasLength(40));
      for (final (index, point) in [0, 7, 14, 29].indexed) {
        expect((contour[point] - points[index]).distance, lessThan(1e-8),
            reason: 'arc $arc slit $slit vertex $point');
      }
    }
  });
}
