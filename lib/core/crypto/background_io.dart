import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Runs [work] beside the screen, so that the screen keeps moving.
Future<R> inBackground<R>(Future<R> Function() work) => Isolate.run(work);

// Level 4 packs a ledger nearly as small as the usual 6 in half the time.
Uint8List gzipBytes(Uint8List bytes) => Uint8List.fromList(GZipCodec(level: 4).encode(bytes));

Uint8List gunzipBytes(List<int> bytes) => Uint8List.fromList(gzip.decode(bytes));
