import 'package:flutter/material.dart';

import '../core/theme.dart';

enum SilenceTargetScope { selectedClip, inOutRange, fullAsset }

class SilenceCutSettings {
  const SilenceCutSettings({
    required this.thresholdDb,
    required this.minSilenceMs,
    required this.paddingBeforeMs,
    required this.paddingAfterMs,
    required this.useVad,
    required this.rippleDelete,
    required this.scope,
    this.assetId,
  });

  final double thresholdDb;
  final int minSilenceMs;
  final int paddingBeforeMs;
  final int paddingAfterMs;
  final bool useVad;
  final bool rippleDelete;
  final SilenceTargetScope scope;
  final String? assetId;
}

class SilenceCutDialog extends StatefulWidget {
  const SilenceCutDialog({
    super.key,
    this.hasSelectedClip = false,
    this.selectedClipLabel,
    this.hasInOutRange = false,
    this.rangeLabel,
    this.assetOptions = const [],
    this.initialAssetId,
    this.initialSettings,
  });

  final bool hasSelectedClip;
  final String? selectedClipLabel;
  final bool hasInOutRange;
  final String? rangeLabel;
  final List<({String id, String label})> assetOptions;
  final String? initialAssetId;
  final SilenceCutSettings? initialSettings;

  @override
  State<SilenceCutDialog> createState() => _SilenceCutDialogState();
}

class _SilenceCutDialogState extends State<SilenceCutDialog> {
  double _thresholdDb = -40.0;
  double _minSilenceMs = 500;
  double _paddingBeforeMs = 100;
  double _paddingAfterMs = 150;
  bool _useVad = true;
  bool _rippleDelete = true;
  late SilenceTargetScope _scope;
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
    }
    if (widget.hasSelectedClip) {
      _scope = SilenceTargetScope.selectedClip;
    } else if (widget.hasInOutRange) {
      _scope = SilenceTargetScope.inOutRange;
    } else {
      _scope = SilenceTargetScope.fullAsset;
    }
    _selectedAssetId = widget.initialAssetId ??
        (widget.assetOptions.isNotEmpty ? widget.assetOptions.first.id : null);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(
        'Corte Automático de Silêncios',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: EditorTheme.textPrimary),
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
                style: SegmentedButton.styleFrom(
                  backgroundColor: EditorTheme.bgDark,
                  selectedBackgroundColor: EditorTheme.bgElevated,
                  selectedForegroundColor: EditorTheme.textPrimary,
                  foregroundColor: EditorTheme.textSecondary,
                  side: const BorderSide(color: EditorTheme.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                ),
                segments: [
                  ButtonSegment(
                    value: SilenceTargetScope.selectedClip,
                    enabled: widget.hasSelectedClip,
                    label: const Text('Clipe', style: TextStyle(fontSize: 11)),
                    icon: const Icon(Icons.movie_filter, size: 14),
                  ),
                  ButtonSegment(
                    value: SilenceTargetScope.inOutRange,
                    enabled: widget.hasInOutRange,
                    label: const Text('Trecho I/O', style: TextStyle(fontSize: 11)),
                    icon: const Icon(Icons.straighten, size: 14),
                  ),
                  const ButtonSegment(
                    value: SilenceTargetScope.fullAsset,
                    label: Text('Mídia toda', style: TextStyle(fontSize: 11)),
                    icon: Icon(Icons.all_inclusive, size: 14),
                  ),
                ],
                selected: {_scope},
                onSelectionChanged: (s) => setState(() => _scope = s.first),
              ),
              if (_scope == SilenceTargetScope.selectedClip && widget.selectedClipLabel != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Clipe: ${widget.selectedClipLabel}',
                    style: const TextStyle(fontSize: 11, color: EditorTheme.textSecondary),
                  ),
                ),
              if (_scope == SilenceTargetScope.inOutRange && widget.rangeLabel != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Intervalo marcado (I/O): ${widget.rangeLabel}',
                    style: const TextStyle(fontSize: 11, color: EditorTheme.textSecondary),
                  ),
                ),
              if (_scope == SilenceTargetScope.fullAsset && widget.assetOptions.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: DropdownButtonFormField<String>(
                    initialValue: _selectedAssetId,
                    decoration: const InputDecoration(
                      labelText: 'Mídia alvo',
                      isDense: true,
                    ),
                    dropdownColor: EditorTheme.bgElevated,
                    items: widget.assetOptions
                        .map((a) => DropdownMenuItem(value: a.id, child: Text(a.label, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedAssetId = v),
                  ),
                ),
              const SizedBox(height: 12),
              _sliderRow(
                'Threshold (dBFS)',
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
                'Duração mínima de silêncio',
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
                'Margem pré-fala',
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
                'Margem pós-fala',
                '${_paddingAfterMs.round()} ms',
                Slider(
                  value: _paddingAfterMs,
                  min: 0,
                  max: 500,
                  divisions: 20,
                  onChanged: (v) => setState(() => _paddingAfterMs = v),
                ),
              ),
              const Divider(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text(
                  'Usar VAD (Detecção de Voz)',
                  style: TextStyle(fontSize: 12, color: EditorTheme.textPrimary),
                ),
                subtitle: const Text(
                  'Ignora ruído de fundo constante',
                  style: TextStyle(fontSize: 11, color: EditorTheme.textSecondary),
                ),
                value: _useVad,
                onChanged: (v) => setState(() => _useVad = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text(
                  'Ripple Delete (aproximar clipes)',
                  style: TextStyle(fontSize: 12, color: EditorTheme.textPrimary),
                ),
                value: _rippleDelete,
                onChanged: (v) => setState(() => _rippleDelete = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            SilenceCutSettings(
              thresholdDb: _thresholdDb,
              minSilenceMs: _minSilenceMs.round(),
              paddingBeforeMs: _paddingBeforeMs.round(),
              paddingAfterMs: _paddingAfterMs.round(),
              useVad: _useVad,
              rippleDelete: _rippleDelete,
              scope: _scope,
              assetId: _selectedAssetId,
            ),
          ),
          child: const Text('Aplicar Cortes'),
        ),
      ],
    );
  }

  Widget _sliderRow(String label, String valueText, Widget slider) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 11, color: EditorTheme.textPrimary)),
            Text(
              valueText,
              style: const TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: EditorTheme.textSecondary,
              ),
            ),
          ],
        ),
        slider,
      ],
    );
  }
}
