import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:form_builder_validators/form_builder_validators.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:wanderer/actions/confirm_discard_trail.dart';
import 'package:wanderer/actions/confirm_share_trails.dart';
import 'package:wanderer/actions/guard_online.dart';
import 'package:wanderer/components/base/visibility_picker.dart';
import 'package:wanderer/components/base/wanderer_rich_text_editor.dart';
import 'package:wanderer/components/base/wanderer_text_field.dart';
import 'package:wanderer/components/list/list_image_picker.dart';
import 'package:wanderer/components/list/list_trail_tile.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/object_share.dart';
import 'package:wanderer/models/trail_summary.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/list/list_save_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/routes/list_trail_picker_screen.dart';
import 'package:wanderer/util/image_cache.dart';
import 'package:wanderer/util/list/hidden_trails.dart';
import 'package:wanderer/util/share/trail_access.dart';

/// Edits [list], or creates a new one when it is null.
class ListEditScreen extends ConsumerStatefulWidget {
  final WandererList? list;

  const ListEditScreen({super.key, this.list});

  @override
  ConsumerState<ListEditScreen> createState() => _ListEditScreenState();
}

class _ListEditScreenState extends ConsumerState<ListEditScreen> {
  /// The server's limit for a list image.
  static const _maxImageBytes = 5 * 1024 * 1024;

  final _formKey = GlobalKey<FormBuilderState>();
  final _descriptionController = WandererRichTextEditorController();

  WandererList? get _list => widget.list;

  late final bool _initialPublic =
      _list?.public ?? ref.read(settingsProvider)?.privacy?.lists == 'public';
  late bool _public = _initialPublic;

  late final List<TrailSummary> _trails = [...?_list?.expand?.trails];
  late final List<String> _initialTrailIds = _trailIds;
  late final Set<String> _hiddenTrails = hiddenTrailIds(
    _list?.trails ?? const [],
    _initialTrailIds,
  );

  File? _newImage;
  bool _imageRemoved = false;
  bool _saving = false;

  List<String> get _trailIds => [for (final trail in _trails) trail.id];

  bool get _trailsChanged =>
      !const ListEquality<String>().equals(_trailIds, _initialTrailIds);

  bool get _hasUnsavedChanges =>
      _trailsChanged ||
      _newImage != null ||
      _imageRemoved ||
      _formKey.currentState?.isDirty == true;

  @override
  void initState() {
    super.initState();
    // Late, but they have to hold what the editor started with.
    _initialPublic;
    _initialTrailIds;
    _hiddenTrails;
  }

  ImageProvider? get _image {
    final newImage = _newImage;
    if (newImage != null) return FileImage(newImage);
    if (_imageRemoved) return null;
    final url = _list?.getFileUrl(
      ref.watch(authProvider).value?.serverUrl ?? '',
      _list?.avatar,
      thumb: '1200x0',
    );
    return url == null ? null : wandererImageProvider(url);
  }

  Future<void> _pickImage(AppLocalizations l10n) async {
    // Scaled down to what the list page shows; a camera photo would often be
    // over the limit.
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    if (picked == null) return;
    final file = File(picked.path);
    if (await file.length() > _maxImageBytes) {
      if (mounted) _toast(ToastType.error, l10n.list_image_too_large);
      return;
    }
    if (mounted) setState(() => _newImage = file);
  }

  void _removeImage() => setState(() {
    _newImage = null;
    _imageRemoved = _list?.avatar?.isNotEmpty ?? false;
  });

  void _toggleTrail(TrailSummary trail, bool selected) => setState(() {
    _trails.removeWhere((t) => t.id == trail.id);
    if (selected) _trails.add(trail);
  });

  void _moveTrail(int from, int to) =>
      setState(() => _trails.insert(to, _trails.removeAt(from)));

  void _leave(AppLocalizations l10n) {
    if (_saving) return;
    if (_hasUnsavedChanges) {
      confirmDiscardTrail(context, message: l10n.discard_list_confirm);
    } else {
      context.canPop() ? context.pop() : context.go('/list');
    }
  }

