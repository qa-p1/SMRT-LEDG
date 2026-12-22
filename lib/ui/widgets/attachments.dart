import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/device/photos.dart';
import '../../core/device/voice_notes.dart';
import '../../core/models/vault_entities.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/storage/vault_file_store.dart';
import '../../core/utils/date_helpers.dart';
import '../l10n/material.dart';
import '../theme/app_theme.dart';
import 'common_widgets.dart';
import 'sheet_parts.dart';

const _maxDocument = 5 * 1024 * 1024;

/// Lets the user take or choose a picture. Null when they backed out.
Future<Uint8List?> choosePhoto(BuildContext context) async {
  final sources = Photos.sources;
  final source = sources.length == 1
      ? sources.single
      : await showSmrtSheet<PhotoSource>(
          context: context,
          builder: (sheet) => _Choices(
            title: 'Add a photo',
            choices: [
              for (final s in sources)
                (
                  switch (s) {
                    PhotoSource.camera => LucideIcons.camera,
                    PhotoSource.gallery => LucideIcons.images,
                    PhotoSource.file => LucideIcons.folderOpen,
                  },
                  switch (s) {
                    PhotoSource.camera => 'Take a photo',
                    PhotoSource.gallery => 'Choose from photos',
                    PhotoSource.file => 'Choose a file',
                  },
                  () => Navigator.of(sheet).pop(s),
                ),
            ],
          ),
        );
  return source == null ? null : Photos.pick(source);
}

/// A photo or a PDF from another app, ready to be added. Null when it is something else, such as a
/// ledger file. It goes by what is in the file, since names are often wrong.
Future<NewAttachment?> attachmentOf(String fileName, Uint8List bytes) async {
  bool has(String text, [int at = 0]) =>
      bytes.length >= at + text.length && String.fromCharCodes(bytes, at, at + text.length) == text;
  if (has('%PDF')) {
    _checkSize(bytes);
    return NewAttachment(fileName: fileName, mimeType: 'application/pdf', type: 'document', bytes: bytes);
  }
  final isPhoto = has('\xff\xd8\xff') || has('PNG', 1) || has('WEBP', 8) ||
      has('ftyphei', 4) || has('ftypmif1', 4) || has('ftyphevc', 4);
  if (!isPhoto) return null;
  return NewAttachment(
    fileName: 'Bill ${AddAttachmentButtons._stamp()}.jpg',
    mimeType: 'image/jpeg',
    type: 'photo',
    bytes: await Photos.asJpeg(bytes),
  );
}

void _checkSize(Uint8List pdf) {
  if (pdf.length <= _maxDocument) return;
  throw const FormatException(
    'That PDF is larger than 5 MB. Your whole ledger is one file, so large documents would '
    'make every save slow.',
  );
}

class _Choices extends StatelessWidget {
  final String title;
  final List<(IconData, String, VoidCallback)> choices;
  const _Choices({required this.title, required this.choices});

  @override
  Widget build(BuildContext context) => SheetBody(
        title: title,
        children: [
          for (final (icon, label, onTap) in choices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon, size: 20, color: context.colors.brand),
              title: Text(label),
              onTap: onTap,
            ),
        ],
      );
}

/// Buttons that add a bill photo, a PDF or a voice note.
class AddAttachmentButtons extends StatelessWidget {
  final Future<void> Function(NewAttachment) onAdded;
  const AddAttachmentButtons({super.key, required this.onAdded});

  static String _stamp() => DateHelpers.isoDate.format(DateTime.now());

  Future<void> _photo(BuildContext context) => runWithFeedback(context, () async {
        final photo = await choosePhoto(context);
        if (photo == null) return;
        await onAdded(NewAttachment(
          fileName: 'Bill ${_stamp()}.jpg',
          mimeType: 'image/jpeg',
          type: 'photo',
          bytes: await Photos.asJpeg(photo),
        ));
      });

