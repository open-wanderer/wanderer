import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/actions/block_user.dart';
import 'package:wanderer/actions/guard_online.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/inline_error_line.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/components/base/wanderer_text_area.dart';
import 'package:wanderer/components/moderation/block_effects_list.dart';
import 'package:wanderer/components/moderation/report_category_group.dart';
import 'package:wanderer/components/moderation/report_image_field.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/services/block_service.dart';
import 'package:wanderer/services/report_service.dart';
import 'package:wanderer/theme/colors.dart';
import 'package:wanderer/util/format.dart';

/// Opens the report form for [target] and resolves to the block of its author
/// made from it, or null when none was. Offline, nothing opens and the offline
/// toast shows.
///
/// With [toastOnBlocked] a block made from the form is confirmed by a toast
/// once the form is closed, for screens that stay as they are.
Future<ViewerBlock?> openReport(
  BuildContext context,
  WidgetRef ref,
  ReportTarget target, {
  bool toastOnBlocked = false,
}) async {
  final l10n = AppLocalizations.of(context)!;
  if (!guardOnline(ref, l10n)) return null;
  final toasts = ref.read(toastProvider.notifier);
  final block = await context.push<ViewerBlock>('/report', extra: target);
  if (block != null && toastOnBlocked) {
    toasts.add(
      userBlockedToast(
        l10n,
        actorHandle(target.author.preferredUsername, target.author.domain),
      ),
    );
  }
  return block;
}

/// The name of the report action for [kind]: the menu item and the screen
/// title.
String reportTitle(AppLocalizations l10n, ReportKind kind) => switch (kind) {
  ReportKind.trail => l10n.report_trail,
  ReportKind.list => l10n.report_list,
  ReportKind.summitLog => l10n.report_summit_log,
  ReportKind.comment => l10n.report_comment,
  ReportKind.actor => l10n.report_profile,
};

enum _Stage { form, sent }

/// Why blocking the author from the sent report did not go through.
enum _BlockProblem { failed, limit }

/// Below this much height under the app bar the footer scrolls with the form
/// instead of staying pinned, so a landscape phone or an open keyboard still
/// leaves room for the fields.
const _kPinnedFooterMinHeight = 480.0;

/// The share of the height under the app bar a pinned footer may take; a
/// long refusal scrolls inside it and leaves the button in place.
const _kPinnedFooterMaxShare = 0.45;

/// Number of characters left from which the counter shows.
const _kCounterFrom = 100;

class ReportScreen extends ConsumerStatefulWidget {
  const ReportScreen({
    super.key,
    required this.target,
    this.imagePicker = pickReportImage,
  });

  final ReportTarget target;

  /// Replaced in tests, which have no plugin.
  final ReportImagePicker imagePicker;

  @override
  ConsumerState<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends ConsumerState<ReportScreen> {
  final _categoryFocus = {
    for (final category in ReportCategory.values)
      category: FocusNode(debugLabel: 'report category ${category.name}'),
  };
  final _categoryGroup = GlobalKey(debugLabel: 'report category group');
  final _commentFocus = FocusNode(debugLabel: 'report comment');
  final _commentError = GlobalKey(debugLabel: 'report comment error');
  final _sendFocus = FocusNode(debugLabel: 'send report');
  final _imageAddFocus = FocusNode(debugLabel: 'report image add');
  final _imageRemoveFocus = FocusNode(debugLabel: 'report image remove');
  final _leadFocus = FocusNode(debugLabel: 'report sent');
  final _doneFocus = FocusNode(debugLabel: 'report done');
  final _blockFocus = FocusNode(debugLabel: 'report block');

  /// The account that opened the form; a report goes out only for it.
  late final String? _accountId;

  /// The height the keyboard covers and the size of the screen, to notice the
  /// keyboard opening and the phone turning.
  double _keyboardInset = 0;
  Size? _screenSize;

  CancelToken? _sendToken;
  CancelToken? _hostToken;

  _Stage _stage = _Stage.form;
  bool _sending = false;
  bool _blocking = false;
  _BlockProblem? _blockProblem;

  ReportCategory? _category;
  bool _categoryMissing = false;
  String _comment = '';
  ReportFailure? _commentFailure;
  ReportFailure? _footerFailure;

  ReportImage? _image;
  bool _imageBusy = false;

  /// The server refused the chosen image.
  ReportFailure? _imageFailure;

  /// The server a report could also go to; empty until the lookup answers
  /// with one.
  String _forwardHost = '';
  bool _forward = false;

  @override
  void initState() {
    super.initState();
    _accountId = ref.read(authProvider).value?.id;
    _lookUpForwardHost();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final size = MediaQuery.sizeOf(context);
    final lessRoom = inset > _keyboardInset || size != _screenSize;
    _keyboardInset = inset;
    _screenSize = size;
    if (lessRoom && _commentFailure != null && _commentFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealCommentError(),
      );
    }
  }

