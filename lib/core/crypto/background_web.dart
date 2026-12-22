import 'dart:typed_data';

import 'package:archive/archive.dart';

/// A browser has one thread for the page. Its own encryption already runs beside it.
Future<R> inBackground<R>(Future<R> Function() work) => work();

Uint8List gzipBytes(Uint8List bytes) => Uint8List.fromList(GZipEncoder().encode(bytes));

Uint8List gunzipBytes(List<int> bytes) => Uint8List.fromList(GZipDecoder().decodeBytes(bytes));
