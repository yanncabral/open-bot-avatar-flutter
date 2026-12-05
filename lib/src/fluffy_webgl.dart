import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show ValueNotifier;

import 'dye_ramp.dart';
import 'fiber_texture.dart';
import 'fluffy_detail.dart';
import 'fluffy_socket.dart';
import 'fluffy_strands.dart';
import 'motion.dart';
import 'volume.dart';

part 'fluffy_webgl_bindings.dart';
part 'fluffy_webgl_shaders.dart';
part 'glass_sampling_web.dart';

_WebCoat? _renderer;
({_Canvas canvas, _Gl gl})? _context;
bool _unavailable = false;
bool _fast = false;

typedef _MeshBuffers = ({
  JSObject body,
  JSObject strands,
  List<JSObject> buffers,
});

final webFluffyContextEpoch = ValueNotifier(0);

bool get webFluffyCanAnimate => _fast;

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
}) {
  if (_unavailable) return null;
  try {
    final context = _context ??= _createContext();
    if (context == null) {
      _unavailable = true;
      return null;
    }
    if (context.gl.isContextLost()) {
      _renderer = null;
      _fast = false;
      return null;
    }
    final renderer = _renderer ??= _WebCoat.create(context.canvas, context.gl);
    final watch = Stopwatch()..start();
    final bytes = renderer.render(
        geometry, sockets, fibers, view, color, ink, pixels, radius, density);
    // Software WebGL can be slower than the cooperative Dart rasterizer.
    if (trackBodySpeed) _fast = watch.elapsedMicroseconds <= 20000;
    return bytes;
  } catch (_) {
    _renderer = null;
    _unavailable = _context?.gl.isContextLost() != true;
    if (_unavailable) _context = null;
    _fast = false;
    return null;
  }
}

({_Canvas canvas, _Gl gl})? _createContext() {
  final canvas = document.createElement('canvas')
    ..width = 32
    ..height = 32;
  final gl = canvas.getContext('webgl2');
  if (gl == null) return null;
  canvas.addEventListener(
      'webglcontextlost',
      ((_ContextLostEvent event) {
        event.preventDefault();
        _renderer = null;
        _fast = false;
      }).toJS);
  canvas.addEventListener(
      'webglcontextrestored',
      (() {
        if (_context?.canvas != canvas) return;
        _renderer = null;
        _fast = false;
        webFluffyContextEpoch.value++;
      }).toJS);
  return (canvas: canvas, gl: gl);
}

class _WebCoat {
  _WebCoat(this.canvas, this.gl, this.program);
  final _Canvas canvas;
  final _Gl gl;
  final JSObject program;
  final _uniforms = <String, JSObject?>{};
  final _meshes = <FluffyMesh, _MeshBuffers>{};
  final _textures = <int, JSObject>{};
  Color? _color;
  List<FluffySocket>? _sockets;
  SocketFibers? _fibers;
  int _canvasPixels = 32;
  int _readbackPixels = 0;
  JSUint8Array? _readback;

  static const _texture2D = 3553;
  static const _texture3D = 32879;
  static const _arrayBuffer = 34962;
  static const _elementArrayBuffer = 34963;

  static _WebCoat create(_Canvas canvas, _Gl gl) {
    canvas.width = canvas.height = 32;
    JSObject shader(int type, String source) {
      final handle = gl.createShader(type);
      gl.shaderSource(handle, source);
      gl.compileShader(handle);
      if (!(gl.getShaderParameter(handle, 35713) as JSBoolean).toDart) {
        final reason = gl.getShaderInfoLog(handle);
        gl.deleteShader(handle);
        throw StateError('Could not compile fluffy WebGL shader: $reason');
      }
      return handle;
    }

    final vertex = shader(35633, _vertexSource);
    final fragment = shader(35632, _fragmentSource);
    final program = gl.createProgram();
    gl.attachShader(program, vertex);
    gl.attachShader(program, fragment);
    gl.linkProgram(program);
    gl.deleteShader(vertex);
    gl.deleteShader(fragment);
    if (!(gl.getProgramParameter(program, 35714) as JSBoolean).toDart) {
      final reason = gl.getProgramInfoLog(program);
      gl.deleteProgram(program);
      throw StateError('Could not link fluffy WebGL shader: $reason');
    }
    final renderer = _WebCoat(canvas, gl, program);
    gl.useProgram(program);
    for (final (unit, name)
        in ['pile', 'eyeField', 'brushedPile', 'dyeRamp'].indexed) {
      gl.uniform1i(renderer._location(name), unit);
    }
    gl.enable(2929); // DEPTH_TEST
    gl.enable(3089); // SCISSOR_TEST
    gl.depthFunc(515); // LEQUAL
    gl.frontFace(2304); // CW after converting to the canvas Y axis
    gl.pixelStorei(3317, 1); // UNPACK_ALIGNMENT

    renderer._bindTexture(2, _texture3D, 9987, repeat: true);
    final roots = Uint8List.fromList(FiberTexture.rootMips.first);
    gl.texImage3D(_texture3D, 0, 33321, 64, 64, 64, 0, 6403, 5121, roots.toJS);
    gl.generateMipmap(_texture3D);
    return renderer;
  }

