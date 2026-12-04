import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:wanderer/components/base/wanderer_photo.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// A reusable photo picker for attaching images to a record.
///
/// Follows the "wrapped externally in a [FormBuilderField]" pattern (like
/// [WandererRichTextEditor]) because it drives `ImagePicker` side effects and
/// owns the local file list. Emits newly-picked local file paths via
/// [onChanged]; already-uploaded [initialWebPhotos] are removable too, when a
/// caller supplies [onWebPhotosChanged].
class WandererPhotoPicker extends StatefulWidget {
  final String? label;

  /// Local file paths of images picked in this session (editable).
  final List<String> initialLocalPhotos;

  /// If supplied, the caller owns the live local selection. Read it again
  /// after native picking, since pending paths can arrive while it is open.
  final ValueGetter<List<String>>? readLocalPhotos;

  /// Checked at interaction time, including when an async pick returns.
  final ValueGetter<bool>? canEdit;

  /// Filenames of already-uploaded photos, resolved to a displayable URL via
  /// [resolveWebPhotoUrl]. Removable, unlike v1's read-only display.
  final List<String> initialWebPhotos;

  /// Resolves a web photo filename (from [initialWebPhotos]) to a displayable
  /// URL. Required whenever [initialWebPhotos] is non-empty.
  final String Function(String filename)? resolveWebPhotoUrl;

  /// Emits the current list of local file paths whenever it changes.
  final ValueChanged<List<String>> onChanged;
  final ValueChanged<String>? onLocalPhotoRemoved;

  /// Emits the remaining (non-removed) web photo filenames whenever the user
  /// removes one. Left null by callers that don't support server-photo
  /// removal (no remove action is shown on web photo thumbnails).
  final ValueChanged<List<String>>? onWebPhotosChanged;

  /// When set, each local photo shows an action (e.g. extract EXIF GPS) that
  /// invokes this callback with the photo's local file path. Left null by
  /// callers that don't need it (no button is shown).
  final void Function(String path)? onExifRequested;

  final String? initialThumbnailPhoto;
  final ValueChanged<String?>? onThumbnailChanged;

  /// Preferred cover when the selected local photo is removed. The result is
  /// ignored if it is no longer present or eligible.
  final String? Function(String removedPath)? coverFallbackOnLocalRemoval;

  final Set<String> generatedPreviews;

  const WandererPhotoPicker({
    super.key,
    this.label,
    this.initialLocalPhotos = const [],
    this.readLocalPhotos,
    this.canEdit,
    this.initialWebPhotos = const [],
    this.resolveWebPhotoUrl,
    required this.onChanged,
    this.onLocalPhotoRemoved,
    this.onWebPhotosChanged,
    this.onExifRequested,
    this.initialThumbnailPhoto,
    this.onThumbnailChanged,
    this.coverFallbackOnLocalRemoval,
    this.generatedPreviews = const {},
  });

  @override
  State<WandererPhotoPicker> createState() => _WandererPhotoPickerState();
}

class _WandererPhotoPickerState extends State<WandererPhotoPicker> {
  late List<String> _pickedPhotos = List.of(widget.initialLocalPhotos);
  late List<String> _webPhotos = List.of(widget.initialWebPhotos);

  late String? _thumbnailPhoto = widget.initialThumbnailPhoto;

  List<String> get _localPhotos =>
      widget.readLocalPhotos?.call() ?? _pickedPhotos;

  bool get _canEdit => mounted && (widget.canEdit?.call() ?? true);

  bool get _hasRealPhoto =>
      _localPhotos.isNotEmpty ||
      _webPhotos.any((photo) => !widget.generatedPreviews.contains(photo));

  bool _canCover(String photo) =>
      !_hasRealPhoto || !widget.generatedPreviews.contains(photo);

  void _selectCover(String? photo) {
    if (!_canEdit) return;
    setState(() => _thumbnailPhoto = photo);
    widget.onThumbnailChanged?.call(photo);
  }

  void _repairCover({String? preferredCover}) {
    final photos = [..._webPhotos, ..._localPhotos];
    if (_thumbnailPhoto != null &&
        photos.contains(_thumbnailPhoto) &&
        _canCover(_thumbnailPhoto!))
      return;
    if (preferredCover != null &&
        photos.contains(preferredCover) &&
        _canCover(preferredCover)) {
      _selectCover(preferredCover);
      return;
    }
    final eligible = photos.where(_canCover);
    _selectCover(eligible.isEmpty ? null : eligible.first);
  }

  void _removeWeb(String photo) {
    if (!_canEdit) return;
    final remaining = [..._webPhotos];
    if (!remaining.remove(photo)) return;
    setState(() => _webPhotos = remaining);
    widget.onWebPhotosChanged?.call(_webPhotos);
    _repairCover();
  }

  Future<void> _pick() async {
    if (!_canEdit) return;
    final picked = await ImagePicker().pickMultiImage();
    if (!_canEdit || picked.isEmpty) return;
    _changeLocalPhotos([..._localPhotos, ...picked.map((x) => x.path)]);
  }

  void _removeLocal(String path) {
    if (!_canEdit) return;
    final remaining = [..._localPhotos];
    if (!remaining.remove(path)) return;
    widget.onLocalPhotoRemoved?.call(path);
    _changeLocalPhotos(
      remaining,
      preferredCover: path == _thumbnailPhoto
          ? widget.coverFallbackOnLocalRemoval?.call(path)
          : null,
    );
  }

