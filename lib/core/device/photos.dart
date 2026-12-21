import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../storage/vault_file_store.dart';

enum PhotoSource { camera, gallery, file }

/// Photos for bills, parties, the logo and the signature.
///
/// They end up only inside the encrypted file. The phone's own picker hands a photo over as a
/// temporary file; that copy is deleted as soon as it has been read.
class Photos {
  static bool get onPhone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  static List<PhotoSource> get sources =>
      onPhone ? PhotoSource.values : const [PhotoSource.file];

  /// The chosen picture as it is, or null when nothing was chosen. Replaceable in tests.
  static Future<Uint8List?> Function(PhotoSource source) pick = _pick;

  static Future<Uint8List?> _pick(PhotoSource source) async {
    if (source == PhotoSource.file) {
      final picked = await FilePicker.pickFile(type: FileType.image);
      if (picked == null) return null;
      final bytes = await picked.readAsBytes();
      await VaultFileStore.discardPickedCopy(picked.path);
      return bytes;
    }
    final photo = await ImagePicker().pickImage(
      source: source == PhotoSource.camera ? ImageSource.camera : ImageSource.gallery,
      requestFullMetadata: false,
    );
    if (photo == null) return null;
    final bytes = await photo.readAsBytes();
    await VaultFileStore.discardPickedCopy(photo.path);
    return bytes;
  }

  /// A small JPEG, no longer than [maxSide] pixels: a phone photo of a bill goes from several MB to
  /// a few hundred KB, and the file has to be encrypted again on every save.
  static Future<Uint8List> asJpeg(Uint8List photo, {int maxSide = 1600}) async {
    final image = await _decode(photo, maxSide);
    try {
      // JPEG has no transparency; without a white page behind it a PNG would turn black.
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src)
        ..drawImage(image, ui.Offset.zero, ui.Paint());
      final flat = await recorder.endRecording().toImage(image.width, image.height);
      final pixels = (await flat.toByteData())!;
      final (width, height) = (flat.width, flat.height);
      flat.dispose();
      return await compute(_encodeJpeg, (pixels.buffer, width, height));
    } finally {
      image.dispose();
    }
  }

  /// A small PNG, which keeps the see-through background of a logo or signature.
  static Future<Uint8List> asPng(Uint8List photo, {int maxSide = 600}) async {
    final image = await _decode(photo, maxSide);
    try {
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  static Future<ui.Image> _decode(Uint8List photo, int maxSide) async {
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(photo),
        getTargetSize: (w, h) => w <= maxSide && h <= maxSide
            ? const ui.TargetImageSize()
            : w >= h
                ? ui.TargetImageSize(width: maxSide)
                : ui.TargetImageSize(height: maxSide),
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (_) {
      throw const FormatException('That file is not a picture this device can read.');
    }
  }
}

Uint8List _encodeJpeg((ByteBuffer pixels, int width, int height) p) => img.encodeJpg(
      img.Image.fromBytes(
        width: p.$2,
        height: p.$3,
        bytes: p.$1,
        numChannels: 4,
        order: img.ChannelOrder.rgba,
      ),
      quality: 72,
    );