  Future<void> _pdf(BuildContext context) => runWithFeedback(context, () async {
        final file = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: const ['pdf'],
        );
        if (file == null) return;
        final bytes = await file.readAsBytes();
        await VaultFileStore.discardPickedCopy(file.path);
        _checkSize(bytes);
        await onAdded(NewAttachment(
          fileName: file.name,
          mimeType: 'application/pdf',
          type: 'document',
          bytes: bytes,
        ));
      });

  Future<void> _voice(BuildContext context) => runWithFeedback(context, () async {
        final sound = await showSmrtSheet<Uint8List>(
          context: context,
          maxDialogWidth: 420,
          builder: (_) => const VoiceRecorderSheet(),
        );
        if (sound == null || sound.isEmpty) return;
        await onAdded(NewAttachment(
          fileName: 'Voice note ${_stamp()}.aac',
          mimeType: VoiceNotes.mimeType,
          type: 'voice',
          bytes: sound,
        ));
      });

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: () => _photo(context),
            icon: const Icon(LucideIcons.camera, size: 15),
            label: const Text('Photo'),
          ),
          if (VoiceNotes.supported)
            OutlinedButton.icon(
              onPressed: () => _voice(context),
              icon: const Icon(LucideIcons.mic, size: 15),
              label: const Text('Voice note'),
            ),
          OutlinedButton.icon(
            onPressed: () => _pdf(context),
            icon: const Icon(LucideIcons.fileText, size: 15),
            label: const Text('PDF'),
          ),
        ],
      );
}

/// Records a voice note and returns the sound.
class VoiceRecorderSheet extends StatefulWidget {
  const VoiceRecorderSheet({super.key});

  @override
  State<VoiceRecorderSheet> createState() => _VoiceRecorderSheetState();
}

class _VoiceRecorderSheetState extends State<VoiceRecorderSheet> {
  final _voice = VoiceNotes();
  final _watch = Stopwatch();
  Timer? _tick;
  String? _problem;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      if (!await _voice.start()) {
        _problem = 'The microphone is not allowed. You can allow it for SMRT Ledger in Settings.';
      } else {
        _watch.start();
        _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
          if (_watch.elapsed >= VoiceNotes.maxLength) {
            _keep();
          } else {
            setState(() {});
          }
        });
      }
    } catch (e) {
      _problem = 'Recording did not start: $e';
    }
    if (mounted) setState(() {});
  }

  Future<void> _keep() async {
    if (_stopping) return;
    _stopping = true;
    _tick?.cancel();
    final sound = await _voice.stop();
    if (mounted) Navigator.of(context).pop(sound);
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_voice.dispose());
    super.dispose();
  }

  static String _time(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SheetBody(
      title: 'Voice note',
      subtitle: 'Kept inside your encrypted file. Up to ${VoiceNotes.maxLength.inMinutes} minutes.',
      children: [
        if (_problem != null)
          SheetNote(_problem!, warning: true, icon: LucideIcons.micOff)
        else ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.mic, size: 22, color: c.debit),
              const SizedBox(width: 10),
              Text(_time(_watch.elapsed), style: SmrtTheme.numeric(size: 30, color: c.inkPrimary)),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _watch.isRunning && !_stopping ? _keep : null,
              icon: const Icon(LucideIcons.check, size: 16),
              label: const Text('Stop and keep'),
            ),
          ),
        ],
      ],
    );
  }
}

/// One attachment: a thumbnail for a photo, a play button for a voice note.
class AttachmentTile extends StatefulWidget {
  final String fileName;
  final String type;
  final Uint8List bytes;
  final VoidCallback? onExport;
  final VoidCallback? onRemove;

  const AttachmentTile({
    super.key,
    required this.fileName,
    required this.type,
    required this.bytes,
    this.onExport,
    this.onRemove,
  });

  @override
  State<AttachmentTile> createState() => _AttachmentTileState();
}

class _AttachmentTileState extends State<AttachmentTile> {
  bool _playing = false;

  @override
  void dispose() {
    if (_playing) unawaited(VoiceNotes.stopPlaying());
    super.dispose();
  }

  Future<void> _togglePlay() => runWithFeedback(context, () async {
        if (_playing) {
          await VoiceNotes.stopPlaying();
        } else {
          await VoiceNotes.play(widget.bytes, onFinished: () {
            if (mounted) setState(() => _playing = false);
          });
        }
        if (mounted) setState(() => _playing = !_playing);
      });