  @override
  void dispose() {
    _sendToken?.cancel();
    _hostToken?.cancel();
    for (final node in _categoryFocus.values) {
      node.dispose();
    }
    _commentFocus.dispose();
    _sendFocus.dispose();
    _imageAddFocus.dispose();
    _imageRemoveFocus.dispose();
    _leadFocus.dispose();
    _doneFocus.dispose();
    _blockFocus.dispose();
    super.dispose();
  }

  bool get _authorIsRemote {
    final domain = widget.target.author.domain;
    if (domain == null || domain.isEmpty) return false;
    final serverHost = Uri.tryParse(
      ref.read(authProvider).value?.serverUrl ?? '',
    )?.host;
    return domain.toLowerCase() != serverHost?.toLowerCase();
  }

  Future<void> _lookUpForwardHost() async {
    if (!_authorIsRemote) return;
    final token = _hostToken = ref
        .read(apiProvider.notifier)
        .sessionBoundCancelToken();
    final host = await ReportService(ref.read(apiProvider))
        .forwardHost(widget.target.kind, widget.target.id, cancelToken: token);
    if (!mounted || host.isEmpty) return;
    setState(() => _forwardHost = host);
  }

  /// Moves focus to [node] once the form has been rebuilt with its inputs
  /// enabled again, and scrolls it into view. [from] names a widget around
  /// [node] to scroll to instead, for a message that stands above the input.
  void _focusAndReveal(FocusNode? node, {GlobalKey? from}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || node == null || node.context == null) return;
      node.requestFocus();
      Scrollable.ensureVisible(from?.currentContext ?? node.context!);
      if (node == _commentFocus) {
        // Behind the focus change, and so behind the field's own scroll to its
        // caret, which would win where the two do not fit together.
        scheduleMicrotask(() {
          WidgetsBinding.instance
            ..addPostFrameCallback((_) => _revealCommentError())
            ..ensureVisualUpdate();
        });
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Scrolls just far enough to show the error under the comment. The field
  /// itself keeps only its caret in view when the keyboard opens, which leaves
  /// the error behind it.
  void _revealCommentError() {
    final error = _commentError.currentContext;
    if (!mounted || error == null || _commentFailure == null) return;
    Scrollable.ensureVisible(
      error,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  void _close() {
    if (_blocking) return;
    context.pop();
  }

  Future<void> _block() async {
    final l10n = AppLocalizations.of(context)!;
    if (!guardOnline(ref, l10n)) {
      _focusAndReveal(_blockFocus);
      return;
    }
    final accountId = ref.read(authProvider).value?.id;
    if (accountId == null || accountId != _accountId) {
      _close();
      return;
    }

    setState(() {
      _blocking = true;
      _blockProblem = null;
    });
    final result = await requestBlock(
      ProviderScope.containerOf(context, listen: false),
      widget.target.author.id,
      accountId: accountId,
    );
    if (!mounted) return;
    switch (result.outcome) {
      case BlockOutcome.done:
        ref.read(contentRefreshProvider.notifier).reload();
        context.pop(result.block);
      case BlockOutcome.superseded:
        setState(() => _blocking = false);
        _close();
      case BlockOutcome.failed:
        setState(() {
          _blocking = false;
          _blockProblem = _BlockProblem.failed;
        });
        _focusAndReveal(_blockFocus);
      case BlockOutcome.limit:
        setState(() {
          _blocking = false;
          _blockProblem = _BlockProblem.limit;
        });
        _focusAndReveal(_doneFocus);
    }
  }

  String _failureText(AppLocalizations l10n, ReportFailure failure) =>
      switch (failure) {
        ReportFailure.duplicate => l10n.report_error_duplicate,
        ReportFailure.rateLimited => l10n.report_error_rate_limited,
        ReportFailure.unavailable => l10n.report_error_unavailable,
        ReportFailure.ownContent => l10n.report_error_own,
        ReportFailure.commentLong => l10n.report_error_comment_long(
          kMaxReportCommentLength,
        ),
        ReportFailure.commentRequired => l10n.report_error_comment_required,
        ReportFailure.imageType => l10n.report_error_image_type,
        ReportFailure.imageSize => l10n.report_error_image_size,
        ReportFailure.generic => l10n.report_error_generic,
      };

  Future<void> _send() async {
    final l10n = AppLocalizations.of(context)!;
    final category = _category;
    final commentMissing = _comment.trim().isEmpty;

    setState(() {
      _footerFailure = null;
      _imageFailure = null;
      _categoryMissing = category == null;
      _commentFailure = commentMissing ? ReportFailure.commentRequired : null;
    });
    if (category == null) {
      _focusAndReveal(
        _categoryFocus[ReportCategory.values.first],
        from: _categoryGroup,
      );
      return;
    }
    if (commentMissing) {
      _focusAndReveal(_commentFocus);
      return;
    }

    if (!guardOnline(ref, l10n)) {
      _focusAndReveal(_sendFocus);
      return;
    }
    final accountId = ref.read(authProvider).value?.id;
    if (accountId == null || accountId != _accountId) {
      _close();
      return;
    }

    final token = _sendToken = ref
        .read(apiProvider.notifier)
        .sessionBoundCancelToken();
    setState(() => _sending = true);
    try {
      await ReportService(ref.read(apiProvider)).send(
        ReportInput(
          kind: widget.target.kind,
          id: widget.target.id,
          category: category,
          comment: _comment,
          image: _image,
          forward: _forwardHost.isNotEmpty && _forward,
        ),
        cancelToken: token,
      );
      if (!mounted) return;
      _showSent();
    } on ReportException catch (e) {
      if (!mounted) return;
      _showFailure(e.failure);
    } on DioException catch (e) {
      if (!mounted) return;
      if (CancelToken.isCancel(e) &&
          ref.read(authProvider).value?.id != accountId) {
        _close();
        return;
      }
      _showFailure(ReportFailure.generic);
    }
  }

  void _showFailure(ReportFailure failure) {
    switch (failure) {
      case ReportFailure.commentLong || ReportFailure.commentRequired:
        setState(() {
          _sending = false;
          _commentFailure = failure;
        });
        _focusAndReveal(_commentFocus);
      case ReportFailure.imageType || ReportFailure.imageSize:
        setState(() {
          _sending = false;
          _imageFailure = failure;
        });
        _focusAndReveal(_image == null ? _sendFocus : _imageRemoveFocus);
      case ReportFailure.duplicate:
        setState(() {
          _sending = false;
          _footerFailure = failure;
        });
        _focusAndReveal(_categoryFocus[_category]);
      case _:
        setState(() {
          _sending = false;
          _footerFailure = failure;
        });
        _focusAndReveal(_sendFocus);
    }
  }

  void _showSent() {
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _sending = false;
      _stage = _Stage.sent;
    });
    _focusAndReveal(_leadFocus);
    SemanticsService.sendAnnouncement(
      View.of(context),
      '${l10n.report_sent_title}. ${l10n.report_sent_lead}',
      Directionality.of(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final media = MediaQuery.of(context);
    final heightUnderAppBar =
        media.size.height -
        media.padding.top -
        kToolbarHeight -
        media.viewInsets.bottom;
    final footerInline = heightUnderAppBar < _kPinnedFooterMinHeight;
    final footer = _buildFooter(
      context,
      l10n,
      media,
      pinned: !footerInline,
      maxHeight: heightUnderAppBar * _kPinnedFooterMaxShare,
    );

    return PopScope(
      canPop: !_blocking,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const BackButtonIcon(), onPressed: _close),
          title: Text(
            _stage == _Stage.sent
                ? l10n.report_sent_title
                : reportTitle(l10n, widget.target.kind),
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: footerInline,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ..._stage == _Stage.form
                    ? _formChildren(context, l10n)
                    : _sentChildren(context, l10n),
                if (footerInline) ...[const SizedBox(height: 24), footer],
              ],
            ),
          ),
        ),
        bottomNavigationBar: footerInline ? null : footer,
      ),
    );
  }

  List<Widget> _formChildren(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final duplicate = _footerFailure == ReportFailure.duplicate;

    return [
      _TargetBox(target: widget.target),
      const SizedBox(height: 24),
      ReportCategoryGroup(
        key: _categoryGroup,
        value: _category,
        focusNodes: _categoryFocus,
        enabled: !_sending,
        error: _categoryMissing ? l10n.report_error_category_required : null,
        description: duplicate ? l10n.report_error_duplicate : null,
        onChanged: (category) => setState(() {
          _category = category;
          _categoryMissing = false;
          if (_footerFailure == ReportFailure.duplicate) _footerFailure = null;
        }),
      ),
      const SizedBox(height: 24),
      _buildComment(context, l10n),
      const SizedBox(height: 24),
      ReportImageField(
        image: _image,
        enabled: !_sending,
        error: _imageFailure,
        picker: widget.imagePicker,
        addFocusNode: _imageAddFocus,
        removeFocusNode: _imageRemoveFocus,
        onBusyChanged: (busy) => setState(() => _imageBusy = busy),
        onChanged: (image) => setState(() {
          _image = image;
          _imageFailure = null;
        }),
      ),
      const SizedBox(height: 24),
      Text(
        l10n.report_recipient,
        style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
      ),
      if (_forwardHost.isNotEmpty)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          minTileHeight: 56,
          value: _forward,
          onChanged: _sending
              ? null
              : (value) => setState(() => _forward = value ?? false),
          title: Text(l10n.report_forward_label(_forwardHost)),
          subtitle: Text(
            l10n.report_forward_hint(_forwardHost),
            style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
          ),
        ),
    ];
  }

  Widget _buildComment(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final remaining = kMaxReportCommentLength - _comment.length;
    final failure = _commentFailure;

    return Column(
      key: const ValueKey('report comment'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.report_comment_label,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Semantics(
          hint: remaining <= _kCounterFrom
              ? l10n.report_comment_remaining(math.max(remaining, 0))
              : null,
          child: WandererTextArea(
            name: 'comment',
            hint: l10n.report_comment_hint,
            minLines: 5,
            maxLines: 8,
            maxLength: kMaxReportCommentLength,
            textInputAction: TextInputAction.newline,
            focusNode: _commentFocus,
            disabled: _sending,
            onChanged: (value) => setState(() {
              _comment = value ?? '';
              _commentFailure = null;
            }),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          key: _commentError,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: failure == null
                  ? const SizedBox.shrink()
                  : InlineErrorLine(
                      _failureText(l10n, failure),
                      liveRegion: true,
                    ),
            ),
            if (remaining <= _kCounterFrom) ...[
              const SizedBox(width: 8),
              _Counter(remaining: remaining),
            ],
          ],
        ),
      ],
    );
  }

  /// Whether the sent stage offers to block the author.
  bool get _offersBlock => !widget.target.authorBlocked;

  List<Widget> _sentChildren(BuildContext context, AppLocalizations l10n) {
    final style = Theme.of(context).textTheme.bodyLarge;
    final author = widget.target.author;

    return [
      Focus(
        focusNode: _leadFocus,
        child: Text(l10n.report_sent_lead, style: style),
      ),
      if (_offersBlock) ...[
        const SizedBox(height: 16),
        Text(
          l10n.report_sent_block_lead(
            actorHandle(author.preferredUsername, author.domain),
          ),
          style: style,
        ),
        const SizedBox(height: 12),
        const BlockEffectsList(),
      ],
    ];
  }

  String? _footerErrorText(AppLocalizations l10n) {
    final failure = _footerFailure;
    if (failure != null) return _failureText(l10n, failure);
    return switch (_blockProblem) {
      _BlockProblem.failed => l10n.error_blocking_user,
      _BlockProblem.limit => l10n.error_blocking_user_limit(kMaxBlocks),
      null => null,
    };
  }

  Widget _buildFooter(
    BuildContext context,
    AppLocalizations l10n,
    MediaQueryData media, {
    required bool pinned,
    required double maxHeight,
  }) {
    final theme = Theme.of(context);
    final errorText = _footerErrorText(l10n);
    // A Scaffold leaves its bottom bar behind the keyboard.
    final bottom = pinned
        ? math.max(media.viewInsets.bottom, media.padding.bottom)
        : 0.0;

    final errorRegion = Semantics(
      liveRegion: true,
      container: true,
      child: errorText == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: InlineErrorLine(errorText),
            ),
    );
    final actions = <Widget>[
      if (_stage == _Stage.form) ...[
        if (_sending)
          Semantics(
            liveRegion: true,
            container: true,
            label: l10n.report_sending,
            child: const SizedBox(height: 1),
          ),
        WandererButton(
          primary: true,
          large: true,
          loading: _sending,
          disabled: _imageBusy,
          focusNode: _sendFocus,
          onPressed: _send,
          child: Text(l10n.report_send),
        ),
      ] else ...[
        if (_blocking)
          Semantics(
            liveRegion: true,
            container: true,
            label: l10n.blocking_user,
            child: const SizedBox(height: 1),
          ),
        WandererButton(
          primary: true,
          large: true,
          disabled: _blocking,
          focusNode: _doneFocus,
          onPressed: _close,
          child: Text(l10n.done),
        ),
        if (_offersBlock) ...[
          const SizedBox(height: 12),
          WandererButton(
            secondary: true,
            large: true,
            loading: _blocking,
            disabled: _blockProblem == _BlockProblem.limit,
            focusNode: _blockFocus,
            onPressed: _block,
            child: Text(l10n.block_user),
          ),
        ],
      ],
    ];

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pinned)
          Flexible(child: SingleChildScrollView(child: errorRegion))
        else
          errorRegion,
        ...actions,
      ],
    );

    return Container(
      key: const ValueKey('report footer'),
      decoration: BoxDecoration(
        color: pinned ? theme.colorScheme.surface : null,
        border: pinned
            ? Border(top: BorderSide(color: theme.colorScheme.outline))
            : null,
      ),
      padding: pinned
          ? EdgeInsets.fromLTRB(16, 16, 16, 16 + bottom)
          : EdgeInsets.zero,
      child: pinned
          ? ConstrainedBox(
              constraints: BoxConstraints(maxHeight: math.max(maxHeight, 0)),
              child: content,
            )
          : content,
    );
  }
}

