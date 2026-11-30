import 'dart:convert';
import 'dart:isolate';

const int isolateThreshold = 32 * 1024;

Future<Object?> decodeJson(String text) {
  if (text.length <= isolateThreshold) {
    return Future<Object?>.value(jsonDecode(text));
  }
  return Isolate.run<Object?>(() => jsonDecode(text));
}

T _parseText<T>(String text, T Function(Map<String, Object?> json) parse) {
  final decoded = jsonDecode(text);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('not a JSON object');
  }
  return parse(decoded);
}

Future<T> decodeModel<T>(
  String text,
  T Function(Map<String, Object?> json) parse,
) {
  if (text.length <= isolateThreshold) {
    return Future<T>.sync(() => _parseText(text, parse));
  }
  return Isolate.run<T>(() => _parseText(text, parse));
}
