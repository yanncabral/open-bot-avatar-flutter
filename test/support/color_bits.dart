import 'dart:ui';

extension TestColorBits on Color {
  // Compare quantized channels on SDKs that predate Color.toARGB32.
  int get argbBits {
    int byte(double channel) => (channel * 255).round() & 0xff;
    return (byte(a) << 24) | (byte(r) << 16) | (byte(g) << 8) | byte(b);
  }
}
