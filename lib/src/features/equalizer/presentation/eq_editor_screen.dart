import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/preset_picker.dart';
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/domain/eq_workspace.dart';
import 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_top_bar.dart';
import 'package:navis/src/features/equalizer/presentation/eq_fader_bank.dart';
import 'package:navis/src/features/equalizer/presentation/eq_graph_editor.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/equalizer/presentation/eq_response_graph.dart';
import 'package:navis/src/routing/desktop_commands.dart'
    show usesAppleShortcutKeys;
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// The full-window editor route, pushed on the root navigator so it covers
/// the shell, the Settings pane and the Mini Player alike.
Route<void> eqEditorRoute({required bool reduceMotion}) =>
    _ReducedMotionPageRoute<void>(
      reduceMotion: reduceMotion,
      builder: (_) => const EqNoticeFrame(child: EqEditorScreen()),
    );

/// How long "Saved to {name}" stays up.
const Duration _kSavedNoticeDuration = Duration(seconds: 3);

/// [MaterialPageRoute] that opens and closes at once under Reduce Motion,
/// which Flutter's platform page transitions ignore. Read at push time.
class _ReducedMotionPageRoute<T> extends MaterialPageRoute<T> {
  new({required super.builder, required this.reduceMotion});

  final bool reduceMotion;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : super.reverseTransitionDuration;
}

enum _CloseChoice { keepEditing, keepDraft, discard }

/// The curve editor: graph, band inspector, exact number entry, Undo/Redo and
/// Save. Opened from the Equalizer page through `NavService.openEqualizerEditor`.
///
/// Inside the desktop Equalizer page (`onExit` set) it is the preset card's
/// content instead of a route: no Scaffold or PopScope, a footer in place of
/// Close/Save, and the session ends through [onExit].
class EqEditorScreen extends ConsumerStatefulWidget {
  const new({this.onExit, super.key});

  /// Ends an inline session; `refocus` puts focus back on the Edit button.
  final void Function({required bool refocus})? onExit;

  @override
  ConsumerState<EqEditorScreen> createState() => EqEditorScreenState();
}

/// Owns selection and temporary text input; persistent curves belong to Riverpod.
class EqEditorScreenState extends ConsumerState<EqEditorScreen> {
  EqController get controller => ref.read(equalizerProvider.notifier);
  AppLocalizations get l10n => AppLocalizations.of(context)!;
  int _activeBand = 0;
  String? _bandIdentity;
  final _graph = GlobalKey<EqGraphEditorState>();
  final _faderBank = GlobalKey<EqFaderBankState>();
  final _shortcutFocus = FocusNode(debugLabel: 'eq-inline-shortcuts');
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  String? _parameter;
  EqConfiguration? _numberBase;
  EqConfiguration? _numberPreview;
  int? _numberToken;
  int? _numberBand;
  int? _graphToken;
  bool _inputTouched = false;
  String? _inputError;
  late final AppLifecycleListener _lifecycle;
  late final EqController _owner;

  /// The workspace as it was when the editor opened, for the Close dialog and
  /// for Discard in a Resume Editing session. Taken from the first state seen.
  EqWorkspace? _opened;
  String? _openedId;
  bool _openedHadDraft = false;
  bool _closing = false;
  bool _panelExpanded = false;
  bool _exited = false;

  /// Set around the editor's own preset switches (Save as New, the Advanced
  /// copy, Discard) so the outside-switch exit does not fire for them.
  bool _selfSwitch = false;

  bool get _inline => widget.onExit != null;

  /// Idempotent: a footer tap and a workspace change can race.
  void _exit({required bool refocus}) {
    if (_exited) return;
    _exited = true;
    widget.onExit!(refocus: refocus);
  }

  void _snapshot(EqState value) {
    if (_opened != null) return;
    _opened = value.workspace;
    _openedId = value.workspaceId;
    _openedHadDraft = value.hasDraft(value.workspaceId);
  }

  @override
  void initState() {
    super.initState();
    _owner = controller;
    final value = ref.read(equalizerProvider).asData?.value;
    if (value != null) _snapshot(value);
    _lifecycle = AppLifecycleListener(onInactive: () => unawaited(_flush()));
  }

  Future<void> _flush() async {
    if (_parameter != null) await cancelNumber();
    await _owner.flushEdits();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    final token = _numberToken;
    if (token != null) unawaited(_owner.cancelPreview(token));
    unawaited(_owner.flushEdits());
    _input.dispose();
    _inputFocus.dispose();
    _shortcutFocus.dispose();
    super.dispose();
  }

  /// Whether the draft of the workspace the editor opened on differs from how
  /// it was at open. Saving (draft gone) or switching preset never counts, and
  /// `sameEqCurve` ignores `enabled`, so the enable switch never counts.
  bool _editedSinceOpen(EqState value) {
    final opened = _opened;
    if (opened == null ||
        value.workspaceId != _openedId ||
        !value.hasDraft(value.workspaceId)) {
      return false;
    }
    final now = value.workspace;
    if (now.mode != opened.mode) return true;
    return {...opened.curves.keys, ...now.curves.keys}.any((mode) {
      final a = opened.curves[mode];
      final b = now.curves[mode];
      return a == null || b == null || !sameEqCurve(a, b);
    });
  }

