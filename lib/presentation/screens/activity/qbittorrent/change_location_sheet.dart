import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/extensions/context_extensions.dart';
import '../../../../domain/models/qbittorrent/qbittorrent_models.dart';
import '../../../l10n/labels.dart';
import '../../../widgets/operation_feedback.dart';

import '../providers/torrent_file_providers.dart';

class ChangeLocationSheet extends ConsumerStatefulWidget {
  final Torrent torrent;

  const ChangeLocationSheet({super.key, required this.torrent});

  /// Opens the move form. Explicit Cancel remains available while idle;
  /// route dragging is disabled so an in-flight request cannot lose its result.
  static Future<void> show(BuildContext context, Torrent torrent) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        enableDrag: false,
        showDragHandle: false,
        backgroundColor: Colors.transparent,
        builder: (_) => ChangeLocationSheet(torrent: torrent),
      );

  @override
  ConsumerState<ChangeLocationSheet> createState() =>
      _ChangeLocationSheetState();
}

class _ChangeLocationSheetState extends ConsumerState<ChangeLocationSheet> {
  late TextEditingController _controller;
  final _formKey = GlobalKey<FormState>();
  bool _isSubmitting = false;
  Object? _submissionError;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.torrent.savePath);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    if (_formKey.currentState!.validate()) {
      setState(() {
        _isSubmitting = true;
        _submissionError = null;
      });
      try {
        await ref.read(torrentActionProvider.notifier).setTorrentLocation([
          widget.torrent.hash,
        ], _controller.text);
        if (mounted) {
          final messenger = ScaffoldMessenger.of(context);
          final message = context.l10n.operationMoveAccepted;
          Navigator.pop(context);
          messenger.showSnackBar(
            SnackBar(content: Text(message), backgroundColor: Colors.green),
          );
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _isSubmitting = false;
            _submissionError = e;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(torrentActionProvider);
    if (_isSubmitting) {
      return PopScope(
        canPop: false,
        child: OperationFeedback(
          compact: true,
          message: context.l10n.operationSendingMove('qBittorrent'),
          details: [
            context.l10n.operationMoveFrom(widget.torrent.savePath),
            context.l10n.operationMoveTo(_controller.text),
            context.l10n.operationMoveServerNote,
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.l10n.torrentChangeSaveLocation,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.torrentChangeSaveLocationWarning,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: Colors.orange),
            ),
            const SizedBox(height: 24),
            Form(
              key: _formKey,
              child: TextFormField(
                controller: _controller,
                decoration: InputDecoration(
                  labelText: context.l10n.torrentNewLocation,
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.folder),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return context.l10n.torrentEnterValidPath;
                  }
                  return null;
                },
              ),
            ),
            if (_submissionError case final error?) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  context.l10n.torrentMoveFailed(
                    describeError(error, context.l10n),
                  ),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(context.l10n.commonCancel),
                ),
                const SizedBox(width: 16),
                ElevatedButton(
                  onPressed: _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(context.l10n.torrentMove),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
