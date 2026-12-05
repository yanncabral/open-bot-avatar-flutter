import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show ValueNotifier;

import 'fiber_texture.dart';
import 'fluffy_socket.dart';
import 'fluffy_strands.dart';
import 'motion.dart';

final webFluffyContextEpoch = ValueNotifier(0);

bool get webFluffyCanAnimate => false;

// Keep full interpolation weights for the native packed SDF atlas, matching
// the reference software WebGL sampler for the R16F volume.
const glassQuantizesVolumeWeights = false;

Uint8List? renderWebFluffy(
  FluffyStrands geometry,
  List<FluffySocket> sockets,
  SocketFibers? fibers,
  AvatarView view,
  Color color,
  Color ink,
  int pixels,
  double radius,
  double density, {
  bool trackBodySpeed = true,
}) =>
    null;