  void _reorderLocal(int oldIndex, int newIndex) {
    if (!_canEdit || oldIndex == newIndex) return;
    final updated = [..._localPhotos];
    final moved = updated.removeAt(oldIndex);
    updated.insert(newIndex, moved);
    _changeLocalPhotos(updated);
  }

  void _changeLocalPhotos(List<String> photos, {String? preferredCover}) {
    if (widget.readLocalPhotos == null) setState(() => _pickedPhotos = photos);
    widget.onChanged(photos);
    _repairCover(preferredCover: preferredCover);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final picker = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.label != null && widget.label!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              widget.label!,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        if (_localPhotos.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              AppLocalizations.of(context)!.reorder_photos_hint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final photo in _webPhotos)
              _Thumbnail(
                image: WandererPhoto.network(
                  widget.resolveWebPhotoUrl?.call(photo) ?? photo,
                ),
                isThumbnail: _thumbnailPhoto == photo,
                onThumbnail:
                    widget.onThumbnailChanged == null || !_canCover(photo)
                    ? null
                    : () => _selectCover(photo),
                onRemove: widget.onWebPhotosChanged == null
                    ? null
                    : () => _removeWeb(photo),
              ),
            for (final (i, path) in _localPhotos.indexed)
              _ReorderablePhoto(
                key: ValueKey(path),
                index: i,
                onReorder: _reorderLocal,
                child: _Thumbnail(
                  image: WandererPhoto.file(path),
                  onRemove: () => _removeLocal(path),
                  isThumbnail: _thumbnailPhoto == path,
                  onThumbnail: widget.onThumbnailChanged == null
                      ? null
                      : () => _selectCover(path),
                  onExif: widget.onExifRequested == null
                      ? null
                      : () => widget.onExifRequested!(path),
                ),
              ),
            _AddTile(onTap: _pick),
          ],
        ),
      ],
    );
    return widget.canEdit == null
        ? picker
        : AbsorbPointer(absorbing: !_canEdit, child: picker);
  }
}

/// Makes [child] both draggable (long-press) and a drop target, so photos in
/// the [Wrap] grid can be reordered by dragging one onto another — a
/// `ReorderableListView` only supports a linear list, not a wrapping grid.
class _ReorderablePhoto extends StatelessWidget {
  static const double _size = 96;
  final int index;
  final void Function(int oldIndex, int newIndex) onReorder;
  final Widget child;

  const _ReorderablePhoto({
    super.key,
    required this.index,
    required this.onReorder,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return DragTarget<int>(
      onWillAcceptWithDetails: (details) => details.data != index,
      onAcceptWithDetails: (details) => onReorder(details.data, index),
      builder: (context, candidateData, rejectedData) {
        final isTarget = candidateData.isNotEmpty;
        return AnimatedScale(
          scale: isTarget ? 1.08 : 1.0,
          duration: const Duration(milliseconds: 150),
          child: LongPressDraggable<int>(
            data: index,
            feedback: Opacity(
              opacity: 0.8,
              child: SizedBox(width: _size, height: _size, child: child),
            ),
            childWhenDragging: Opacity(opacity: 0.3, child: child),
            child: child,
          ),
        );
      },
    );
  }
}

class _Thumbnail extends StatelessWidget {
  static const double _size = 96;
  final Widget image;
  final VoidCallback? onRemove;
  final VoidCallback? onExif;
  final bool isThumbnail;
  final VoidCallback? onThumbnail;

  const _Thumbnail({
    required this.image,
    this.onRemove,
    this.onExif,
    this.isThumbnail = false,
    this.onThumbnail,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _size,
      height: _size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(borderRadius: BorderRadius.circular(6), child: image),
          if (onThumbnail != null)
            Positioned(
              bottom: 4,
              left: 4,
              child: Tooltip(
                message: isThumbnail
                    ? AppLocalizations.of(context)!.photo_cover
                    : AppLocalizations.of(context)!.photo_set_cover,
                child: _OverlayButton(
                  icon: isThumbnail
                      ? FontAwesomeIcons.solidStar
                      : FontAwesomeIcons.star,
                  onTap: onThumbnail!,
                ),
              ),
            ),
          if (onRemove != null)
            Positioned(
              top: 4,
              right: 4,
              child: _OverlayButton(
                icon: FontAwesomeIcons.xmark,
                onTap: onRemove!,
              ),
            ),
          if (onExif != null)
            Positioned(
              top: 4,
              left: 4,
              child: _OverlayButton(
                icon: FontAwesomeIcons.locationDot,
                onTap: onExif!,
              ),
            ),
        ],
      ),
    );
  }
}

class _OverlayButton extends StatelessWidget {
  final FaIconData icon;
  final VoidCallback onTap;

  const _OverlayButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 24,
        height: 24,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(child: FaIcon(icon, size: 16, color: Colors.white)),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  static const double _size = 96;
  final VoidCallback onTap;

  const _AddTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: _size,
        height: _size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: theme.colorScheme.outline),
          color: theme.inputDecorationTheme.fillColor,
        ),
        child: Center(
          child: FaIcon(
            FontAwesomeIcons.plus,
            size: 28,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}
