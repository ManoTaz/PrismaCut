import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../models/project_models.dart';
import '../../state/timeline_controller.dart';
import '../silence_dialog.dart';
import '../widgets/panel_header.dart';

/// Painel acoplável de Corte Automático de Silêncios.
class SilencePanel extends StatefulWidget {
  const SilencePanel({
    super.key,
    required this.controller,
    required this.isProcessing,
    required this.onApply,
    this.initialSettings,
    this.headerWrapper,
    this.onMoveLeft,
    this.onMoveRight,
    this.onClose,
  });

  final TimelineController controller;
  final bool isProcessing;
  final ValueChanged<SilenceCutSettings> onApply;
  final SilenceCutSettings? initialSettings;
  final Widget Function(Widget header)? headerWrapper;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onClose;

  @override
  State<SilencePanel> createState() => _SilencePanelState();
}

class _SilencePanelState extends State<SilencePanel> {
  double _thresholdDb = -40.0;
  double _minSilenceMs = 500;
  double _paddingBeforeMs = 100;
  double _paddingAfterMs = 150;
  bool _useVad = true;
  bool _rippleDelete = true;
  SilenceTargetScope _scope = SilenceTargetScope.fullAsset;
  String? _selectedAssetId;

  @override
  void initState() {
    super.initState();
    final prev = widget.initialSettings;
    if (prev != null) {
      _thresholdDb = prev.thresholdDb;
      _minSilenceMs = prev.minSilenceMs.toDouble();
      _paddingBeforeMs = prev.paddingBeforeMs.toDouble();
      _paddingAfterMs = prev.paddingAfterMs.toDouble();
      _useVad = prev.useVad;
      _rippleDelete = prev.rippleDelete;
      _scope = prev.scope;
      _selectedAssetId = prev.assetId;
    }
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant SilencePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    Clip? selectedClip;
    if (ctrl.selectedClipIds.isNotEmpty) {
      final targetId = ctrl.selectedClipIds.first;
      for (final t in [...ctrl.sequence.videoTracks, ...ctrl.sequence.audioTracks]) {
        for (final c in t.clips) {
          if (c.id == targetId) {
            selectedClip = c;
            break;
          }
        }
        if (selectedClip != null) break;
      }
    }
    final hasSelectedClip = selectedClip != null;
    final hasInOutRange = ctrl.rangeInFrame != null &&
        ctrl.rangeOutFrame != null &&
        ctrl.rangeOutFrame! > ctrl.rangeInFrame!;
    final audioAssets = ctrl.project.assets
        .where((a) => a.type == MediaType.video || a.type == MediaType.audio)
        .map((a) => (id: a.id, label: a.filePath.split(RegExp(r'[\\/]')).last))
        .toList();

    var effectiveScope = _scope;
    if (effectiveScope == SilenceTargetScope.selectedClip && !hasSelectedClip) {
      effectiveScope = hasInOutRange
          ? SilenceTargetScope.inOutRange
          : SilenceTargetScope.fullAsset;
    } else if (effectiveScope == SilenceTargetScope.inOutRange &&
        !hasInOutRange) {
      effectiveScope = hasSelectedClip
          ? SilenceTargetScope.selectedClip
          : SilenceTargetScope.fullAsset;
    }

    String? effectiveAssetId = _selectedAssetId;
    if (effectiveAssetId == null ||
        !audioAssets.any((a) => a.id == effectiveAssetId)) {
      effectiveAssetId = selectedClip?.assetId ??
          (audioAssets.isNotEmpty ? audioAssets.first.id : null);
    }

    final header = PanelHeader(
      title: 'Silêncios',
      icon: Icons.auto_fix_high,
      accentColor: EditorTheme.accentBlue,
      onMoveLeft: widget.onMoveLeft,
      onMoveRight: widget.onMoveRight,
      onClose: widget.onClose,
    );

    return Container(
      decoration: const BoxDecoration(
        color: EditorTheme.bgPanel,
        border: Border(
          left: BorderSide(color: EditorTheme.border),
          right: BorderSide(color: EditorTheme.border),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.headerWrapper != null ? widget.headerWrapper!(header) : header,
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Trecho alvo',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: EditorTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SegmentedButton<SilenceTargetScope>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      backgroundColor: EditorTheme.bgDark,
                      selectedBackgroundColor: EditorTheme.bgElevated,
                      selectedForegroundColor: EditorTheme.textPrimary,
                      foregroundColor: EditorTheme.textSecondary,
                      side: const BorderSide(color: EditorTheme.border),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    segments: [
                      ButtonSegment(
                        value: SilenceTargetScope.selectedClip,
                        enabled: hasSelectedClip,
                        label: const Text('Clipe', style: TextStyle(fontSize: 10.5)),
                      ),
                      ButtonSegment(
                        value: SilenceTargetScope.inOutRange,
                        enabled: hasInOutRange,
                        label: const Text('I/O', style: TextStyle(fontSize: 10.5)),
                      ),
                      const ButtonSegment(
                        value: SilenceTargetScope.fullAsset,
                        label: Text('Mídia', style: TextStyle(fontSize: 10.5)),
                      ),
                    ],
                    selected: {effectiveScope},
                    onSelectionChanged: (s) => setState(() => _scope = s.first),
                  ),
                  if (effectiveScope == SilenceTargetScope.fullAsset &&
                      audioAssets.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: DropdownButtonFormField<String>(
                        initialValue: effectiveAssetId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Mídia alvo',
                          isDense: true,
                        ),
                        dropdownColor: EditorTheme.bgElevated,
                        items: audioAssets
                            .map(
                              (a) => DropdownMenuItem(
                                value: a.id,
                                child: Text(
                                  a.label,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() => _selectedAssetId = v),
                      ),
                    ),
                  const SizedBox(height: 10),
                  _sliderRow(
                    'Threshold',
                    '${_thresholdDb.round()} dB',
                    Slider(
                      value: _thresholdDb,
                      min: -60,
                      max: -10,
                      divisions: 50,
                      onChanged: (v) => setState(() => _thresholdDb = v),
                    ),
                  ),
                  _sliderRow(
                    'Silêncio mín.',
                    '${_minSilenceMs.round()} ms',
                    Slider(
                      value: _minSilenceMs,
                      min: 150,
                      max: 2000,
                      divisions: 37,
                      onChanged: (v) => setState(() => _minSilenceMs = v),
                    ),
                  ),
                  _sliderRow(
                    'Pré-fala',
                    '${_paddingBeforeMs.round()} ms',
                    Slider(
                      value: _paddingBeforeMs,
                      min: 0,
                      max: 400,
                      divisions: 16,
                      onChanged: (v) => setState(() => _paddingBeforeMs = v),
                    ),
                  ),
                  _sliderRow(
                    'Pós-fala',
                    '${_paddingAfterMs.round()} ms',
                    Slider(
                      value: _paddingAfterMs,
                      min: 0,
                      max: 500,
                      divisions: 20,
                      onChanged: (v) => setState(() => _paddingAfterMs = v),
                    ),
                  ),
                  const Divider(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'Usar VAD (Voz)',
                      style: TextStyle(fontSize: 11.5, color: EditorTheme.textPrimary),
                    ),
                    value: _useVad,
                    onChanged: (v) => setState(() => _useVad = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'Ripple Delete',
                      style: TextStyle(fontSize: 11.5, color: EditorTheme.textPrimary),
                    ),
                    value: _rippleDelete,
                    onChanged: (v) => setState(() => _rippleDelete = v),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: widget.isProcessing || audioAssets.isEmpty
                        ? null
                        : () => widget.onApply(
                              SilenceCutSettings(
                                thresholdDb: _thresholdDb,
                                minSilenceMs: _minSilenceMs.round(),
                                paddingBeforeMs: _paddingBeforeMs.round(),
                                paddingAfterMs: _paddingAfterMs.round(),
                                useVad: _useVad,
                                rippleDelete: _rippleDelete,
                                scope: effectiveScope,
                                assetId: effectiveAssetId,
                              ),
                            ),
                    icon: widget.isProcessing
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: EditorTheme.onAccent,
                            ),
                          )
                        : const Icon(Icons.auto_fix_high, size: 15),
                    label: Text(
                      widget.isProcessing ? 'Processando...' : 'Aplicar Cortes',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sliderRow(String label, String valueText, Widget slider) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                color: EditorTheme.textPrimary,
              ),
            ),
            Text(
              valueText,
              style: const TextStyle(
                fontSize: 11,
                fontFamily: 'Consolas',
                color: EditorTheme.textSecondary,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          ),
          child: slider,
        ),
      ],
    );
  }
}
