import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../state/timeline_controller.dart';
import '../widgets/panel_header.dart';

/// Barra de ferramentas modular e acoplável.
/// Adapta automaticamente entre layout vertical e horizontal conforme o espaço disponível.
class ToolbarPanel extends StatelessWidget {
  const ToolbarPanel({
    super.key,
    required this.controller,
    this.onAddMarker,
    this.headerWrapper,
    this.onMoveLeft,
    this.onMoveRight,
    this.onClose,
  });

  final TimelineController controller;
  final VoidCallback? onAddMarker;
  final Widget Function(Widget header)? headerWrapper;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final isVertical =
                constraints.maxHeight > constraints.maxWidth * 1.15 &&
                constraints.maxWidth < 180;

            return Container(
              decoration: const BoxDecoration(
                color: EditorTheme.bgPanel,
                border: Border(
                  left: BorderSide(color: EditorTheme.border),
                  right: BorderSide(color: EditorTheme.border),
                  bottom: BorderSide(color: EditorTheme.border),
                ),
              ),
              child: isVertical
                  ? _buildVertical(context)
                  : _buildHorizontal(context),
            );
          },
        );
      },
    );
  }

  Widget _buildVertical(BuildContext context) {
    final compactHeader = PanelHeader(
      title: 'Ferr.',
      icon: Icons.build_outlined,
    );
    return Column(
      children: [
        headerWrapper != null ? headerWrapper!(compactHeader) : compactHeader,
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: _buildToolWidgets(vertical: true),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHorizontal(BuildContext context) {
    final dragStrip = Container(
      width: 24,
      height: double.infinity,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: EditorTheme.bgDark,
        border: Border(right: BorderSide(color: EditorTheme.border)),
      ),
      child: const Tooltip(
        message: 'Arrastar barra de ferramentas',
        child: Icon(
          Icons.drag_indicator,
          size: 14,
          color: EditorTheme.textSecondary,
        ),
      ),
    );

    final dragId = PanelDragScope.maybeOf(context);
    final effectiveStrip = headerWrapper != null
        ? headerWrapper!(dragStrip)
        : (dragId == null
            ? dragStrip
            : MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Draggable<String>(
                  data: dragId,
                  dragAnchorStrategy: pointerDragAnchorStrategy,
                  feedback: Material(
                    color: Colors.transparent,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: EditorTheme.bgElevated.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: EditorTheme.accentBlue),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.build_outlined, size: 13, color: EditorTheme.accentBlue),
                          SizedBox(width: 6),
                          Text(
                            'Ferramentas',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: EditorTheme.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  child: dragStrip,
                ),
              ));

    return Row(
      children: [
        effectiveStrip,
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: _buildToolWidgets(vertical: false),
            ),
          ),
        ),
        if (onMoveLeft != null)
          IconButton(
            icon: const Icon(Icons.chevron_left, size: 15),
            tooltip: 'Mover para esquerda',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 24, height: 24),
            onPressed: onMoveLeft,
          ),
        if (onMoveRight != null)
          IconButton(
            icon: const Icon(Icons.chevron_right, size: 15),
            tooltip: 'Mover para direita',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 24, height: 24),
            onPressed: onMoveRight,
          ),
      ],
    );
  }

  List<Widget> _buildToolWidgets({required bool vertical}) {
    final divider = vertical
        ? const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: Divider(height: 1, thickness: 1, color: EditorTheme.border),
          )
        : Container(
            width: 1,
            height: 20,
            margin: const EdgeInsets.symmetric(horizontal: 5),
            color: EditorTheme.border,
          );

    final selectedCount = controller.selectedClipIds.length;

    return [
      _ToolIconBtn(
        icon: Icons.near_me_outlined,
        tooltip: 'Seleção (V)',
        selected: controller.activeTool == EditorTool.select,
        onPressed: () => controller.setTool(EditorTool.select),
      ),
      _ToolIconBtn(
        icon: Icons.content_cut,
        tooltip: 'Navalha (C)',
        selected: controller.activeTool == EditorTool.razor,
        onPressed: () => controller.setTool(EditorTool.razor),
      ),
      _ToolIconBtn(
        icon: Icons.double_arrow,
        tooltip: 'Selecionar Faixa à Frente (A) — segure Shift para trás',
        selected: controller.activeTool == EditorTool.trackSelect,
        onPressed: () => controller.setTool(EditorTool.trackSelect),
      ),
      divider,
      _ToolIconBtn(
        icon: Icons.grid_on,
        tooltip: 'Encaixe Magnético (Snap)',
        selected: controller.snappingEnabled,
        onPressed: controller.toggleSnapping,
      ),
      _ToolIconBtn(
        icon: controller.linkedSelectionEnabled
            ? Icons.link
            : Icons.link_off,
        tooltip: controller.linkedSelectionEnabled
            ? 'Seleção Vinculada: Ativada (Alt+Clique para ignorar)'
            : 'Seleção Vinculada: Desativada (seleciona clipes individuais)',
        selected: controller.linkedSelectionEnabled,
        onPressed: controller.toggleLinkedSelection,
      ),
      divider,
      _ToolIconBtn(
        icon: Icons.undo,
        tooltip: 'Desfazer (Ctrl+Z)',
        onPressed: controller.canUndo ? controller.undo : null,
      ),
      _ToolIconBtn(
        icon: Icons.redo,
        tooltip: 'Refazer (Ctrl+Y)',
        onPressed: controller.canRedo ? controller.redo : null,
      ),
      divider,
      _ToolIconBtn(
        icon: Icons.link,
        tooltip: 'Vincular A/V selecionados (Ctrl+L)',
        onPressed: selectedCount >= 2 ? controller.linkSelectedClips : null,
      ),
      _ToolIconBtn(
        icon: Icons.link_off,
        tooltip: 'Desvincular selecionados',
        onPressed: selectedCount >= 1 ? controller.unlinkSelectedClips : null,
      ),
      divider,
      _ToolIconBtn(
        icon: Icons.first_page,
        tooltip: 'Marcar In (I)',
        selected: controller.rangeInFrame != null,
        onPressed: () => controller.setRangeIn(controller.playheadFrame),
      ),
      _ToolIconBtn(
        icon: Icons.last_page,
        tooltip: 'Marcar Out (O)',
        selected: controller.rangeOutFrame != null,
        onPressed: () => controller.setRangeOut(controller.playheadFrame),
      ),
      _ToolIconBtn(
        icon: Icons.clear,
        tooltip: 'Limpar Seleção I/O (Ctrl+Shift+X)',
        onPressed: (controller.rangeInFrame != null ||
                controller.rangeOutFrame != null)
            ? controller.clearRange
            : null,
      ),
      if (onAddMarker != null) ...[
        divider,
        _ToolIconBtn(
          icon: Icons.bookmark_add_outlined,
          tooltip: 'Adicionar Marcador (M)',
          onPressed: onAddMarker,
        ),
      ],
      divider,
      _ToolIconBtn(
        icon: Icons.zoom_out,
        tooltip: 'Menos Zoom',
        onPressed: () =>
            controller.setZoom(controller.zoomPixelsPerFrame * 0.78),
      ),
      _ToolIconBtn(
        icon: Icons.zoom_in,
        tooltip: 'Mais Zoom',
        onPressed: () =>
            controller.setZoom(controller.zoomPixelsPerFrame * 1.28),
      ),
    ];
  }
}

class _ToolIconBtn extends StatelessWidget {
  const _ToolIconBtn({
    required this.icon,
    required this.tooltip,
    this.selected = false,
    this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          width: 30,
          height: 30,
          margin: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            color: selected
                ? EditorTheme.accentBlue.withValues(alpha: 0.22)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
            border: selected
                ? Border.all(color: EditorTheme.accentBlue, width: 1)
                : null,
          ),
          child: Icon(
            icon,
            size: 16,
            color: !enabled
                ? EditorTheme.textSecondary.withValues(alpha: 0.35)
                : (selected ? EditorTheme.accentBlue : EditorTheme.textPrimary),
          ),
        ),
      ),
    );
  }
}
