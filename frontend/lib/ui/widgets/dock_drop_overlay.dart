import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../models/dock_layout.dart';

/// Calcula em qual das 5 zonas (centro, esquerda, direita, topo, baixo) o cursor está.
DockDropZone hitTestDockZone(Offset localPos, Size size) {
  if (size.width <= 0 || size.height <= 0) return DockDropZone.center;
  final nx = (localPos.dx / size.width).clamp(0.0, 1.0);
  final ny = (localPos.dy / size.height).clamp(0.0, 1.0);

  // Zona central (agrupar em abas)
  if (nx >= 0.24 && nx <= 0.76 && ny >= 0.24 && ny <= 0.76) {
    return DockDropZone.center;
  }

  // Trapezóides externos determinados pela menor distância até cada borda
  final dLeft = nx;
  final dRight = 1.0 - nx;
  final dTop = ny;
  final dBottom = 1.0 - ny;

  final minD = [dLeft, dRight, dTop, dBottom].reduce((a, b) => a < b ? a : b);
  if (minD == dTop) return DockDropZone.top;
  if (minD == dBottom) return DockDropZone.bottom;
  if (minD == dLeft) return DockDropZone.left;
  return DockDropZone.right;
}

/// Wrapper que torna qualquer nó folha (`DockTabsNode`) um alvo de drop de 5 zonas estilo Premiere.
class DockTargetSlot extends StatefulWidget {
  const DockTargetSlot({
    super.key,
    required this.tabsNodeId,
    required this.panelIds,
    required this.onDock,
    required this.child,
  });

  final String tabsNodeId;
  final List<String> panelIds;
  final void Function(String draggedId, DockDropZone zone) onDock;
  final Widget child;

  @override
  State<DockTargetSlot> createState() => _DockTargetSlotState();
}

class _DockTargetSlotState extends State<DockTargetSlot> {
  DockDropZone? _hoverZone;

  void _updateHover(Offset globalPos) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(globalPos);
    final next = hitTestDockZone(local, box.size);
    if (next != _hoverZone) {
      setState(() => _hoverZone = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) {
        // Não faz sentido soltar um painel solitário sobre ele mesmo
        if (widget.panelIds.length == 1 &&
            widget.panelIds.first == details.data) {
          return false;
        }
        _updateHover(details.offset);
        return true;
      },
      onMove: (details) => _updateHover(details.offset),
      onLeave: (_) {
        if (_hoverZone != null) {
          setState(() => _hoverZone = null);
        }
      },
      onAcceptWithDetails: (details) {
        final box = context.findRenderObject() as RenderBox?;
        final zone = (box != null && box.hasSize)
            ? hitTestDockZone(box.globalToLocal(details.offset), box.size)
            : (_hoverZone ?? DockDropZone.center);
        setState(() => _hoverZone = null);
        widget.onDock(details.data, zone);
      },
      builder: (context, candidates, _) {
        final active = candidates.isNotEmpty && _hoverZone != null;
        return Stack(
          children: [
            widget.child,
            if (active)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _DockDropOverlayPainter(zone: _hoverZone!),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DockDropOverlayPainter extends CustomPainter {
  const _DockDropOverlayPainter({required this.zone});

  final DockDropZone zone;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final insetX = w * 0.24;
    final insetY = h * 0.24;

    final innerRect = Rect.fromLTRB(insetX, insetY, w - insetX, h - insetY);

    Path zonePath(DockDropZone z) {
      return switch (z) {
        DockDropZone.center => Path()..addRect(innerRect),
        DockDropZone.top => Path()
          ..moveTo(0, 0)
          ..lineTo(w, 0)
          ..lineTo(innerRect.right, innerRect.top)
          ..lineTo(innerRect.left, innerRect.top)
          ..close(),
        DockDropZone.bottom => Path()
          ..moveTo(innerRect.left, innerRect.bottom)
          ..lineTo(innerRect.right, innerRect.bottom)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close(),
        DockDropZone.left => Path()
          ..moveTo(0, 0)
          ..lineTo(innerRect.left, innerRect.top)
          ..lineTo(innerRect.left, innerRect.bottom)
          ..lineTo(0, h)
          ..close(),
        DockDropZone.right => Path()
          ..moveTo(innerRect.right, innerRect.top)
          ..lineTo(w, 0)
          ..lineTo(w, h)
          ..lineTo(innerRect.right, innerRect.bottom)
          ..close(),
      };
    }

    // Fundo leve em todo o painel alvo
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = EditorTheme.bgVoid.withValues(alpha: 0.35),
    );

    // Destaque roxo translúcido na zona ativa
    final activePath = zonePath(zone);
    canvas.drawPath(
      activePath,
      Paint()..color = EditorTheme.accent.withValues(alpha: 0.32),
    );

    // Linhas guias dos trapezóides (estilo Premiere)
    final guidePaint = Paint()
      ..color = EditorTheme.textPrimary.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    canvas.drawRect(innerRect, guidePaint);
    canvas.drawLine(Offset.zero, innerRect.topLeft, guidePaint);
    canvas.drawLine(Offset(w, 0), innerRect.topRight, guidePaint);
    canvas.drawLine(Offset(0, h), innerRect.bottomLeft, guidePaint);
    canvas.drawLine(Offset(w, h), innerRect.bottomRight, guidePaint);

    // Borda forte da zona ativa
    canvas.drawPath(
      activePath,
      Paint()
        ..color = EditorTheme.accentBlue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _DockDropOverlayPainter oldDelegate) {
    return oldDelegate.zone != zone;
  }
}

/// Barra de abas exibida quando múltiplos módulos são acoplados no mesmo espaço.
class DockTabBar extends StatelessWidget {
  const DockTabBar({
    super.key,
    required this.panelIds,
    required this.activeIndex,
    required this.labelBuilder,
    required this.iconBuilder,
    required this.onSelectTab,
    required this.onCloseTab,
  });

  final List<String> panelIds;
  final int activeIndex;
  final String Function(String panelId) labelBuilder;
  final IconData Function(String panelId) iconBuilder;
  final ValueChanged<int> onSelectTab;
  final ValueChanged<String> onCloseTab;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      decoration: const BoxDecoration(
        color: EditorTheme.bgDark,
        border: Border(bottom: BorderSide(color: EditorTheme.border)),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: panelIds.length,
        itemBuilder: (context, idx) {
          final id = panelIds[idx];
          final isActive = idx == activeIndex;
          final label = labelBuilder(id);
          final icon = iconBuilder(id);

          final tabChip = InkWell(
            onTap: () => onSelectTab(idx),
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: isActive ? EditorTheme.bgPanel : EditorTheme.bgDark,
                border: Border(
                  top: BorderSide(
                    color: isActive ? EditorTheme.accentBlue : Colors.transparent,
                    width: 2,
                  ),
                  right: const BorderSide(color: EditorTheme.border),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 12.5,
                    color: isActive
                        ? EditorTheme.accentBlue
                        : EditorTheme.textSecondary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                      color: isActive
                          ? EditorTheme.textPrimary
                          : EditorTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 5),
                  InkWell(
                    onTap: () => onCloseTab(id),
                    borderRadius: BorderRadius.circular(3),
                    child: const Icon(
                      Icons.close,
                      size: 12,
                      color: EditorTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );

          return MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Draggable<String>(
              data: id,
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
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 13, color: EditorTheme.accentBlue),
                      const SizedBox(width: 6),
                      Text(
                        label,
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
              child: tabChip,
            ),
          );
        },
      ),
    );
  }
}