  JSObject? _location(String name) =>
      _uniforms.putIfAbsent(name, () => gl.getUniformLocation(program, name));

  void _bindTexture(int unit, int target, int minification,
      {bool repeat = false}) {
    gl.activeTexture(33984 + unit);
    gl.bindTexture(
        target, _textures.putIfAbsent(unit, () => gl.createTexture()));
    gl.texParameteri(target, 10241, minification);
    gl.texParameteri(target, 10240, 9729);
    if (!repeat) {
      gl.texParameteri(target, 10242, 33071);
      gl.texParameteri(target, 10243, 33071);
    }
  }

  void _updateTextures(
      List<FluffySocket> sockets, SocketFibers? fibers, Color color) {
    if (_fibers != fibers || !_textures.containsKey(0)) {
      _bindTexture(0, _texture2D, 9986, repeat: true);
      final tile = fibers?.levels.first ?? Uint8List(128 * 128);
      gl.texImage2D(_texture2D, 0, 33321, 128, 128, 0, 6403, 5121, tile.toJS);
      gl.generateMipmap(_texture2D);
      _fibers = fibers;
    }
    if (_color != color) {
      _bindTexture(3, _texture2D, 9729);
      final ramp = DyeRamp(color).rgbaBytes();
      gl.texImage2D(_texture2D, 0, 32856, 96, 1, 0, 6408, 5121, ramp.toJS);
      _color = color;
    }
    if (!identical(_sockets, sockets)) {
      _bindTexture(1, _texture2D, 9729);
      final atlas = Uint8List(192 * 96);
      final regions = Float32List(8), sizes = Float32List(4);
      for (var eye = 0; eye < math.min(2, sockets.length); eye++) {
        final socket = sockets[eye];
        socket.copyTileTo(atlas, eye);
        regions.setAll(eye * 4, [
          socket.center.dx,
          socket.center.dy,
          socket.span,
          socket.hostDepth
        ]);
        sizes.setAll(eye * 2, [socket.width, socket.height]);
      }
      gl.texImage2D(_texture2D, 0, 33321, 192, 96, 0, 6403, 5121, atlas.toJS);
      gl.uniform4fv(_location('eyeRegion[0]'), regions.toJS);
      gl.uniform2fv(_location('eyeSize[0]'), sizes.toJS);
      _sockets = sockets;
    }
  }

  _MeshBuffers _meshBuffers(FluffyMesh mesh) {
    final cached = _meshes.remove(mesh);
    if (cached != null) return _meshes[mesh] = cached;

    // Keep nearby avatars and their marks available across alternating draws.
    if (_meshes.length == 8) {
      final oldest = _meshes.remove(_meshes.keys.first)!;
      gl.deleteVertexArray(oldest.body);
      gl.deleteVertexArray(oldest.strands);
      for (final buffer in oldest.buffers) {
        gl.deleteBuffer(buffer);
      }
    }

    final buffers = <JSObject>[];
    void buffer(int target, JSObject data) {
      final handle = gl.createBuffer();
      buffers.add(handle);
      gl.bindBuffer(target, handle);
      gl.bufferData(target, data, 35044); // STATIC_DRAW
    }

    void attributes(List<int> widths, int stride, {bool instanced = false}) {
      var offset = 0;
      for (final (index, width) in widths.indexed) {
        gl.enableVertexAttribArray(index);
        gl.vertexAttribPointer(index, width, 5126, false, stride, offset);
        if (instanced) gl.vertexAttribDivisor(index, 1);
        offset += width * 4;
      }
    }

    final body = gl.createVertexArray();
    gl.bindVertexArray(body);
    buffer(_arrayBuffer, Float32List.fromList(mesh.vertices).toJS);
    attributes(const [3, 3], 24);
    final indices = Uint32List(mesh.indices.length + mesh.bodyIndices.length)
      ..setAll(0, mesh.indices)
      ..setAll(mesh.indices.length, mesh.bodyIndices);
    buffer(_elementArrayBuffer, indices.toJS);
    final strands = gl.createVertexArray();
    gl.bindVertexArray(strands);
    buffer(_arrayBuffer, Float32List.fromList(mesh.roots).toJS);
    attributes(const [3, 3, 2], 32, instanced: true);
    return _meshes[mesh] = (body: body, strands: strands, buffers: buffers);
  }

