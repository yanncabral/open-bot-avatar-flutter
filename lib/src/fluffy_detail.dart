import 'dart:math' as math;

/// Selects mesh and shading detail from the material's pixels per model unit.
({
  double cell,
  int shells,
  int drawnShells,
  int strandPasses,
  bool fineSockets,
  bool fewerReads,
}) fluffyDetail(double density) {
  const fullDetail = 2.56;
  final detail = (density / fullDetail).clamp(0.0, 1.0);
  final shells = math.max(2, (5 * detail).ceil());
  return (
    cell: density <= 1.2
        ? 3
        : density <= 3.4
            ? 2
            : 1.05,
    shells: shells,
    drawnShells: density <= fullDetail ? shells - 1 : shells,
    strandPasses: math.max(2, (8 * math.sqrt(detail)).ceil()),
    fineSockets: detail > .75,
    fewerReads: detail <= .5,
  );
}