  void _view() => showDialog<void>(
        context: context,
        builder: (dCtx) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(
                child: InteractiveViewer(
                  maxScale: 6,
                  child: Center(child: Image.memory(widget.bytes, fit: BoxFit.contain)),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(dCtx),
                    icon: const Icon(LucideIcons.x, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isVoice = widget.type == 'voice';
    final onTap = switch (widget.type) {
      'photo' => _view,
      'voice' when VoiceNotes.supported => _togglePlay,
      _ => widget.onExport,
    };
    return Material(
      color: Colors.transparent,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 44,
            height: 44,
            color: c.surfaceSubtle,
            child: widget.type == 'photo'
                ? Image.memory(widget.bytes, fit: BoxFit.cover, cacheWidth: 132)
                : Icon(
                    isVoice
                        ? (_playing ? LucideIcons.square : LucideIcons.play)
                        : LucideIcons.fileText,
                    size: 18,
                    color: c.brand,
                  ),
          ),
        ),
        title: PlainText(widget.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(DateHelpers.formatBytes(widget.bytes.length)),
        onTap: onTap,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.onExport != null)
              IconButton(
                tooltip: 'Save or share',
                onPressed: widget.onExport,
                icon: const Icon(LucideIcons.share2, size: 16),
              ),
            if (widget.onRemove != null)
              IconButton(
                tooltip: 'Remove',
                onPressed: widget.onRemove,
                icon: Icon(LucideIcons.trash2, size: 16, color: c.debit),
              ),
          ],
        ),
      ),
    );
  }
}

/// The photos, voice notes and PDFs of a saved entry.
class EntryAttachments extends StatelessWidget {
  final String entryId;
  final bool canAdd;
  const EntryAttachments({super.key, required this.entryId, this.canAdd = true});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final files = ctrl.getAttachmentsForVoucher(entryId);
    final canAdd = this.canAdd && ctrl.canCreate;
    if (files.isEmpty && !canAdd) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        Text('PHOTOS & VOICE NOTES', style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 6),
        for (final a in files)
          AttachmentTile(
            key: ValueKey(a.id),
            fileName: a.fileName,
            type: a.attachmentType,
            bytes: base64Decode(a.dataBase64),
            onExport: ctrl.canExport
                ? () => runWithFeedback(context, () => ctrl.exportAttachment(a))
                : null,
            onRemove: !ctrl.canDelete
                ? null
                : () async {
                    final ok = await confirmAction(
                      context,
                      title: 'Remove ${a.fileName}?',
                      message: 'It is hidden from the entry. The audit log keeps a note of it.',
                      action: 'Remove',
                      danger: true,
                    );
                    if (ok && context.mounted) {
                      await runWithFeedback(context, () => ctrl.deleteEntryAttachment(a.id));
                    }
                  },
          ),
        if (canAdd) ...[
          const SizedBox(height: 6),
          AddAttachmentButtons(onAdded: (a) => ctrl.addEntryAttachments(entryId, [a])),
        ],
      ],
    );
  }
}

/// A square that shows a picture and lets the user change or remove it. Used for a party's photo,
/// the logo and the signature.
class PictureField extends StatelessWidget {
  final String label;
  final String base64;
  final ValueChanged<String> onChanged;

  /// Keeps a see-through background, for a logo or signature.
  final bool asPng;
  final double width;

  const PictureField({
    super.key,
    required this.label,
    required this.base64,
    required this.onChanged,
    this.asPng = false,
    this.width = 84,
  });

  Future<void> _choose(BuildContext context) => runWithFeedback(context, () async {
        final photo = await choosePhoto(context);
        if (photo == null) return;
        onChanged(base64Encode(
          asPng ? await Photos.asPng(photo) : await Photos.asJpeg(photo, maxSide: 320),
        ));
      });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        Semantics(
          button: true,
          label: tr(base64.isEmpty ? 'Add $label' : 'Change $label'),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _choose(context),
            child: Container(
              width: width,
              height: 84,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                // A signature or dark logo has to stay visible in the dark theme.
                color: base64.isEmpty || !asPng ? c.surfaceSubtle : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.border),
              ),
              child: base64.isEmpty
                  ? Icon(LucideIcons.imagePlus, size: 22, color: c.inkSecondary)
                  : Image.memory(
                      base64Decode(base64),
                      fit: asPng ? BoxFit.contain : BoxFit.cover,
                      gaplessPlayback: true,
                    ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        base64.isEmpty
            ? Text(label, style: Theme.of(context).textTheme.bodySmall)
            : InkWell(
                onTap: () => onChanged(''),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text('Remove', style: TextStyle(fontSize: 12, color: c.debit)),
                ),
              ),
      ],
    );
  }
}