  Uint8List render(
      FluffyStrands geometry,
      List<FluffySocket> sockets,
      SocketFibers? fibers,
      AvatarView view,
      Color color,
      Color ink,
      int pixels,
      double radius,
      double density) {
    // Draw in the lower-left corner, keeping the GPU buffers across changes
    // between the body and smaller marks.
    if (pixels > _canvasPixels) {
      canvas.width = canvas.height = pixels;
      _canvasPixels = pixels;
    }
    if (pixels != _readbackPixels) {
      _readbackPixels = pixels;
      _readback = null;
    }
    final mesh = geometry.mesh;
    final buffers = _meshBuffers(mesh);
    _updateTextures(sockets, fibers, color);
    final extent = geometry.extent;
    gl.uniform3f(_location('pivot'), geometry.center.dx, geometry.center.dy, 0);
    gl.uniform3f(_location('extent'), extent.x, extent.y, extent.z);
    gl.uniform1f(_location('radius'), radius);
    gl.uniform3f(_location('color'), color.r, color.g, color.b);
    gl.uniform3f(_location('ink'), ink.r, ink.g, ink.b);
    gl.uniform1f(_location('inkAlpha'), ink.a);
    final cy = math.cos(view.yaw), sy = math.sin(view.yaw);
    final cp = math.cos(view.pitch), sp = math.sin(view.pitch);
    final basis = Float32List.fromList(
        [cy, sy * sp, -sy * cp, 0, cp, sp, sy, -cy * sp, cy * cp]);
    gl.uniformMatrix3fv(_location('view'), false, basis.toJS);
    final detail = fluffyDetail(density);
    gl.uniform1i(_location('fewerReads'), detail.fewerReads ? 1 : 0);
    final shells = detail.shells;
    final drawn = detail.drawnShells;
    final fineSockets = detail.fineSockets;
    final passes = detail.strandPasses;
    gl.viewport(0, 0, pixels, pixels);
    gl.scissor(0, 0, pixels, pixels);
    gl.clear(16384 | 256); // Color and depth buffers
    gl.bindVertexArray(buffers.body);
    gl.enable(2884); // CULL_FACE
    final pass = _location('pass');
    gl.uniform1i(pass, 0);
    gl.drawElements(
        4,
        fineSockets ? mesh.bodyIndices.length : mesh.indices.length,
        5125,
        fineSockets ? 4 * mesh.indices.length : 0);
    gl.uniform1i(pass, 1);
    final shell = _location('shell');
    for (var layer = 1; layer <= drawn; layer++) {
      gl.uniform1f(shell, layer / shells);
      gl.drawElements(4, mesh.indices.length, 5125, 0);
    }
    gl.disable(2884);
    gl.bindVertexArray(buffers.strands);
    gl.uniform1i(pass, 2);
    gl.uniform1f(_location('strandWidth'), 8 / passes);
    gl.drawArraysInstanced(5, 0, 8, geometry.strandCount(density));
    final rowBytes = pixels * 4;
    final readback = _readback ??= Uint8List(rowBytes * pixels).toJS;
    gl.readPixels(0, 0, pixels, pixels, 6408, 5121, readback);
    if (gl.getError() != 0)
      throw StateError('Could not render fluffy WebGL coat');
    final bytes = readback.toDart;
    final topDown = Uint8List(bytes.length);
    for (var row = 0; row < pixels; row++) {
      topDown.setRange(row * rowBytes, (row + 1) * rowBytes, bytes,
          (pixels - 1 - row) * rowBytes);
    }
    return topDown;
  }
}
