import '../models/track.dart';

JsonMap object(Object? value) => switch (value) {
  final JsonMap map => map,
  final Map<Object?, Object?> map => {
    for (final entry in map.entries)
      if (entry.key case final String key) key: entry.value,
  },
  _ => const {},
};
List<Object?> array(Object? value) => value is List<Object?> ? value : const [];
String? string(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
num? number(Object? value) {
  final n = value is num
      ? value
      : value is String
      ? num.tryParse(value)
      : null;
  return n != null && n.isFinite ? n : null;
}

String? textOf(Object? value) {
  final map = object(value);
  final runs = array(map['runs'])
      .map((r) => string(object(r)['text']) ?? '')
      .join();
  return string(value) ?? string(map['simpleText']) ?? string(runs);
}

Iterable<Object?> fields(Object? value, String key) sync* {
  if (value is Map) {
    for (final entry in object(value).entries) {
      if (entry.key == key) yield entry.value;
      yield* fields(entry.value, key);
    }
  } else if (value is List) {
    for (final child in array(value)) {
      yield* fields(child, key);
    }
  }
}

Object? field(Object? value, String key) => fields(value, key).firstOrNull;