  /// Close, Back and Escape all land here. [answer] answers the dialog
  /// without showing it (diagnostics: `keep` = Keep Draft, `discard`).
  ///
  /// With [interactive] false (diagnostics) a needed dialog is never shown:
  /// no [answer] throws a [FormatException] instead of blocking.
  Future<void> requestClose({String? answer, bool interactive = true}) async {
    if (_closing) return;
    _closing = true;
    try {
      await _requestClose(answer, interactive);
    } finally {
      _closing = false;
    }
  }

  Future<void> _requestClose(String? answer, bool interactive) async {
    if (_parameter != null) {
      await cancelNumber();
      return;
    }
    // Ends an in-flight drag first, so it counts as an edit and is persisted.
    await controller.flushEdits();
    if (!mounted) return;
    if (_inline) {
      // No dialog: leaving keeps the draft; only `discard` drops all of it.
      if (answer == 'discard') await _discardDraft();
      if (mounted) _exit(refocus: true);
      return;
    }
    final value = ref.read(equalizerProvider).asData?.value;
    if (value != null && _editedSinceOpen(value)) {
      final choice = switch (answer) {
        'keep' => _CloseChoice.keepDraft,
        'discard' => _CloseChoice.discard,
        _ when interactive && answer == null => await _askClose(),
        _ => throw FormatException(
          'Closing the EQ editor with unsaved changes needs value keep or discard, not "$answer".',
        ),
      };
      if (!mounted || choice == _CloseChoice.keepEditing) return;
      if (choice == _CloseChoice.discard) await _discardSession();
      if (!mounted) return;
    }
    await controller.flushEdits();
    if (!mounted) return;
    // The editor's own route: a dialog opened on top meanwhile closes with it.
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    // A second close during the exit transition finds the route popped:
    // popUntil would then unwind every route below it.
    if (route == null || !route.isActive) return;
    navigator.popUntil((r) => r == route);
    navigator.pop();
  }

  Future<void> _discardDraft() async {
    _selfSwitch = true;
    try {
      await controller.discardChanges();
    } finally {
      _selfSwitch = false;
    }
  }

  /// The workspace changed under the editor (Now Playing quick EQ, diagnostics):
  /// end the session and keep the old preset's draft. Leaves focus alone.
  Future<void> _leaveForSwitch() async {
    await cancelNumber();
    await _owner.flushEdits();
    if (mounted) _exit(refocus: false);
  }

  /// Footer Done/Save paths end any open number entry first.
  Future<void> _settleForFooter() async {
    if (_parameter != null) await cancelNumber();
    _faderBank.currentState?.settleWheel();
    await _owner.flushEdits();
  }

  Future<void> _footerDone() async {
    await _settleForFooter();
    if (mounted) _exit(refocus: true);
  }

  /// Saves the edits over the selected user preset and says so ("Saved to
  /// Mine"); nothing is said when the save fails.
  Future<bool> _update() async {
    final notices = AppNoticeScope.maybeOf(context);
    final name = ref.read(equalizerProvider).requireValue.selected?.name;
    final message = name == null ? null : l10n.appearanceLooksSaved(name);
    final ok = await controller.updatePreset();
    if (ok && message != null) {
      notices?.show(message: message, duration: _kSavedNoticeDuration);
    }
    return ok;
  }

  Future<void> _footerSave() async {
    await _settleForFooter();
    if (!mounted) return;
    if (await _update() && mounted) _exit(refocus: true);
  }

  Future<void> _footerSaveAs() async {
    await _settleForFooter();
    if (!mounted) return;
    final before = ref.read(equalizerProvider).asData?.value.workspaceId;
    final name = await eqPromptName(
      context,
      controller.suggestedName(
        ref.read(equalizerProvider).requireValue.selected?.name ??
            l10n.eqCustom,
      ),
    );
    if (name == null || !mounted) return;
    // An external switch during the prompt already ended the session (inline);
    // the curve now is another preset's, so nothing may be saved under the name.
    if (ref.read(equalizerProvider).asData?.value.workspaceId != before) return;
    final notices = AppNoticeScope.maybeOf(context);
    final message = l10n.appearanceLooksSaved(name.trim());
    EqPreset? saved;
    _selfSwitch = true;
    try {
      saved = await controller.saveAs(name);
    } finally {
      _selfSwitch = false;
    }
    if (saved != null) {
      notices?.show(message: message, duration: _kSavedNoticeDuration);
    }
    if (!mounted) return;
    final after = ref.read(equalizerProvider).asData?.value.workspaceId;
    if (after != null && after != before) _exit(refocus: true);
  }

