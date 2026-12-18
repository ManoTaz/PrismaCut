import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/timecode.dart';
import '../../models/project_models.dart';
import '../../state/timeline_controller.dart';
import '../widgets/panel_header.dart';

class InspectorPanel extends StatelessWidget {
  const InspectorPanel({
    super.key,
    required this.controller,
    this.width = 270,
    this.onMoveLeft,
    this.onMoveRight,
    this.onClose,
  });

  final TimelineController controller;
  final double width;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onClose;

  Clip? _findSelectedClip() {
    final id = controller.selectedClipId;
    if (id == null) return null;
    for (final t in [...controller.sequence.videoTracks, ...controller.sequence.audioTracks]) {
      for (final c in t.clips) {
        if (c.id == id) return c;
      }
    }
    return null;
  }

  Future<void> _openSavePresetDialog(BuildContext context, Clip clip) async {
    final nameCtrl = TextEditingController(text: 'Meu Preset');
    var saveScale = true;
    var savePos = true;
    var saveRot = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: EditorTheme.bgPanel,
          title: const Text('Salvar Preset de Transformação', style: TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome do Preset',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('Escala (${(clip.scale * 100).round()}%)', style: const TextStyle(fontSize: 13)),
                  value: saveScale,
                  onChanged: (v) => setDlgState(() => saveScale = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('Posição (${clip.posX.round()}, ${clip.posY.round()} px)',
                      style: const TextStyle(fontSize: 13)),
                  value: savePos,
                  onChanged: (v) => setDlgState(() => savePos = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('Rotação (${clip.rotationDeg.round()}°)', style: const TextStyle(fontSize: 13)),
                  value: saveRot,
                  onChanged: (v) => setDlgState(() => saveRot = v ?? true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: (!saveScale && !savePos && !saveRot)
                  ? null
                  : () {
                      final name = nameCtrl.text.trim().isEmpty ? 'Preset' : nameCtrl.text.trim();
                      controller.addTransformPreset(
                        TransformPreset(
                          id: 'preset-${DateTime.now().microsecondsSinceEpoch}',
                          name: name,
                          scale: saveScale ? clip.scale : null,
                          posX: savePos ? clip.posX : null,
                          posY: savePos ? clip.posY : null,
                          rotationDeg: saveRot ? clip.rotationDeg : null,
                        ),
                      );
                      Navigator.of(ctx).pop();
                    },
              child: const Text('Salvar Preset'),
            ),
          ],
        ),
      ),
    );
  }

  static const List<String> _quickLabelKeys = [
    'Iris',
    'Caribbean',
    'Cerulean',
    'Green',
    'Mango',
    'Rose',
    'Purple',
    'Yellow',
  ];

  @override
  Widget build(BuildContext context) {
    final clip = _findSelectedClip();
    final asset = clip == null
        ? null
        : controller.project.assets.where((a) => a.id == clip.assetId).firstOrNull;
    final isAudioOnly = asset?.type == MediaType.audio;
    final clipName = asset?.filePath.split(RegExp(r'[\\/]')).last ?? clip?.assetId ?? '';
    final tb = controller.sequence.timebase;
    final visibleMarkers = clip == null
        ? const <ClipMarker>[]
        : clip.markers
            .where((m) => m.sourceFrame >= clip.inFrame && m.sourceFrame < clip.outFrame)
            .toList();

    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: EditorTheme.bgPanel,
        border: Border(left: BorderSide(color: EditorTheme.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelHeader(
            title: 'Controles de Efeito',
            icon: Icons.tune,
            onMoveLeft: onMoveLeft,
            onMoveRight: onMoveRight,
            onClose: onClose,
          ),
          Expanded(
            child: clip == null
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Selecione um clipe na timeline para ajustar Escala, Posição, Rotação e Volume.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: EditorTheme.textMuted, fontSize: 11),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(10),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: EditorTheme.bgTrack,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: EditorTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    clipName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                if (controller.selectedClipIds.length > 1)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: EditorTheme.accentBlue.withValues(alpha: 0.22),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      '${controller.selectedClipIds.length}x',
                                      style: const TextStyle(fontSize: 10, color: EditorTheme.accentBlue),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'In: ${TimecodeMath.framesToTimecode(clip.startFrame, tb)}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontFamily: 'monospace',
                                      color: EditorTheme.textSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Out: ${TimecodeMath.framesToTimecode(clip.endFrame, tb)}',
                                    textAlign: TextAlign.right,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontFamily: 'monospace',
                                      color: EditorTheme.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Duração: ${TimecodeMath.framesToTimecode(clip.durationFrames, tb)} (${clip.durationFrames}f)',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                fontFamily: 'monospace',
                                color: EditorTheme.textMuted,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    clip.disabled ? 'Clipe Desativado' : 'Clipe Ativo',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: clip.disabled
                                          ? EditorTheme.textMuted
                                          : EditorTheme.textPrimary,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  height: 24,
                                  child: Switch(
                                    value: !clip.disabled,
                                    onChanged: (_) => controller.toggleDisableSelectedClips(),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 7),
                            Wrap(
                              spacing: 5,
                              runSpacing: 5,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final labelKey in _quickLabelKeys)
                                  if (EditorTheme.premiereLabels.containsKey(labelKey))
                                    Tooltip(
                                      message: 'Rótulo: $labelKey',
                                      child: InkWell(
                                        onTap: () => controller.setSelectedClipsLabel(labelKey),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          width: 14,
                                          height: 14,
                                          decoration: BoxDecoration(
                                            color: EditorTheme.premiereLabels[labelKey],
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: clip.labelColor == labelKey
                                                  ? Colors.white
                                                  : Colors.black26,
                                              width: clip.labelColor == labelKey ? 1.8 : 0.8,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                Tooltip(
                                  message: 'Limpar cor do rótulo',
                                  child: InkWell(
                                    onTap: () => controller.setSelectedClipsLabel(null),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      width: 14,
                                      height: 14,
                                      decoration: BoxDecoration(
                                        color: EditorTheme.bgDark,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: clip.labelColor == null
                                              ? Colors.white70
                                              : EditorTheme.borderStrong,
                                          width: 1,
                                        ),
                                      ),
                                      child: const Icon(
                                        Icons.close,
                                        size: 9,
                                        color: EditorTheme.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                OutlinedButton(
                                  onPressed: () => controller.copyClipAttributes(clip.id),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                    minimumSize: const Size(0, 28),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.copy, size: 12),
                                      SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          'Copiar Atributos',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 10),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                OutlinedButton(
                                  onPressed: controller.hasCopiedAttributes
                                      ? () => controller.pasteAttributesToSelected()
                                      : null,
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                    minimumSize: const Size(0, 28),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.paste, size: 12),
                                      SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          'Colar Atributos',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 10),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (!isAudioOnly)
                        _EffectSection(
                          title: 'Transformar',
                          onReset: () => controller.setClipTransform(
                            clip.id,
                            scale: 1.0,
                            posX: 0.0,
                            posY: 0.0,
                            rotationDeg: 0.0,
                          ),
                          resetTooltip: 'Resetar Transformação',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _compactActionChip(
                                    icon: Icons.filter_center_focus,
                                    label: 'Centralizar (0,0)',
                                    onTap: () => controller.setClipTransform(
                                      clip.id,
                                      posX: 0.0,
                                      posY: 0.0,
                                    ),
                                  ),
                                  _compactActionChip(
                                    icon: Icons.rotate_left,
                                    label: '-90°',
                                    onTap: () => controller.setClipTransform(
                                      clip.id,
                                      rotationDeg: (clip.rotationDeg - 90.0).clamp(-360.0, 360.0),
                                    ),
                                  ),
                                  _compactActionChip(
                                    icon: Icons.rotate_right,
                                    label: '+90°',
                                    onTap: () => controller.setClipTransform(
                                      clip.id,
                                      rotationDeg: (clip.rotationDeg + 90.0).clamp(-360.0, 360.0),
                                    ),
                                  ),
                                  _compactActionChip(
                                    icon: Icons.bookmark_add_outlined,
                                    label: 'Salvar Preset',
                                    accent: true,
                                    onTap: () => _openSavePresetDialog(context, clip),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              _parameterRow(
                                label: 'Posição',
                                valueWidget: Wrap(
                                  spacing: 10,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    _scrubbyAxisField(
                                      valueText: '${clip.posX.round()}',
                                      unit: 'X',
                                      tooltip: 'Posição Horizontal (X) • Arraste ou clique para digitar',
                                      currentValue: clip.posX,
                                      scrubStep: 1.0,
                                      onScrubStart: controller.beginUndoGroup,
                                      onScrubChange: (v) => controller.setClipTransform(
                                        clip.id,
                                        posX: v.roundToDouble(),
                                      ),
                                      onScrubEnd: controller.endUndoGroup,
                                      onEditValue: () => _editNumber(
                                        context,
                                        'Posição Horizontal X (px)',
                                        clip.posX,
                                        (v) => controller.setClipTransform(clip.id, posX: v),
                                      ),
                                    ),
                                    _scrubbyAxisField(
                                      valueText: '${clip.posY.round()}',
                                      unit: 'Y',
                                      tooltip: 'Posição Vertical (Y) • Arraste ou clique para digitar',
                                      currentValue: clip.posY,
                                      scrubStep: 1.0,
                                      onScrubStart: controller.beginUndoGroup,
                                      onScrubChange: (v) => controller.setClipTransform(
                                        clip.id,
                                        posY: v.roundToDouble(),
                                      ),
                                      onScrubEnd: controller.endUndoGroup,
                                      onEditValue: () => _editNumber(
                                        context,
                                        'Posição Vertical Y (px)',
                                        clip.posY,
                                        (v) => controller.setClipTransform(clip.id, posY: v),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              _parameterRow(
                                label: 'Escala',
                                valueWidget: _scrubbyAxisField(
                                  valueText: '${(clip.scale * 100).round()}',
                                  unit: '%',
                                  tooltip: 'Escala (%) • Arraste ou clique para digitar',
                                  currentValue: clip.scale * 100.0,
                                  scrubStep: 0.5,
                                  onScrubStart: controller.beginUndoGroup,
                                  onScrubChange: (v) => controller.setClipTransform(
                                    clip.id,
                                    scale: (v / 100.0).clamp(0.05, 5.0),
                                  ),
                                  onScrubEnd: controller.endUndoGroup,
                                  onEditValue: () => _editNumber(
                                    context,
                                    'Escala (%)',
                                    (clip.scale * 100).round().toDouble(),
                                    (v) => controller.setClipTransform(clip.id, scale: v / 100.0),
                                  ),
                                ),
                              ),
                              _compactSlider(
                                value: clip.scale.clamp(0.1, 3.0),
                                min: 0.1,
                                max: 3.0,
                                onChangeStart: (_) => controller.beginUndoGroup(),
                                onChanged: (v) => controller.setClipTransform(clip.id, scale: v),
                                onChangeEnd: (_) => controller.endUndoGroup(),
                              ),
                              const SizedBox(height: 6),
                              _parameterRow(
                                label: 'Rotação',
                                valueWidget: _scrubbyAxisField(
                                  valueText: '${clip.rotationDeg.round()}',
                                  unit: '°',
                                  tooltip: 'Rotação (°) • Arraste ou clique para digitar',
                                  currentValue: clip.rotationDeg,
                                  scrubStep: 0.5,
                                  onScrubStart: controller.beginUndoGroup,
                                  onScrubChange: (v) => controller.setClipTransform(
                                    clip.id,
                                    rotationDeg: v.clamp(-360.0, 360.0),
                                  ),
                                  onScrubEnd: controller.endUndoGroup,
                                  onEditValue: () => _editNumber(
                                    context,
                                    'Rotação (°)',
                                    clip.rotationDeg,
                                    (v) => controller.setClipTransform(clip.id, rotationDeg: v.clamp(-360.0, 360.0)),
                                  ),
                                ),
                              ),
                              _compactSlider(
                                value: clip.rotationDeg.clamp(-180.0, 180.0),
                                min: -180.0,
                                max: 180.0,
                                onChangeStart: (_) => controller.beginUndoGroup(),
                                onChanged: (v) => controller.setClipTransform(clip.id, rotationDeg: v),
                                onChangeEnd: (_) => controller.endUndoGroup(),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 6),
                      _EffectSection(
                        title: 'Áudio',
                        trailing: Tooltip(
                          message: 'Resetar volume para 0 dB',
                          child: InkWell(
                            onTap: () => controller.setClipVolumeDb(clip.id, 0.0),
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: EditorTheme.bgDark,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: EditorTheme.border),
                              ),
                              child: const Text(
                                '0 dB',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontFamily: 'monospace',
                                  color: EditorTheme.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _parameterRow(
                              label: 'Volume',
                              valueWidget: _scrubbyAxisField(
                                valueText: clip.volumeDb.toStringAsFixed(1),
                                unit: 'dB',
                                tooltip: 'Volume (dB) • Arraste ou clique para digitar',
                                currentValue: clip.volumeDb,
                                scrubStep: 0.2,
                                onScrubStart: controller.beginUndoGroup,
                                onScrubChange: (v) => controller.setClipVolumeDb(
                                  clip.id,
                                  v.clamp(-60.0, 12.0),
                                ),
                                onScrubEnd: controller.endUndoGroup,
                                onEditValue: () => _editNumber(
                                  context,
                                  'Volume (dB)',
                                  clip.volumeDb,
                                  (v) => controller.setClipVolumeDb(clip.id, v),
                                ),
                              ),
                            ),
                            _compactSlider(
                              value: clip.volumeDb.clamp(-60.0, 12.0),
                              min: -60.0,
                              max: 12.0,
                              onChangeStart: (_) => controller.beginUndoGroup(),
                              onChanged: (v) => controller.setClipVolumeDb(clip.id, v),
                              onChangeEnd: (_) => controller.endUndoGroup(),
                            ),
                          ],
                        ),
                      ),
                      if (visibleMarkers.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        _EffectSection(
                          title: 'Marcadores (${visibleMarkers.length})',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final marker in visibleMarkers)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 4),
                                  decoration: BoxDecoration(
                                    color: EditorTheme.bgTrack,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: EditorTheme.border),
                                  ),
                                  child: InkWell(
                                    onTap: () => controller.seekToClipMarker(clip, marker),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.bookmark,
                                            size: 13,
                                            color: EditorTheme.accentAmber,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  marker.title,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w500,
                                                    color: EditorTheme.textPrimary,
                                                  ),
                                                ),
                                                Text(
                                                  TimecodeMath.framesToTimecode(
                                                    clip.startFrame + (marker.sourceFrame - clip.inFrame),
                                                    tb,
                                                  ),
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    fontFamily: 'monospace',
                                                    color: EditorTheme.textMuted,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Remover marcador',
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                            visualDensity: VisualDensity.compact,
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              size: 14,
                                              color: EditorTheme.textSecondary,
                                            ),
                                            onPressed: () => controller.removeMarker(clip.id, marker.id),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _editNumber(
    BuildContext context,
    String title,
    double initial,
    ValueChanged<double> onApply,
  ) async {
    final textCtrl = TextEditingController(text: initial.toStringAsFixed(1));
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EditorTheme.bgPanel,
        title: Text(title, style: const TextStyle(fontSize: 14)),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
          onSubmitted: (val) {
            final parsed = double.tryParse(val.replaceAll(',', '.'));
            if (parsed != null) onApply(parsed);
            Navigator.of(ctx).pop();
          },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(textCtrl.text.replaceAll(',', '.'));
              if (parsed != null) onApply(parsed);
              Navigator.of(ctx).pop();
            },
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
  }

  Widget _parameterRow({
    required String label,
    required Widget valueWidget,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                color: EditorTheme.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 6,
            child: Align(
              alignment: Alignment.centerLeft,
              child: valueWidget,
            ),
          ),
        ],
      ),
    );
  }

  Widget _scrubbyAxisField({
    required String valueText,
    required String unit,
    required String tooltip,
    required double currentValue,
    required double scrubStep,
    required VoidCallback onScrubStart,
    required ValueChanged<double> onScrubChange,
    required VoidCallback onScrubEnd,
    required VoidCallback onEditValue,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(
          child: _ScrubbyNumberValue(
            displayText: valueText,
            tooltip: tooltip,
            currentValue: currentValue,
            scrubStep: scrubStep,
            onScrubStart: onScrubStart,
            onScrubChange: onScrubChange,
            onScrubEnd: onScrubEnd,
            onTap: onEditValue,
          ),
        ),
        const SizedBox(width: 2),
        Text(
          unit,
          style: const TextStyle(
            fontSize: 10.5,
            color: EditorTheme.textMuted,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _compactActionChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool accent = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: accent
              ? EditorTheme.accent.withValues(alpha: 0.18)
              : EditorTheme.bgDark,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: accent ? EditorTheme.accent.withValues(alpha: 0.55) : EditorTheme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 12,
              color: accent ? EditorTheme.selection : EditorTheme.textSecondary,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: accent ? FontWeight.w600 : FontWeight.w500,
                  color: accent ? EditorTheme.textPrimary : EditorTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _compactSlider({
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChangeStart,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    return Builder(
      builder: (context) => SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 2,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4.5),
          overlayShape: SliderComponentShape.noOverlay,
          activeTrackColor: EditorTheme.accent,
          inactiveTrackColor: EditorTheme.borderStrong,
          thumbColor: EditorTheme.textPrimary,
        ),
        child: SizedBox(
          height: 18,
          child: Slider(
            value: value,
            min: min,
            max: max,
            onChangeStart: onChangeStart,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ),
    );
  }
}

class _EffectSection extends StatefulWidget {
  const _EffectSection({
    required this.title,
    required this.child,
    this.onReset,
    this.resetTooltip,
    this.trailing,
  });

  final String title;
  final Widget child;
  final VoidCallback? onReset;
  final String? resetTooltip;
  final Widget? trailing;

  @override
  State<_EffectSection> createState() => _EffectSectionState();
}

class _EffectSectionState extends State<_EffectSection> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: EditorTheme.bgTrack,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: EditorTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.vertical(
              top: const Radius.circular(5),
              bottom: _expanded ? Radius.zero : const Radius.circular(5),
            ),
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: EditorTheme.bgDark.withValues(alpha: 0.7),
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(4),
                  bottom: _expanded ? Radius.zero : const Radius.circular(4),
                ),
                border: _expanded
                    ? const Border(bottom: BorderSide(color: EditorTheme.border))
                    : null,
              ),
              child: Row(
                children: [
                  Icon(
                    _expanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right,
                    size: 16,
                    color: EditorTheme.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: EditorTheme.textPrimary,
                      ),
                    ),
                  ),
                  if (widget.trailing != null) widget.trailing!,
                  if (widget.onReset != null)
                    Tooltip(
                      message: widget.resetTooltip ?? 'Resetar',
                      child: InkWell(
                        onTap: widget.onReset,
                        borderRadius: BorderRadius.circular(4),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(
                            Icons.refresh,
                            size: 14,
                            color: EditorTheme.textSecondary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
              child: widget.child,
            ),
        ],
      ),
    );
  }
}

class _ScrubbyNumberValue extends StatefulWidget {
  const _ScrubbyNumberValue({
    required this.displayText,
    required this.currentValue,
    required this.scrubStep,
    this.tooltip,
    this.onScrubStart,
    this.onScrubChange,
    this.onScrubEnd,
    this.onTap,
  });

  final String displayText;
  final double currentValue;
  final double scrubStep;
  final String? tooltip;
  final VoidCallback? onScrubStart;
  final ValueChanged<double>? onScrubChange;
  final VoidCallback? onScrubEnd;
  final VoidCallback? onTap;

  @override
  State<_ScrubbyNumberValue> createState() => _ScrubbyNumberValueState();
}

class _ScrubbyNumberValueState extends State<_ScrubbyNumberValue> {
  double _dragValue = 0.0;
  bool _isDragging = false;
  bool _isHovering = false;

  @override
  Widget build(BuildContext context) {
    final canScrub = widget.onScrubChange != null;
    final textChild = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          widget.displayText,
          maxLines: 1,
          style: TextStyle(
            fontSize: 11.5,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
            color: _isDragging
                ? EditorTheme.textPrimary
                : (_isHovering ? EditorTheme.accentHover : EditorTheme.selection),
            decoration: (_isDragging || _isHovering)
                ? TextDecoration.underline
                : TextDecoration.none,
            decorationColor: EditorTheme.selection,
          ),
        ),
      ),
    );

    if (!canScrub) {
      return InkWell(onTap: widget.onTap, child: textChild);
    }

    return Tooltip(
      message: widget.tooltip ?? 'Arraste para os lados para ajustar • Clique para digitar',
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        onEnter: (_) => setState(() => _isHovering = true),
        onExit: (_) => setState(() => _isHovering = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onHorizontalDragStart: (_) {
            _dragValue = widget.currentValue;
            _isDragging = true;
            setState(() {});
            widget.onScrubStart?.call();
          },
          onHorizontalDragUpdate: (d) {
            _dragValue += d.delta.dx * widget.scrubStep;
            widget.onScrubChange?.call(_dragValue);
          },
          onHorizontalDragEnd: (_) {
            _isDragging = false;
            if (mounted) setState(() {});
            widget.onScrubEnd?.call();
          },
          onHorizontalDragCancel: () {
            if (_isDragging) {
              _isDragging = false;
              if (mounted) setState(() {});
              widget.onScrubEnd?.call();
            }
          },
          child: textChild,
        ),
      ),
    );
  }
}
