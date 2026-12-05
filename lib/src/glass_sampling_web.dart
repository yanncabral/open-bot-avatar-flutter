part of 'fluffy_webgl.dart';

/// The reference samples a filtered R16F texture. Some WebGL drivers round
/// the interpolation weights to 8-bit fractions, while others keep
/// full precision. Probe the format once before sampling the packed atlas.
final glassQuantizesVolumeWeights = _probeGlassVolumeWeights();

bool _probeGlassVolumeWeights() {
  try {
    final canvas = document.createElement('canvas')
      ..width = 1
      ..height = 1;
    final gl = canvas.getContext('webgl2');
    if (gl == null) return true;

    JSObject compile(int type, String source) {
      final shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      return shader;
    }

    final vertex = compile(35633, '''#version 300 es
void main() {
  vec2 corner = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
  gl_Position = vec4(corner * 2.0 - 1.0, 0.0, 1.0);
}
''');
    final fragment = compile(35632, '''#version 300 es
precision highp float;
uniform highp sampler3D field;
out vec4 color;
void main() {
  float weight = texture(field, vec3(.2505, .5, .5)).r;
  color = vec4(weight * 64.0, 0.0, 0.0, 1.0);
}
''');
    final program = gl.createProgram();
    final texture = gl.createTexture();
    try {
      gl.attachShader(program, vertex);
      gl.attachShader(program, fragment);
      gl.linkProgram(program);
      gl.useProgram(program);

      const texture3D = 32879;
      gl.bindTexture(texture3D, texture);
      gl.pixelStorei(3317, 1); // UNPACK_ALIGNMENT
      gl.texImage3D(texture3D, 0, 33325, 2, 1, 1, 0, 6403, 5131,
          Uint16List.fromList([0, 0x3c00]).toJS); // R16F, RED, HALF_FLOAT
      gl.texParameteri(texture3D, 10241, 9729); // TEXTURE_MIN_FILTER, LINEAR
      gl.texParameteri(texture3D, 10240, 9729); // TEXTURE_MAG_FILTER, LINEAR
      gl.drawArrays(4, 0, 3); // TRIANGLES
      final pixel = Uint8List(4).toJS;
      gl.readPixels(0, 0, 1, 1, 6408, 5121, pixel); // RGBA, UNSIGNED_BYTE
      return gl.getError() != 0 || pixel.toDart[0] == 0;
    } finally {
      gl.deleteTexture(texture);
      gl.deleteProgram(program);
      gl.deleteShader(vertex);
      gl.deleteShader(fragment);
    }
  } catch (_) {
    return true;
  }
}
