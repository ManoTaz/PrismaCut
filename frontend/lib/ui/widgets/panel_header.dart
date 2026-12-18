import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Fornece o identificador do painel atual para que seu cabeçalho possa ser arrastado.
class PanelDragScope extends InheritedWidget {
  const PanelDragScope({
    super.key,
    required this.panelId,
    required super.child,
  });

  final String panelId;

  static String? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<PanelDragScope>()?.panelId;
  }

  @override
  bool updateShouldNotify(covariant PanelDragScope oldWidget) {
    return oldWidget.panelId != panelId;
  }
}

/// Cabeçalho minimalista compartilhado entre todos os painéis modulares superiores.
class PanelHeader extends StatelessWidget {
  const PanelHeader({
    super.key,
    required this.title,
    this.icon,
    this.accentColor,
    this.trailing,
    this.onMoveLeft,
    this.onMoveRight,
    this.onClose,
  });

  final String title;
  final IconData? icon;
  final Color? accentColor;
  final Widget? trailing;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28.0,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: EditorTheme.bgDark,
        border: Border(bottom: BorderSide(color: EditorTheme.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showMoveButtons = constraints.maxWidth >= 90.0;
          final showCloseButton = constraints.maxWidth >= 48.0;
          final visibleActions =
              (showMoveButtons && onMoveLeft != null ? 1 : 0) +
              (showMoveButtons && onMoveRight != null ? 1 : 0) +
              (showCloseButton && onClose != null ? 1 : 0);
          final fixedWidth = (icon != null ? 19.0 : 0.0) +
              (visibleActions * 22.0) +
              (trailing != null ? 4.0 : 0.0);
          final remaining = math.max(0.0, constraints.maxWidth - fixedWidth);
          final minTitleWidth = math.min(56.0, remaining * 0.5);
          final maxTrailingWidth = math.max(0.0, remaining - minTitleWidth);

          final showIcon = icon != null && remaining >= 42.0;
          final dragId = PanelDragScope.maybeOf(context);
          final titleRow = Row(
            children: [
              if (showIcon) ...[
                Icon(
                  icon,
                  size: 13,
                  color: accentColor ?? EditorTheme.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                    color: EditorTheme.textPrimary,
                  ),
                ),
              ),
            ],
          );

          final draggableTitle = dragId == null
              ? titleRow
              : MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Draggable<String>(
                    data: dragId,
                    dragAnchorStrategy: pointerDragAnchorStrategy,
                    feedback: Material(
                      color: Colors.transparent,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: EditorTheme.bgElevated.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: EditorTheme.accentBlue),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (icon != null) ...[
                              Icon(icon, size: 13, color: EditorTheme.accentBlue),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              title,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: EditorTheme.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    child: titleRow,
                  ),
                );

          return Row(
            children: [
              Expanded(child: draggableTitle),
              if (trailing != null && maxTrailingWidth > 0) ...[
                const SizedBox(width: 4),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxTrailingWidth),
                  child: DefaultTextStyle.merge(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    child: trailing!,
                  ),
                ),
              ],
              if (showMoveButtons && onMoveLeft != null)
                _HeaderIconButton(
                  icon: Icons.chevron_left,
                  tooltip: 'Mover painel para a esquerda',
                  onPressed: onMoveLeft!,
                ),
              if (showMoveButtons && onMoveRight != null)
                _HeaderIconButton(
                  icon: Icons.chevron_right,
                  tooltip: 'Mover painel para a direita',
                  onPressed: onMoveRight!,
                ),
              if (showCloseButton && onClose != null)
                _HeaderIconButton(
                  icon: Icons.close,
                  tooltip: 'Ocultar painel',
                  iconSize: 13,
                  onPressed: onClose!,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconSize = 14,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          width: 22,
          height: 22,
          child: Icon(
            icon,
            size: iconSize,
            color: EditorTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}
