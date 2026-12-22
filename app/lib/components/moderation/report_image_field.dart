import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:wanderer/components/base/inline_error_line.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/util/moderation/report_image.dart';

typedef ReportImagePicker = Future<XFile?> Function(ImageSource source);

/// Asks the system for a photo. The size and quality limits make iOS hand over
/// HEIC photos as JPEG and keep photos far below what the server accepts.
Future<XFile?> pickReportImage(ImageSource source) => ImagePicker().pickImage(
  source: source,
  maxWidth: 2048,
  maxHeight: 2048,
  imageQuality: 85,
);

enum _PickProblem { type, size, cameraUnavailable, cameraDenied, failed }

/// The optional image of a report: choose it from the gallery or the camera,
/// check it, show it with its name and let it be removed.
class ReportImageField extends StatefulWidget {
  const ReportImageField({
    super.key,
    required this.image,
    required this.onChanged,
    required this.onBusyChanged,
    this.enabled = true,
    this.error,
    this.picker = pickReportImage,
    this.addFocusNode,
    this.removeFocusNode,
  });

  /// The image that passed the checks, if one is chosen.
  final ReportImage? image;
  final ValueChanged<ReportImage?> onChanged;

  /// Called while a photo is being chosen and checked.
  final ValueChanged<bool> onBusyChanged;
  final bool enabled;

  /// A refusal of the chosen image by the server, shown under it.
  final ReportFailure? error;

  /// Replaced in tests, which have no plugin.
  final ReportImagePicker picker;
  final FocusNode? addFocusNode;
  final FocusNode? removeFocusNode;

  @override
  State<ReportImageField> createState() => _ReportImageFieldState();
}

class _ReportImageFieldState extends State<ReportImageField> {
  bool _busy = false;
  bool _sheetOpen = false;
  _PickProblem? _problem;

  Future<void> _chooseSource() async {
    if (_busy || _sheetOpen) return;
    _sheetOpen = true;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => const _SourceSheet(),
    );
    _sheetOpen = false;
    if (!mounted) return;
    if (source == null) {
      widget.addFocusNode?.requestFocus();
      return;
    }
    await _pick(source);
  }

  Future<void> _pick(ImageSource source) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    widget.onBusyChanged(true);
    ReportImage? chosen;
    _PickProblem? problem;
    try {
      final file = await widget.picker(source);
      if (file != null) {
        chosen = await checkReportImage(File(file.path), name: file.name);
      }
    } on ReportException catch (e) {
      problem = e.failure == ReportFailure.imageSize
          ? _PickProblem.size
          : _PickProblem.type;
    } on PlatformException catch (e) {
      problem = switch (e.code) {
        'no_available_camera' => _PickProblem.cameraUnavailable,
        'camera_access_denied' => _PickProblem.cameraDenied,
        _ => _PickProblem.failed,
      };
    } on FileSystemException {
      problem = _PickProblem.failed;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = problem;
        });
        widget.onBusyChanged(false);
      }
    }
    if (!mounted) return;
    if (chosen != null) {
      widget.onChanged(chosen);
    } else {
      // The disabled button lost focus while the photo was prepared.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.addFocusNode?.requestFocus();
      });
    }
  }

  void _remove() {
    setState(() => _problem = null);
    widget.onChanged(null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.addFocusNode?.requestFocus();
    });
  }

  String _problemText(AppLocalizations l10n, _PickProblem problem) =>
      switch (problem) {
        _PickProblem.type => l10n.report_error_image_type,
        _PickProblem.size => l10n.report_error_image_size,
        _PickProblem.cameraUnavailable => l10n.report_image_camera_unavailable,
        _PickProblem.cameraDenied => l10n.report_image_camera_denied,
        _PickProblem.failed => l10n.report_image_failed,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final image = widget.image;

    if (image != null) {
      return _buildSelected(context, l10n, image);
    }

    final problem = _problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WandererButton(
          secondary: true,
          large: true,
          focusNode: widget.addFocusNode,
          onPressed: widget.enabled && !_busy ? _chooseSource : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const FaIcon(FontAwesomeIcons.image, size: 16),
              const SizedBox(width: 8),
              Flexible(child: Text(l10n.report_image_add)),
            ],
          ),
        ),
        if (_busy) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              l10n.report_image_preparing,
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
        if (problem != null) ...[
          const SizedBox(height: 8),
          InlineErrorLine(_problemText(l10n, problem), liveRegion: true),
        ],
        const SizedBox(height: 8),
        Text(
          l10n.report_image_hint,
          style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
        ),
      ],
    );
  }

  Widget _buildSelected(
    BuildContext context,
    AppLocalizations l10n,
    ReportImage image,
  ) {
    final theme = Theme.of(context);
    final serverError = widget.error;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ExcludeSemantics(
              child: Container(
                width: 64,
                height: 64,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Image.file(
                  File(image.path),
                  cacheWidth: 128,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => Center(
                    child: FaIcon(
                      FontAwesomeIcons.image,
                      size: 24,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                image.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            focusNode: widget.removeFocusNode,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: widget.enabled ? _remove : null,
            child: Semantics(
              label: l10n.report_image_remove_label(image.name),
              excludeSemantics: true,
              child: Text(l10n.report_image_remove),
            ),
          ),
        ),
        if (serverError != null)
          InlineErrorLine(
            _problemText(
              l10n,
              serverError == ReportFailure.imageSize
                  ? _PickProblem.size
                  : _PickProblem.type,
            ),
            liveRegion: true,
          ),
      ],
    );
  }
}

class _SourceSheet extends StatelessWidget {
  const _SourceSheet();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            minTileHeight: 56,
            leading: const FaIcon(FontAwesomeIcons.image, size: 18),
            title: Text(l10n.report_image_source_gallery),
            onTap: () => Navigator.of(context).pop(ImageSource.gallery),
          ),
          ListTile(
            minTileHeight: 56,
            leading: const FaIcon(FontAwesomeIcons.camera, size: 18),
            title: Text(l10n.report_image_source_camera),
            onTap: () => Navigator.of(context).pop(ImageSource.camera),
          ),
        ],
      ),
    );
  }
}
