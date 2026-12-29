import 'dart:io';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wanderer/components/base/wanderer_photo.dart';
import 'package:wanderer/components/base/wanderer_segmented_control.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/services/trail_export_service.dart';
import 'package:wanderer/util/timeline.dart';

/// Hands a finished export to the user. Returns false if they backed out.
typedef ExportHandler = Future<bool> Function(TrailExport export, Rect? origin);

/// Replace the system dialogs in widget tests. Always null in production.
@visibleForTesting
ExportHandler? debugSaveExport;
@visibleForTesting
ExportHandler? debugShareExport;

/// Replaces the thumbnail images in widget tests, where the image cache has no
/// folder. Always null in production.
@visibleForTesting
Widget Function(String photo)? debugExportPhotoBuilder;

/// Lets the user save [trail] as a file or send it to another app.
Future<void> showTrailExportSheet(BuildContext context, Trail trail) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _TrailExportSheet(trail: trail),
  );
}

class _TrailExportSheet extends ConsumerStatefulWidget {
  final Trail trail;

  const _TrailExportSheet({required this.trail});

  @override
  ConsumerState<_TrailExportSheet> createState() => _TrailExportSheetState();
}

class _TrailExportSheetState extends ConsumerState<_TrailExportSheet> {
  final _buttonsKey = GlobalKey();
  final _cancelToken = CancelToken();
  ExportFormat _format = ExportFormat.gpx;

  /// Positions in [_allPhotos].
  final Set<int> _selected = {};
  bool _summitBook = false;
  bool _busy = false;
  bool _failed = false;

  Trail get _trail => widget.trail;

  bool get _isUploaded =>
      _trail.id.isNotEmpty && !isUnsyncedState(_trail.syncState);

  /// The copies on this device if there are any, as for display.
  List<String> get _allPhotos =>
      _trail.localPhotos.isNotEmpty ? _trail.localPhotos : _trail.photos;

  @override
  void dispose() {
    _cancelToken.cancel();
    super.dispose();
  }

  Future<void> _export(ExportHandler hand, {String? doneText}) async {
    final l10n = AppLocalizations.of(context)!;
    final toasts = ref.read(toastProvider.notifier);
    final online = ref.read(onlineStatusProvider);
    final locale = Localizations.localeOf(context);
    final user = ref.read(authProvider).value;
    final box = _buttonsKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    final category =
        ref
            .read(categoryProvider)
            .value
            ?.firstWhereOrNull((category) => category.id == _trail.category) ??
        _trail.expand?.category;

    setState(() {
      _busy = true;
      _failed = false;
    });
    TrailExport? export;
    try {
      export = await TrailExportService(ref.read(apiProvider)).export(
        _trail,
        format: _format,
        photos: [
          if (_photosAvailable(online))
            for (final (index, photo) in _allPhotos.indexed)
              if (_selected.contains(index)) photo,
        ],
        summitBook: _summitBook && online,
        photoFolder: l10n.photos,
        summitBookName: l10n.summit_book,
        // A recording that isn't uploaded yet has no author attached.
        author:
            _trail.expand?.author?.preferredUsername ??
            (_isUploaded ? null : user?.preferredUsername),
        category: category?.displayName(locale),
        cancelToken: _cancelToken,
      );
      // Closed while the file was being made.
      if (!mounted) return;
      if (!await hand(export, origin)) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (doneText != null) {
        toasts.add(
          ToastMessage(
            type: ToastType.success,
            icon: FontAwesomeIcons.check,
            text: doneText,
          ),
        );
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      debugPrint('trail_export_sheet: exporting "${_trail.id}" failed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
      });
    } finally {
      await export?.dispose();
    }
  }

  bool _photosAvailable(bool online) =>
      _trail.localPhotos.isNotEmpty || online && _trail.photos.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final online = ref.watch(onlineStatusProvider);
    // Loads the names for [_export].
    ref.watch(categoryProvider);
    final onSurface = theme.colorScheme.onSurface;
    final hint = theme.textTheme.bodySmall?.copyWith(
      color: onSurface.withValues(alpha: 0.6),
    );