class _TargetBox extends StatelessWidget {
  const _TargetBox({required this.target});

  final ReportTarget target;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final acct = actorHandle(
      target.author.preferredUsername,
      target.author.domain,
    );
    final secondaryStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
    );
    final name = target.kind == ReportKind.summitLog
        ? l10n.report_target_summit_log(target.title)
        : target.title;

    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.inputDecorationTheme.fillColor,
          border: Border.all(color: theme.colorScheme.outline),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            if (target.kind == ReportKind.actor)
              Row(
                children: [
                  ActorAvatar.fromActor(actor: target.author, radius: 16),
                  const SizedBox(width: 8),
                  Expanded(child: Text(acct, style: secondaryStyle)),
                ],
              )
            else
              Text(l10n.report_target_by(acct), style: secondaryStyle),
          ],
        ),
      ),
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.remaining});

  final int remaining;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final atLimit = remaining <= 0;
    final color = atLimit
        ? AppColors.errorText(theme.brightness)
        : theme.colorScheme.onSurface.withValues(alpha: 0.6);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (atLimit) ...[
          ExcludeSemantics(
            child: FaIcon(
              FontAwesomeIcons.circleExclamation,
              size: 14,
              color: color,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Text(
          l10n.report_comment_remaining(math.max(remaining, 0)),
          style: theme.textTheme.bodyMedium?.copyWith(color: color),
        ),
      ],
    );
  }
}
