part of 'fluffy_webgl.dart';

@JS('document')
external _Document get document;
extension type _Document(JSObject _) implements JSObject {
  external _Canvas createElement(String tag);
}
extension type _Canvas(JSObject _) implements JSObject {
  external set width(int value);
  external set height(int value);
  external _Gl? getContext(String name);
  external void addEventListener(String type, JSFunction callback);
}
extension type _ContextLostEvent(JSObject _) implements JSObject {
  external void preventDefault();
}
extension type _Gl(JSObject _) implements JSObject {
  external JSObject createShader(int type);
  external void shaderSource(JSObject shader, String source);
  external void compileShader(JSObject shader);
  external JSAny? getShaderParameter(JSObject shader, int key);
  external JSAny? getProgramParameter(JSObject program, int key);
  external String? getShaderInfoLog(JSObject shader);
  external JSObject createProgram();
  external void attachShader(JSObject program, JSObject shader);
  external void linkProgram(JSObject program);
  external String? getProgramInfoLog(JSObject program);
  external void useProgram(JSObject program);
  external JSObject? getUniformLocation(JSObject program, String name);
  external void uniform1f(JSObject? location, double value);
  external void uniform1i(JSObject? location, int value);
  external void uniform3f(JSObject? location, double x, double y, double z);
  external void uniformMatrix3fv(
      JSObject? location, bool transpose, JSFloat32Array data);
  external JSObject createVertexArray();
  external void bindVertexArray(JSObject vao);
  external JSObject createBuffer();
  external void bindBuffer(int target, JSObject buffer);
  external void bufferData(int target, JSObject data, int usage);
  external void enableVertexAttribArray(int location);
  external void vertexAttribPointer(
      int location, int size, int type, bool norm, int stride, int offset);
  external void vertexAttribDivisor(int location, int divisor);
  external void enable(int capability);
  external void disable(int capability);
  external void frontFace(int direction);
  external void depthFunc(int function);
  external void clear(int mask);
  external void viewport(int x, int y, int width, int height);
  external void scissor(int x, int y, int width, int height);
  external bool isContextLost();
  external void deleteBuffer(JSObject buffer);
  external void deleteVertexArray(JSObject vao);
  external void deleteShader(JSObject shader);
  external void deleteProgram(JSObject program);
  external void drawElements(int mode, int count, int type, int offset);
  external void drawArrays(int mode, int first, int count);
  external void drawArraysInstanced(
      int mode, int first, int count, int instances);
  external void readPixels(int x, int y, int width, int height, int format,
      int type, JSUint8Array bytes);
  external int getError();
  external void activeTexture(int unit);
  external JSObject createTexture();
  external void deleteTexture(JSObject texture);
  external void bindTexture(int target, JSObject texture);
  external void texParameteri(int target, int key, int value);
  external void texImage2D(int target, int level, int internalformat, int width,
      int height, int border, int format, int type, JSUint8Array pixels);
  external void texImage3D(int target, int level, int internalformat, int width,
      int height, int depth, int border, int format, int type, JSObject pixels);
  external void generateMipmap(int target);
  external void pixelStorei(int name, int value);
  external void uniform4fv(JSObject? location, JSFloat32Array data);
  external void uniform2fv(JSObject? location, JSFloat32Array data);
}