    final label = theme.textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: onSurface,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: AbsorbPointer(
            absorbing: _busy,
            // Loads only the thumbnails in view.
            child: CustomScrollView(
              shrinkWrap: true,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  sliver: SliverList.list(
                    children: [
                      Text(
                        l10n.export_trail,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 16),
                      WandererSegmentedControl<ExportFormat>(
                        name: 'format',
                        label: l10n.export_format,
                        initialValue: _format,
                        onChanged: (format) =>
                            setState(() => _format = format ?? _format),
                        segments: [
                          for (final format in ExportFormat.values)
                            WandererSegment(value: format, label: format.label),
                        ],
                      ),
                      if (_allPhotos.isNotEmpty || _isUploaded) ...[
                        const SizedBox(height: 16),
                        Text(l10n.export_include, style: label),
                        Text(l10n.export_zip_hint, style: hint),
                      ],
                      if (_isUploaded)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.summit_book),
                          subtitle: online ? null : Text(l10n.needs_connection),
                          value: _summitBook && online,
                          onChanged: online
                              ? (value) =>
                                    setState(() => _summitBook = value ?? false)
                              : null,
                        ),
                      if (_allPhotos.isNotEmpty) _photosHeader(l10n, online),
                    ],
                  ),
                ),
                if (_photosAvailable(online))
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    sliver: SliverGrid.builder(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 100,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                          ),
                      itemCount: _allPhotos.length,
                      itemBuilder: (context, index) => _thumbnail(l10n, index),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_failed) ...[
                Text(
                  l10n.error_exporting_trail,
                  style: TextStyle(color: Colors.red.shade400),
                ),
                const SizedBox(height: 16),
              ],
              if (_busy) ...[
                const LinearProgressIndicator(minHeight: 2),
                const SizedBox(height: 16),
              ],
              _buttons(l10n, onSurface),
            ],
          ),
        ),
      ],
    );
  }

  Widget _photosHeader(AppLocalizations l10n, bool online) {
    final count = _allPhotos.length;
    final available = _photosAvailable(online);
    final all = _selected.length == count;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      enabled: available,
      title: Text(l10n.photos),
      subtitle: Text(
        available
            ? l10n.selected_of_total(_selected.length, count)
            : l10n.needs_connection,
      ),
      trailing: available
          ? TextButton(
              onPressed: () => setState(() {
                _selected.clear();
                if (!all) _selected.addAll([for (var i = 0; i < count; i++) i]);
              }),
              child: Text(all ? l10n.deselect_all : l10n.select_all),
            )
          : null,
    );
  }

  Widget _thumbnail(AppLocalizations l10n, int index) {
    final photo = _allPhotos[index];
    final isLocal = _trail.localPhotos.isNotEmpty;
    final url = isLocal
        ? null
        : _trail.getFileUrl(
            ref.watch(authProvider).value?.serverUrl ?? '',
            photo,
            thumb: '600x0',
          );
    return ExportThumbnail(
      label: '${l10n.photos} ${index + 1}/${_allPhotos.length}',
      selected: _selected.contains(index),
      onTap: () => setState(() {
        if (!_selected.remove(index)) _selected.add(index);
      }),
      image: isVideoFile(photo)
          ? null
          : debugExportPhotoBuilder != null
          ? debugExportPhotoBuilder!(photo)
          : isLocal
          ? WandererPhoto.file(photo, errorBuilder: _brokenPhoto)
          : WandererPhoto.network(url!, errorBuilder: _brokenPhoto),
    );
  }

  static Widget _brokenPhoto(BuildContext _) =>
      const Center(child: FaIcon(FontAwesomeIcons.image, size: 24));

  Widget _buttons(AppLocalizations l10n, Color onSurface) => Row(
    key: _buttonsKey,
    children: [
      Expanded(
        child: OutlinedButton.icon(
          onPressed: _busy
              ? null
              : () => _export(
                  debugSaveExport ?? _saveExport,
                  doneText: l10n.export_saved,
                ),
          icon: FaIcon(FontAwesomeIcons.floppyDisk, size: 14, color: onSurface),
          label: Text(l10n.save, style: TextStyle(color: onSurface)),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: ElevatedButton.icon(
          onPressed: _busy
              ? null
              : () => _export(debugShareExport ?? _shareExport),
          icon: const FaIcon(FontAwesomeIcons.shareNodes, size: 14),
          label: Text(l10n.share),
        ),
      ),
    ],
  );
}

/// A photo that can be ticked. Without an [image] it is a video.
@visibleForTesting
class ExportThumbnail extends StatelessWidget {
  final String label;
  final Widget? image;
  final bool selected;
  final VoidCallback onTap;

  const ExportThumbnail({
    super.key,
    required this.label,
    required this.image,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: label,
      checked: selected,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: selected
                    ? Border.all(color: colors.onSurface, width: 3)
                    : null,
              ),
              child:
                  image ??
                  const Center(child: FaIcon(FontAwesomeIcons.film, size: 24)),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? colors.onSurface : Colors.black38,
                  border: Border.all(
                    color: selected ? colors.surface : Colors.white,
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? FaIcon(
                        FontAwesomeIcons.check,
                        size: 11,
                        color: colors.surface,
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> _saveExport(TrailExport export, Rect? _) async {
  final path = await FilePicker.saveFile(
    fileName: export.name,
    bytes: await export.file.readAsBytes(),
  );
  if (Platform.isIOS) {
    // file_picker leaves the copy it hands to the system in the app's folder.
    final directory = await getApplicationDocumentsDirectory();
    final copy = File(p.join(directory.path, export.name));
    if (await copy.exists()) await copy.delete();
  }
  return path != null;
}

Future<bool> _shareExport(TrailExport export, Rect? origin) async {
  // iPads anchor the share menu to the buttons.
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [XFile(export.file.path, mimeType: export.mimeType)],
      sharePositionOrigin: origin,
    ),
  );
  return result.status != ShareResultStatus.dismissed;
}