  Future<_CloseChoice> _askClose() async =>
      await showDialog<_CloseChoice>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.eqDiscardSessionTitle),
          content: Text(l10n.eqDiscardSessionBody),
          actions: [
            TextButton(
              key: const ValueKey('eq-close-keep-editing'),
              onPressed: () => Navigator.pop(context, _CloseChoice.keepEditing),
              child: Text(l10n.eqKeepEditing),
            ),
            TextButton(
              key: const ValueKey('eq-close-keep-draft'),
              onPressed: () => Navigator.pop(context, _CloseChoice.keepDraft),
              child: Text(l10n.eqKeepDraft),
            ),
            FilledButton(
              key: const ValueKey('eq-close-discard'),
              onPressed: () => Navigator.pop(context, _CloseChoice.discard),
              child: Text(l10n.eqDiscard),
            ),
          ],
        ),
      ) ??
      _CloseChoice.keepEditing;

  /// Back to how the workspace was at open. With no draft then, that is the
  /// saved preset. In a Resume Editing session the opened workspace is restored in
  /// one write (never via the saved preset, so the engine does not briefly play
  /// it), and its Undo history is cleared so the discarded edits cannot return.
  Future<void> _discardSession() async {
    final opened = _opened;
    if (!_openedHadDraft || opened == null) {
      await controller.discardChanges();
      return;
    }
    await controller.restoreWorkspace(opened);
  }

  int? _selected(EqState value) {
    if (value.configuration.filters.isEmpty) return null;
    final identity = '${value.workspaceId}:${value.configuration.mode.name}';
    return _bandIdentity == identity
        ? _activeBand.clamp(0, value.configuration.filters.length - 1)
        : 0;
  }

  void selectBand(int index) {
    if (_parameter != null) return;
    final value = ref.read(equalizerProvider).requireValue;
    if (index < 0 || index >= value.configuration.filters.length) return;
    setState(() {
      _activeBand = index;
      _bandIdentity = '${value.workspaceId}:${value.configuration.mode.name}';
    });
  }

  /// Simple and 10 Bands edit with faders; Advanced and Imported Fixed Bands
  /// keep the graph canvas.
  bool get usesFaders => _faderBank.currentState != null;

  void dragBand(int index, double dx, double dy, {bool cancel = false}) =>
      usesFaders
      ? _faderBank.currentState?.dragBy(index, dy, cancel: cancel)
      : _graph.currentState?.dragBand(index, dx, dy, cancel: cancel);

  /// A pointer drag still owns the graph session. A token that another edit
  /// (a mode switch, a Band On toggle) already ended is stale, not live.
  bool get _dragLive {
    final token = _graphToken;
    return token != null && controller.graphEditIsCurrent(token);
  }

  /// One ±[delta] dB step of the band as a single undo entry (the graph's
  /// `_step` pattern): the −/+ buttons, the keyboard and screen readers.
  void _stepGain(int index, double delta) {
    // A resting wheel session commits first (its token would read as a drag).
    _faderBank.currentState?.settleWheel();
    // Not while a pointer drag owns the session or a number is being typed.
    if (_parameter != null || _dragLive) return;
    final config = ref.read(equalizerProvider).requireValue.configuration;
    if (index < 0 || index >= config.filters.length) return;
    final filter = config.filters[index];
    if (!filter.usesGain) return;
    final gain = (((filter.gainDb + delta).clamp(-24, 24)) * 10).round() / 10;
    if (gain == filter.gainDb) return;
    selectBand(index);
    final filters = [...config.filters];
    filters[index] = filter.copyWith(gainDb: gain);
    _beginGraph();
    _updateGraph(config.copyWith(filters: filters));
    _endGraph();
  }

  /// Diagnostics: presses the panel's − or + for the selected band. False when
  /// a drag or a number entry owns the editor, so nothing was pressed.
  Future<bool> nudge({required bool up}) async {
    final value = ref.read(equalizerProvider).requireValue;
    final index = _selected(value);
    if (index == null || !usesFaders) {
      throw const FormatException('Nudge needs a fader mode and a band.');
    }
    if (_parameter != null || _dragLive) return false;
    _stepGain(index, up ? .5 : -.5);
    await controller.flushEdits();
    return true;
  }

  // Undo and Redo first commit a wheel session that is still waiting to rest,
  // so its edit is its own undo entry.
  // The controller no-ops when there is nothing to undo or redo, so the
  // shortcuts call these unconditionally: a live wheel has not committed yet.
  Future<void> _undo() {
    _graph.currentState?.settleWheel();
    _faderBank.currentState?.settleWheel();
    return controller.undo();
  }

  Future<void> _redo() {
    _graph.currentState?.settleWheel();
    _faderBank.currentState?.settleWheel();
    return controller.redo();
  }

  Future<void> flushGraphEdits() => controller.flushEdits();

  /// Null while no graph canvas is mounted (loading, or the fader modes).
  Future<Map<String, Object>?> profileGraph(int index) async {
    final graph = _graph.currentState;
    if (graph == null) return null;
    final result = await graph.profileDrag(index);
    await controller.flushEdits();
    return result;
  }

  void editNumber(String parameter) {
    // A second finger can reach a number field mid-drag: beginning a preview
    // would end the drag's session and strand its edits unsaved.
    if (_parameter != null || _dragLive) return;
    final value = ref.read(equalizerProvider).requireValue;
    final config = value.configuration;
    final index = _selected(value);
    final filter = index == null ? null : config.filters[index];
    if (parameter != EqParameter.preamp && filter == null) return;
    if ((parameter == EqParameter.frequency || parameter == EqParameter.q) &&
        config.mode != EqMode.advanced) {
      return;
    }
    if (parameter == EqParameter.gain && !filter!.usesGain) return;
    _graph.currentState?.settleWheel();
    _faderBank.currentState?.settleWheel();
    if (!const {
      EqParameter.frequency,
      EqParameter.gain,
      EqParameter.q,
      EqParameter.preamp,
    }.contains(parameter)) {
      return;
    }
    final number = switch (parameter) {
      EqParameter.frequency => filter!.frequencyHz,
      EqParameter.gain => filter!.gainDb,
      EqParameter.q => filter!.q,
      _ => config.preampDb,
    };
    setState(() {
      _parameter = parameter;
      _numberBase = config;
      _numberPreview = config;
      _numberBand = index;
      _numberToken = controller.beginPreview();
      _inputTouched = false;
      _inputError = null;
      _input.text = eqNumber(number, decimals: EqParameter.decimals(parameter));
    });
    if (parameter == EqParameter.preamp) {
      _graph.currentState?.revealOutputResponse();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _parameter != null) {
        _inputFocus.requestFocus();
        _input.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _input.text.length,
        );
      }
    });
  }

  EqConfiguration? _typedConfiguration() {
    if (!_inputTouched) return _numberBase;
    final number = double.tryParse(_input.text.trim().replaceAll(',', '.'));
    final (minimum, maximum) = EqParameter.range(_parameter!);
    if (number == null ||
        !number.isFinite ||
        number < minimum ||
        number > maximum) {
      return null;
    }
    final base = _numberBase!;
    if (_parameter == EqParameter.preamp) {
      return base.copyWith(preampDb: number);
    }
    final filters = [...base.filters];
    final filter = filters[_numberBand!];
    filters[_numberBand!] = switch (_parameter) {
      EqParameter.frequency => filter.copyWith(frequencyHz: number),
      EqParameter.gain => filter.copyWith(gainDb: number),
      _ => filter.copyWith(q: number),
    };
    return base.copyWith(filters: filters);
  }

  Future<void> typeNumber(String value) async {
    if (_parameter == null) return;
    // Reassigning identical text would reset the caret while typing.
    if (_input.text != value) _input.text = value;
    _inputTouched = true;
    final config = _typedConfiguration();
    setState(() {
      _inputError = config == null ? l10n.eqNumberInvalid : null;
      if (config != null) _numberPreview = config;
    });
    if (config != null) await controller.preview(config, _numberToken!);
  }

  void _nudgeNumber(int direction) {
    final valid = _typedConfiguration() ?? _numberPreview!;
    final filter = _numberBand == null ? null : valid.filters[_numberBand!];
    final value = switch (_parameter) {
      EqParameter.frequency => filter!.frequencyHz,
      EqParameter.gain => filter!.gainDb,
      EqParameter.q => filter!.q,
      _ => valid.preampDb,
    };
    final step = switch (_parameter) {
      EqParameter.frequency => 1.0,
      EqParameter.q => .001,
      _ => .01,
    };
    final (minimum, maximum) = EqParameter.range(_parameter!);
    unawaited(
      typeNumber((value + direction * step).clamp(minimum, maximum).toString()),
    );
  }

  Future<void> finishNumber() async {
    if (_parameter == null) return;
    final config = _typedConfiguration();
    if (config == null) {
      setState(() => _inputError = l10n.eqNumberInvalid);
      return;
    }
    final token = _numberToken!;
    if (!controller.previewIsCurrent(token)) {
      await cancelNumber();
      return;
    }
    _inputFocus.unfocus();
    if (_inline) _shortcutFocus.requestFocus();
    setState(() {
      _parameter = null;
      _numberPreview = null;
      _numberToken = null;
    });
    await controller.setConfiguration(config);
  }

  Future<void> cancelNumber() async {
    if (_parameter == null) return;
    final token = _numberToken!;
    _inputFocus.unfocus();
    if (_inline && mounted) _shortcutFocus.requestFocus();
    if (mounted) {
      setState(() {
        _parameter = null;
        _numberPreview = null;
        _numberToken = null;
      });
    }
    await controller.cancelPreview(token);
  }

  // `_owner`, not `controller`: a pointer still down when the editor leaves
  // (the page closes under a drag) ends its session after unmount.
  void _beginGraph() {
    _graph.currentState?.settleWheel();
    _faderBank.currentState?.settleWheel();
    _graphToken = _owner.beginGraphEdit();
  }

  void _updateGraph(EqConfiguration config) {
    final token = _graphToken;
    if (token != null) _owner.updateGraphEdit(token, config);
  }

  void _endGraph({bool cancel = false}) {
    final token = _graphToken;
    _graphToken = null;
    if (token != null) {
      unawaited(_owner.endGraphEdit(token, cancel: cancel));
    }
  }

  void _updateQ(int index, double q) {
    final current = ref.read(equalizerProvider).requireValue.configuration;
    if (index >= current.filters.length) return;
    final filters = [...current.filters];
    filters[index] = filters[index].copyWith(q: q);
    _updateGraph(current.copyWith(filters: filters));
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(equalizerProvider);
    final value = async.asData?.value;
    if (value != null) _snapshot(value);
    if (_inline) {
      ref.listen(equalizerProvider.select((a) => a.asData?.value.workspaceId), (
        previous,
        next,
      ) {
        if (next == null || next == previous || _selfSwitch || _exited) {
          return;
        }
        unawaited(_leaveForSwitch());
      });
      // The switch restarts the preview under a number entry: close the entry
      // visibly instead of letting Enter cancel silently.
      ref.listen(
        equalizerProvider.select((a) => a.asData?.value.configuration.enabled),
        (previous, next) {
          if (_parameter != null) unawaited(cancelNumber());
        },
      );
      return value == null
          ? const Center(child: CircularProgressIndicator())
          : _inlineWorkspace(value);
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(requestClose());
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: value == null
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(
                  builder: (context, constraints) =>
                      _workspace(value, wide: _wide(constraints.maxWidth)),
                ),
        ),
      ),
    );
  }

  bool _wide(double width) =>
      width >= 760 && MediaQuery.textScalerOf(context).scale(1) <= 1.4;

  static const _pagePadding = EdgeInsets.symmetric(horizontal: 16);

  Widget _workspace(EqState value, {required bool wide}) {
    final editing = _parameter != null;
    return Column(
      key: const ValueKey('eq-editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _topBar(value),
        Expanded(
          child: LayoutBuilder(
            builder: (context, outer) {
              final scale = MediaQuery.textScalerOf(context).scale(1);
              final sideBySide =
                  wide ||
                  (outer.maxWidth >= 640 &&
                      scale <= 1.4 &&
                      (outer.maxWidth >= kAdaptiveExpandedWidth ||
                          outer.maxHeight < outer.maxWidth * .75));
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: _pagePadding,
                    child: Column(
                      children: [EqNotices(value), const CastNextTrackHint()],
                    ),
                  ),
                  Expanded(
                    child: SafeArea(
                      top: false,
                      child: LayoutBuilder(
                        builder: (context, constraints) => _fader(value)
                            ? _faders(
                                value,
                                constraints,
                                sideBySide: sideBySide,
                              )
                            : sideBySide
                            ? Padding(
                                padding: _pagePadding.copyWith(bottom: 6),
                                child: _sideBySide(
                                  value,
                                  constraints.deflate(_pagePadding),
                                  wide: wide,
                                ),
                              )
                            : _stacked(value, constraints, editing: editing),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  bool _fader(EqState value) => switch (value.configuration.mode) {
    EqMode.simple || EqMode.tenBand => true,
    EqMode.advanced || EqMode.importedFixed => false,
  };

  Widget _faders(
    EqState value,
    BoxConstraints constraints, {
    required bool sideBySide,
    bool inline = false,
  }) {
    final config = value.configuration;
    final editing = _parameter != null;
    final selected = _selected(value);
    final colors = Theme.of(context).colorScheme;
    final strip = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(NavisRadius.lg),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(NavisRadius.lg),
        child: EqResponseGraph(
          key: const ValueKey('eq-fader-strip'),
          configuration: _numberPreview ?? config,
          sampleRate:
              value.application?.responseSampleRate ??
              value.application?.sampleRate ??
              48000,
          height: 72,
          showCaption: false,
        ),
      ),
    );
    final hint = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(
        inline ? l10n.eqFaderHintDesktop : l10n.eqFaderHint,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: colors.onSurfaceVariant),
      ),
    );
    final bank = EqFaderBank(
      key: _faderBank,
      configuration: _numberPreview ?? config,
      selected: selected,
      enabled: !editing,
      onSelect: selectBand,
      onBegin: _beginGraph,
      onChanged: _updateGraph,
      onCommit: _endGraph,
      onCancel: () => _endGraph(cancel: true),
      onStep: _stepGain,
      desktop: inline,
      onEditValue: inline
          ? (index) {
              selectBand(index);
              editNumber(EqParameter.gain);
            }
          : null,
    );
    final panel = editing
        ? _numberEditor(dense: inline || constraints.maxHeight < 360)
        : EqFaderPanel(
            showStepper: !inline,
            configuration: config,
            selected: selected,
            onUpdateBand: _updateBand,
            onStep: (delta) {
              if (selected != null) _stepGain(selected, delta);
            },
            onEdit: editNumber,
            onEditAdvanced: () => unawaited(_advanced()),
          );
    if (inline) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          strip,
          hint,
          SizedBox(height: 300 * math.min(scale, 1.3), child: bank),
          const SizedBox(height: 8),
          panel,
        ],
      );
    }
    final short = constraints.maxHeight < 320;
    // The strip and hint stay while typing (the editor only disables the bank)
    // and give way to the bank in short panes, which includes a phone with the
    // keyboard up.
    final showStrip = !(sideBySide ? short : constraints.maxHeight < 480);
    if (sideBySide) {
      final panelWidth = math
          .min(360, math.max(300, constraints.maxWidth * .34))
          .toDouble();
      return Padding(
        padding: _pagePadding.copyWith(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showStrip) ...[strip, hint],
                  Expanded(child: bank),
                ],
              ),
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: panelWidth,
              child: SingleChildScrollView(child: panel),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: _pagePadding.copyWith(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showStrip) ...[strip, hint],
          Expanded(child: bank),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .5),
            child: SingleChildScrollView(child: panel),
          ),
        ],
      ),
    );
  }

  Widget _graphEditor(EqState value, {required bool compact}) {
    final editing = _parameter != null;
    return EqGraphEditor(
      key: _graph,
      configuration: _numberPreview ?? value.configuration,
      selectedBand: _selected(value),
      sampleRate:
          value.application?.responseSampleRate ??
          value.application?.sampleRate ??
          48000,
      compact: compact || editing,
      eagerPan: _inline,
      enabled: !editing,
      onSelect: selectBand,
      onBegin: _beginGraph,
      onChanged: _updateGraph,
      onCommit: _endGraph,
      onCancel: () => _endGraph(cancel: true),
      onPreampInput: () => editNumber(EqParameter.preamp),
    );
  }

  Widget _inspector(
    EqState value, {
    required bool showPreamp,
    bool wide = false,
    bool dock = false,
    bool embedded = false,
  }) {
    final config = value.configuration;
    final selected = _selected(value);
    return EqBandInspector(
      embedded: embedded,
      configuration: config,
      selected: selected,
      wide: wide,
      dock: dock,
      collapsed: !_panelExpanded,
      onToggle: () => setState(() => _panelExpanded = !_panelExpanded),
      showPreamp: showPreamp,
      onSelect: selectBand,
      onEdit: editNumber,
      onUpdateBand: _updateBand,
      onAddBand: () => _addBand(value),
      onDeleteBand: () {
        if (selected == null) return;
        final filters = [...config.filters]..removeAt(selected);
        unawaited(
          controller.setConfiguration(config.copyWith(filters: filters)),
        );
      },
      onEditAdvanced: () => unawaited(_advanced()),
      onQBegin: _beginGraph,
      onQChanged: (q) {
        if (selected != null) _updateQ(selected, q);
      },
      onQEnd: _endGraph,
      onQCancel: () => _endGraph(cancel: true),
    );
  }

  Widget _numberEditor({bool dense = false}) => EqNumberEditor(
    parameter: _parameter!,
    bandNumber: _parameter == EqParameter.preamp || _numberBand == null
        ? null
        : _numberBand! + 1,
    controller: _input,
    focusNode: _inputFocus,
    error: _inputError,
    dense: dense,
    onChanged: typeNumber,
    onSubmitted: () => unawaited(finishNumber()),
    onCancel: () => unawaited(cancelNumber()),
    onNudge: _nudgeNumber,
  );

  Widget _sideBySide(
    EqState value,
    BoxConstraints constraints, {
    required bool wide,
  }) {
    final editing = _parameter != null;
    final inspectorWidth = math
        .min(360, math.max(300, constraints.maxWidth * .34))
        .toDouble();
    final toolbar = constraints.maxHeight >= 260;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _graphEditor(value, compact: !toolbar)),
        const SizedBox(width: 16),
        SizedBox(
          width: inspectorWidth,
          child: editing
              ? SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 4),
                  child: _numberEditor(dense: constraints.maxHeight < 260),
                )
              : _inspector(value, showPreamp: !toolbar, wide: wide),
        ),
      ],
    );
  }

  // The collapsed panel's height at 1x text (handle, band strip, three cells,
  // summary row) and the gap between graph and panel. The panel scrolls if
  // large text needs more.
  static const double _collapsedPanelHeight = 214;
  static const double _panelGap = 8;

  Widget _stacked(
    EqState value,
    BoxConstraints constraints, {
    required bool editing,
  }) {
    final height = constraints.maxHeight;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    if (editing) {
      return Padding(
        padding: _pagePadding.copyWith(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _graphEditor(value, compact: true)),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height * .6),
              child: SingleChildScrollView(
                child: _numberEditor(dense: height < 360),
              ),
            ),
          ],
        ),
      );
    }
    final panel = _panelExpanded
        ? height * .62
        : math.min(
            _collapsedPanelHeight * (1 + (scale - 1) * .8),
            height * .55,
          );
    final graphHeight = math.max(0, height - panel - _panelGap).toDouble();
    final toolbar = scale <= 1.4 && height >= 400 && graphHeight >= 200;
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: _pagePadding,
            child: _graphEditor(value, compact: !toolbar),
          ),
        ),
        const SizedBox(height: _panelGap),
        SizedBox(
          height: panel,
          child: Material(
            key: const ValueKey('eq-band-panel'),
            color: colors.surfaceContainerLow,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(NavisRadius.xl),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                EqDockHandle(
                  expanded: _panelExpanded,
                  onChanged: (expanded) =>
                      setState(() => _panelExpanded = expanded),
                ),
                Expanded(
                  child: _inspector(value, showPreamp: !toolbar, dock: true),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _addBand(EqState value) {
    final config = value.configuration;
    if (config.filters.length >= EqConfiguration.maximumFilters) return;
    setState(() {
      _activeBand = config.filters.length;
      _bandIdentity = '${value.workspaceId}:${config.mode.name}';
    });
    unawaited(
      controller.setConfiguration(
        config.copyWith(
          filters: [...config.filters, const EqFilter(frequencyHz: 1000)],
        ),
      ),
    );
  }

  List<EqMode> _modes(EqState value) => [
    EqMode.simple,
    EqMode.tenBand,
    EqMode.advanced,
    if (value.configuration.mode == EqMode.importedFixed ||
        value.workspace.curves.containsKey(EqMode.importedFixed))
      EqMode.importedFixed,
  ];

  /// The desktop page-card layout: top bar, notices, the editor, a footer.
  Widget _inlineWorkspace(EqState value) {
    final editing = _parameter != null;
    final apple = usesAppleShortcutKeys(defaultTargetPlatform);
    SingleActivator key(LogicalKeyboardKey k, {bool shift = false}) =>
        SingleActivator(k, control: !apple, meta: apple, shift: shift);
    final userPreset = value.selected?.builtIn == false;
    final canSave = value.dirty && !value.pending;
    void redo() => unawaited(_redo());

    // No bindings while a number is typed: the field's own text undo wins.
    return CallbackShortcuts(
      bindings: editing
          ? const {}
          : {
              key(LogicalKeyboardKey.keyZ): () => unawaited(_undo()),
              key(LogicalKeyboardKey.keyZ, shift: true): redo,
              if (!apple)
                const SingleActivator(LogicalKeyboardKey.keyY, control: true):
                    redo,
              SingleActivator(
                LogicalKeyboardKey.keyS,
                control: !apple,
                meta: apple,
                includeRepeats: false,
              ): () {
                if (!canSave) return;
                unawaited(userPreset ? _footerSave() : _footerSaveAs());
              },
            },
      child: Focus(
        focusNode: _shortcutFocus,
        autofocus: true,
        child: _inlineColumn(value),
      ),
    );
  }

  Widget _inlineColumn(EqState value) {
    final editing = _parameter != null;
    return Column(
      key: const ValueKey('eq-editor'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _topBar(value),
        EqNotices(value),
        const CastNextTrackHint(),
        const SizedBox(height: 8),
        if (_fader(value))
          _faders(
            value,
            const BoxConstraints(),
            sideBySide: false,
            inline: true,
          )
        else
          LayoutBuilder(
            builder: (context, constraints) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: (constraints.maxWidth * .55).clamp(240.0, 340.0),
                  child: _graphEditor(value, compact: false),
                ),
                const SizedBox(height: 8),
                if (editing)
                  _numberEditor(dense: true)
                else
                  _inspector(
                    value,
                    showPreamp: false,
                    wide: true,
                    embedded: true,
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        _inlineFooter(value),
      ],
    );
  }

  Widget _inlineFooter(EqState value) {
    final userPreset = value.selected?.builtIn == false;
    final canSave = value.dirty && !value.pending;
    final hasDraft = value.hasDraft(value.workspaceId);
    final shortcut = l10n.eqShortcutTooltip(
      l10n.commonSave,
      '${usesAppleShortcutKeys(defaultTargetPlatform) ? 'Cmd' : 'Ctrl'}+S',
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Done, ✕, Save and ⋮ side by side, else Save is a check icon.
        final iconSave =
            constraints.maxWidth <
            presetSaveButtonWidth(context, l10n.eqDone) +
                presetSaveButtonWidth(context, l10n.commonSave) +
                96;
        return Row(
          children: [
            if (!hasDraft)
              TextButton(
                key: const ValueKey('eq-inline-done'),
                onPressed: () => unawaited(_footerDone()),
                child: Text(l10n.eqDone),
              ),
            const Spacer(),
            ...presetSaveButtons(
              context,
              saveLabel: l10n.commonSave,
              saveKey: const ValueKey('eq-save'),
              saveTooltip: shortcut,
              onSave: !canSave
                  ? null
                  : () =>
                        unawaited(userPreset ? _footerSave() : _footerSaveAs()),
              discardLabel: hasDraft ? l10n.eqDiscard : null,
              discardKey: const ValueKey('eq-inline-discard'),
              onDiscard: value.pending ? null : () => unawaited(_discard()),
              iconSave: iconSave,
            ),
            if (userPreset && canSave)
              EqSaveMenu(
                buttonKey: const ValueKey('eq-save-menu'),
                onSaveAsNew: () => unawaited(_footerSaveAs()),
              ),
          ],
        );
      },
    );
  }

  Widget _topBar(EqState value) {
    final hasDraft = value.hasDraft(value.workspaceId);
    final userPreset = value.selected?.builtIn == false;
    final apple = usesAppleShortcutKeys(defaultTargetPlatform);
    final primary = apple ? 'Cmd' : 'Ctrl';
    return EqEditorTopBar(
      inline: _inline,
      undoTooltip: _inline
          ? l10n.eqShortcutTooltip(l10n.eqUndo, '$primary+Z')
          : null,
      redoTooltip: _inline
          ? l10n.eqShortcutTooltip(l10n.eqRedo, '$primary+Shift+Z')
          : null,
      name: value.displayName(l10n.eqCustom),
      eyebrow: value.selected?.builtIn == true
          ? l10n.eqEditingCopyOf(value.displayName(l10n.eqCustom))
          : l10n.eqEditingPreset,
      mode: value.configuration.mode,
      modes: _modes(value),
      onMode: (mode) => unawaited(controller.changeMode(mode)),
      canUndo: controller.canUndo,
      canRedo: controller.canRedo,
      onUndo: () => unawaited(_undo()),
      onRedo: () => unawaited(_redo()),
      saveLabel: !_inline && value.dirty ? l10n.commonSave : null,
      onSave: value.pending
          ? null
          : userPreset
          ? () => unawaited(_update())
          : () => unawaited(_routeSaveAs()),
      onSaveAsNew: userPreset && !_inline && value.dirty && !value.pending
          ? () => unawaited(_routeSaveAs())
          : null,
      editingNumber: _parameter != null,
      onCancelNumber: () => unawaited(cancelNumber()),
      onDoneNumber: () => unawaited(finishNumber()),
      onClose: () => unawaited(requestClose()),
      // A Resume Editing session with no new change never reaches the Close
      // dialog, so the old draft is discarded from here.
      onDiscardDraft:
          !_inline && hasDraft && !value.pending && !_editedSinceOpen(value)
          ? _discard
          : null,
    );
  }

  void _updateBand(int index, EqFilter filter) {
    final current = ref.read(equalizerProvider).requireValue.configuration;
    final filters = [...current.filters];
    filters[index] = filter;
    unawaited(controller.setConfiguration(current.copyWith(filters: filters)));
  }

  Future<void> _advanced() async {
    final value = ref.read(equalizerProvider).requireValue;
    final advanced = value.workspace.curves[EqMode.advanced];
    if (advanced == null) {
      await controller.changeMode(EqMode.advanced);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.eqEditAdvanced),
        content: Text(l10n.eqAdvancedDraftExists),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.eqCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'resume'),
            child: Text(l10n.eqResumeAdvanced),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'copy'),
            child: Text(l10n.eqCreateCurvePreset),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'resume') {
      await controller.changeMode(EqMode.advanced);
      return;
    }
    final name = await eqPromptName(
      context,
      controller.suggestedName(value.selected?.name ?? l10n.eqCustom),
    );
    if (name != null && mounted) {
      _selfSwitch = true;
      try {
        await controller.saveAs(
          name,
          imported: EqPreset(
            id: 'preview',
            name: name,
            configuration: value.configuration.copyWith(mode: EqMode.advanced),
            source: value.selected?.source,
          ),
        );
        // Inline, the copy is the session's new starting point.
        if (_inline) _resnapshot();
      } finally {
        _selfSwitch = false;
      }
    }
  }

  /// The route editor's Save as New: prompts, saves and says where it went.
  Future<void> _routeSaveAs() async {
    final notices = AppNoticeScope.maybeOf(context);
    final saved = await eqSaveAs(context, ref);
    if (saved != null) {
      notices?.show(
        message: l10n.appearanceLooksSaved(saved.name),
        duration: _kSavedNoticeDuration,
      );
    }
  }

  Future<void> _discard() async {
    if (_inline && _parameter != null) await cancelNumber();
    if (!mounted) return;
    final discard = await showConfirmDialog(
      context,
      title: l10n.eqDiscardChanges,
      message: l10n.eqDiscardDescription,
      confirmLabel: l10n.eqDiscardChanges,
      cancelLabel: l10n.eqCancel,
    );
    if (!discard || !mounted) return;
    if (_inline) {
      await _discardDraft();
      if (mounted) _exit(refocus: true);
      return;
    }
    await controller.discardChanges();
    // The discarded draft is no longer the session's starting point.
    _resnapshot();
  }

  void _resnapshot() {
    _opened = null;
    final value = ref.read(equalizerProvider).asData?.value;
    if (value != null) _snapshot(value);
  }
}
