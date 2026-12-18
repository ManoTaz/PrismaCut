import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../models/project_models.dart';
import '../widgets/panel_header.dart';

class PresetsPanel extends StatefulWidget {
  const PresetsPanel({
    super.key,
    required this.presets,
    required this.onRemovePreset,
    this.onApplyPreset,
    this.onSaveFromSelection,
    this.canApplyToSelection = false,
    this.width = 220,
    this.onMoveLeft,
    this.onMoveRight,
    this.onClose,
  });

  final List<TransformPreset> presets;
  final ValueChanged<TransformPreset> onRemovePreset;
  final ValueChanged<TransformPreset>? onApplyPreset;
  final VoidCallback? onSaveFromSelection;
  final bool canApplyToSelection;
  final double width;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onClose;

  @override
  State<PresetsPanel> createState() => _PresetsPanelState();
}

class _PresetsPanelState extends State<PresetsPanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _presetSummary(TransformPreset p) {
    final parts = <String>[];
    if (p.scale != null) parts.add('Escala ${(p.scale! * 100).round()}%');
    if (p.posX != null || p.posY != null) {
      parts.add('Pos (${p.posX?.round() ?? 0}, ${p.posY?.round() ?? 0})');
    }
    if (p.rotationDeg != null) parts.add('Rot ${p.rotationDeg!.round()}°');
    return parts.isEmpty ? 'Vazio' : parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final canSave = widget.onSaveFromSelection != null && widget.canApplyToSelection;
    final canApply = widget.canApplyToSelection && widget.onApplyPreset != null;

    final filtered = widget.presets.where((p) {
      if (_searchQuery.isEmpty) return true;
      return p.name.toLowerCase().contains(_searchQuery.toLowerCase());
    }).toList();

    return Container(
      width: widget.width,
      decoration: const BoxDecoration(
        color: EditorTheme.bgPanel,
        border: Border(right: BorderSide(color: EditorTheme.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelHeader(
            title: 'Presets',
            icon: Icons.tune,
            accentColor: EditorTheme.accentAmber,
            onMoveLeft: widget.onMoveLeft,
            onMoveRight: widget.onMoveRight,
            onClose: widget.onClose,
            trailing: canSave
                ? Tooltip(
                    message: 'Salvar preset do clipe selecionado',
                    child: InkWell(
                      onTap: widget.onSaveFromSelection,
                      borderRadius: BorderRadius.circular(3),
                      child: const SizedBox(
                        width: 22,
                        height: 22,
                        child: Icon(
                          Icons.add,
                          size: 15,
                          color: EditorTheme.accentAmber,
                        ),
                      ),
                    ),
                  )
                : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'Buscar preset...',
                prefixIcon: const Icon(Icons.search, size: 15, color: EditorTheme.textMuted),
                prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Limpar busca',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                        icon: const Icon(Icons.close, size: 14, color: EditorTheme.textSecondary),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                suffixIconConstraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                contentPadding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
              ),
              style: const TextStyle(fontSize: 11, color: EditorTheme.textPrimary),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: widget.presets.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Nenhum preset salvo.\nSalve pelo Inspetor ou menu do clipe.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: EditorTheme.textMuted, fontSize: 11),
                      ),
                    ),
                  )
                : filtered.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            'Nenhum preset encontrado.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: EditorTheme.textMuted, fontSize: 11),
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(8),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 4),
                        itemBuilder: (context, index) {
                          final preset = filtered[index];
                          final card = Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(
                              color: EditorTheme.bgTrack,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: EditorTheme.border),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.tune,
                                  size: 15,
                                  color: EditorTheme.accentAmber,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        preset.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: EditorTheme.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _presetSummary(preset),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: EditorTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                IconButton(
                                  tooltip: canApply
                                      ? 'Aplicar preset ao clipe selecionado'
                                      : 'Selecione um clipe de vídeo desbloqueado',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.auto_fix_high,
                                    size: 14,
                                    color: canApply
                                        ? EditorTheme.accentAmber
                                        : EditorTheme.textMuted.withValues(alpha: 0.4),
                                  ),
                                  onPressed: canApply ? () => widget.onApplyPreset!(preset) : null,
                                ),
                                IconButton(
                                  tooltip: 'Excluir preset',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 14,
                                    color: EditorTheme.textSecondary,
                                  ),
                                  onPressed: () => widget.onRemovePreset(preset),
                                ),
                              ],
                            ),
                          );

                          return Draggable<TransformPreset>(
                            data: preset,
                            feedback: Material(
                              color: Colors.transparent,
                              child: Container(
                                width: 210,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: EditorTheme.accentAmber.withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: Colors.white),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.tune, size: 15, color: Colors.black),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        preset.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Colors.black,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            childWhenDragging: Opacity(opacity: 0.45, child: card),
                            child: GestureDetector(
                              onDoubleTap: canApply ? () => widget.onApplyPreset!(preset) : null,
                              child: card,
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