  Future<void> _save(AppLocalizations l10n) async {
    if (_saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_formKey.currentState?.saveAndValidate() != true) return;
    if (!guardOnline(ref, l10n)) return;
    final actorId = (await ref.read(authProvider.future))?.actorId;
    if (!mounted) return;
    if (actorId == null) {
      _toast(ToastType.error, l10n.error_saving_list);
      return;
    }

    final toPublish = _public
        ? [
            for (final trail in _trails)
              if (!trail.public && trail.summaryAuthorActorId == actorId)
                trail.id,
          ]
        : const <String>[];
    var publish = false;
    if (toPublish.isNotEmpty) {
      final answer = await _askToPublish(l10n, toPublish.length);
      if (answer == null || !mounted) return;
      publish = answer;
    }

    final missingAccess = await _askToShare(actorId, published: publish);
    if (missingAccess == null || !mounted) return;

    setState(() => _saving = true);
    try {
      final values = _formKey.currentState!.value;
      final name = (values['name'] as String).trim();
      final description =
          await _descriptionController.readHtml() ??
          values['description'] as String? ??
          '';
      final notifier = ref.read(listSaveProvider.notifier);
      if (publish) await notifier.publishTrails(toPublish);

      final list = _list;
      final String? createdId;
      if (list == null) {
        final created = await notifier.create(
          author: actorId,
          name: name,
          description: description,
          public: _public,
          trails: _trailIds,
          image: _newImage,
        );
        createdId = created.id;
      } else {
        await notifier.updateList(
          list.id,
          name: name,
          description: description,
          public: _public,
          trails: _trailsChanged
              ? mergeHiddenTrails(
                  original: list.trails,
                  hidden: _hiddenTrails,
                  visible: _trailIds,
                )
              : null,
          newImage: _newImage,
          removeImage: _imageRemoved,
        );
        createdId = null;
      }

      var shared = true;
      if (missingAccess.isNotEmpty) {
        try {
          await notifier.shareTrails(missingAccess);
        } catch (e) {
          debugPrint('list_edit_screen: sharing trails failed: $e');
          shared = false;
        }
      }

      if (!mounted) return;
      shared
          ? _toast(ToastType.success, l10n.list_saved_successfully)
          : _toast(ToastType.error, l10n.error_sharing_trails);
      if (createdId != null) {
        context.pushReplacement('/list/$createdId');
      } else {
        context.pop();
      }
    } catch (e) {
      debugPrint('list_edit_screen: saving failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(ToastType.error, l10n.error_saving_list);
    }
  }

  /// Offers to share the user's private trails that this edit adds with those
  /// who can open the list. Null to go back to editing.
  Future<List<MissingAccess>?> _askToShare(
    String actorId, {
    required bool published,
  }) async {
    final list = _list;
    if (list == null || published) return const [];
    final added = [
      for (final trail in _trails)
        if (!trail.public &&
            trail.summaryAuthorActorId == actorId &&
            !_initialTrailIds.contains(trail.id))
          trail.id,
    ];
    if (added.isEmpty) return const [];

    setState(() => _saving = true);
    final api = ref.read(apiProvider);
    final List<MissingAccess> missing;
    try {
      // Someone who only edits the list doesn't see who else it is shared
      // with, but its author can always open it.
      final author = list.expand?.author;
      missing = await findMissingAccess(
        api,
        readers: [
          if (author != null && author.id != actorId && author.isLocal)
            (id: author.id, iri: author.iri, name: author.username),
          for (final reader in localReaders(
            await fetchShares(api, ShareTarget.list, list.id),
          ))
            if (reader.id != actorId) reader,
        ],
        trailIds: added,
      );
    } catch (e) {
      debugPrint('list_edit_screen: checking access failed: $e');
      return const [];
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (missing.isEmpty) return const [];
    if (!mounted) return null;
    return switch (await confirmShareTrails(context, missing)) {
      null => null,
      true => missing,
      false => const [],
    };
  }

  /// Whether to make the user's [count] private trails public along with the
  /// list. Null to go back to editing.
  Future<bool?> _askToPublish(AppLocalizations l10n, int count) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(l10n.list_private_trails_confirm(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.keep_private),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.make_public),
          ),
        ],
      ),
    );
  }

  void _toast(ToastType type, String text) => ref
      .read(toastProvider.notifier)
      .add(
        ToastMessage(
          type: type,
          icon: type == ToastType.success
              ? FontAwesomeIcons.circleCheck
              : FontAwesomeIcons.circleExclamation,
          text: text,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;

    return PopScope(
      canPop: !_saving && !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave(l10n);
      },
      child: Scaffold(
        appBar: AppBar(
          scrolledUnderElevation: 0,
          leading: BackButton(onPressed: () => _leave(l10n)),
          title: Text(_list == null ? l10n.new_list : l10n.edit_list),
          actions: [
            IconButton(
              tooltip: l10n.save,
              icon: _saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const FaIcon(FontAwesomeIcons.floppyDisk, size: 18),
              onPressed: _saving ? null : () => _save(l10n),
            ),
          ],
        ),
        body: AbsorbPointer(
          absorbing: _saving,
          child: FormBuilder(
            key: _formKey,
            autovalidateMode: AutovalidateMode.onUnfocus,
            // For the PopScope above.
            onChanged: () => setState(() {}),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  sliver: SliverToBoxAdapter(child: _fields(theme, l10n)),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverReorderableList(
                    itemCount: _trails.length,
                    onReorderItem: _moveTrail,
                    proxyDecorator: (child, _, _) => Material(
                      color: theme.colorScheme.surface,
                      elevation: 4,
                      borderRadius: BorderRadius.circular(12),
                      child: child,
                    ),
                    itemBuilder: (context, index) =>
                        _trailRow(l10n, _trails[index], index),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _trails.isEmpty || _hiddenTrails.isNotEmpty
                        ? Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _hiddenTrails.isEmpty
                                  ? l10n.list_no_trails
                                  : l10n.list_hidden_trails(
                                      _hiddenTrails.length,
                                    ),
                              style: _hintStyle(theme),
                            ),
                          )
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  TextStyle? _hintStyle(ThemeData theme) => theme.textTheme.bodySmall?.copyWith(
    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
  );

  Widget _fields(ThemeData theme, AppLocalizations l10n) {
    final savedPublic = _list?.public ?? false;
    final federationHint = _public && !savedPublic
        ? l10n.public_federation_hint
        : !_public && savedPublic
        ? l10n.private_federation_hint
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListImagePicker(
          image: _image,
          onPick: () => _pickImage(l10n),
          onRemove: _removeImage,
        ),
        const SizedBox(height: 16),
        WandererTextField(
          name: 'name',
          initialValue: _list?.name ?? '',
          label: l10n.name,
          validator: (value) =>
              FormBuilderValidators.required<String>()(value?.trim()),
        ),
        const SizedBox(height: 12),
        FormBuilderField<String>(
          name: 'description',
          initialValue: _list?.description ?? '',
          builder: (field) => WandererRichTextEditor(
            label: l10n.description,
            initialValue: _list?.description ?? '',
            onChanged: field.didChange,
            controller: _descriptionController,
          ),
        ),
        const SizedBox(height: 12),
        VisibilityPicker(
          initialValue: _initialPublic,
          onChanged: (value) => setState(() => _public = value),
        ),
        if (federationHint != null) ...[
          const SizedBox(height: 8),
          Text(federationHint, style: _hintStyle(theme)),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(l10n.trail(2), style: theme.textTheme.titleMedium),
            ),
            TextButton.icon(
              icon: const FaIcon(FontAwesomeIcons.plus, size: 14),
              label: Text(l10n.list_add_trails),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ListTrailPickerScreen(
                    selected: _trailIds.toSet(),
                    onToggle: _toggleTrail,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_trails.length > 1)
          Text(l10n.list_reorder_trails_hint, style: _hintStyle(theme)),
        const Divider(),
      ],
    );
  }

  Widget _trailRow(AppLocalizations l10n, TrailSummary trail, int index) {
    // Press and hold anywhere on the row, as in the route editor.
    return ReorderableDelayedDragStartListener(
      key: ValueKey(trail.id),
      index: index,
      child: Material(
        type: MaterialType.transparency,
        child: ListTrailTile(
          trail: trail,
          trailing: IconButton(
            icon: const FaIcon(FontAwesomeIcons.xmark, size: 16),
            tooltip: l10n.remove,
            onPressed: () => _toggleTrail(trail, false),
          ),
        ),
      ),
    );
  }
}
