int? readInt(Object? v) {
  if (v is int) return v;
  if (v is double) {
    if (!v.isFinite) return null;
    return v.truncate();
  }
  if (v is String) {
    final trimmed = v.trim();
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(trimmed);
    if (asDouble == null || !asDouble.isFinite) return null;
    return asDouble.truncate();
  }
  return null;
}

double? readDouble(Object? v) {
  if (v is num) {
    final asDouble = v.toDouble();
    if (!asDouble.isFinite) return null;
    return asDouble;
  }
  if (v is String) {
    final asDouble = double.tryParse(v.trim());
    if (asDouble == null || !asDouble.isFinite) return null;
    return asDouble;
  }
  return null;
}

bool? readBool(Object? v) {
  if (v is bool) return v;
  if (v is int) {
    if (v == 0) return false;
    if (v == 1) return true;
    return null;
  }
  if (v is double) {
    if (v == 0.0) return false;
    if (v == 1.0) return true;
    return null;
  }
  if (v is String) {
    if (v == '0' || v == 'false') return false;
    if (v == '1' || v == 'true') return true;
  }
  return null;
}

String? readString(Object? v) {
  if (v is String) return v;
  if (v is int) return v.toString();
  if (v is double) {
    if (!v.isFinite) return null;
    return v.toString();
  }
  return null;
}

Map<String, Object?>? readMap(Object? v) {
  if (v is! Map) return null;
  final out = <String, Object?>{};
  for (final key in v.keys) {
    out[key.toString()] = v[key];
  }
  return out;
}

List<T> readList<T>(Object? v, T Function(Map<String, Object?>) parse) {
  if (v is! List) return <T>[];
  final out = <T>[];
  for (final entry in v) {
    final map = readMap(entry);
    if (map != null) out.add(parse(map));
  }
  return out;
}

List<String> readStrings(Object? v) {
  if (v is! List) return <String>[];
  final out = <String>[];
  for (final entry in v) {
    final value = readString(entry);
    if (value != null) out.add(value);
  }
  return out;
}

List<int> readInts(Object? v) {
  if (v is! List) return <int>[];
  final out = <int>[];
  for (final entry in v) {
    final value = readInt(entry);
    if (value != null) out.add(value);
  }
  return out;
}

List<double> readDoubles(Object? v) {
  if (v is! List) return <double>[];
  final out = <double>[];
  for (final entry in v) {
    final value = readDouble(entry);
    if (value != null) out.add(value);
  }
  return out;
}

double? rate(int? prevCount, int? count, double? prevUp, double? up) {
  if (prevCount == null || count == null || prevUp == null || up == null) {
    return null;
  }
  if (up <= prevUp) return null;
  if (count < prevCount) return null;
  return (count - prevCount) / (up - prevUp);
}
