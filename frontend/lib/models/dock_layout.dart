import 'package:flutter/material.dart';

/// Zonas de acoplamento ao soltar um painel sobre outro (estilo Premiere Pro).
enum DockDropZone { center, left, right, top, bottom }

/// Nó da árvore recursiva de layout modular.
sealed class DockNode {
  const DockNode();

  Map<String, dynamic> toJson();

  static DockNode fromJson(Map<String, dynamic> json) {
    final type = json['type']?.toString();
    if (type == 'split') {
      final axis = json['axis'] == 'vertical' ? Axis.vertical : Axis.horizontal;
      final rawChildren = json['children'];
      final rawWeights = json['weights'];
      final children = <DockNode>[];
      final weights = <double>[];
      if (rawChildren is List) {
        for (var i = 0; i < rawChildren.length; i++) {
          final item = rawChildren[i];
          if (item is Map<String, dynamic>) {
            children.add(DockNode.fromJson(item));
          } else if (item is Map) {
            children.add(DockNode.fromJson(Map<String, dynamic>.from(item)));
          } else {
            continue;
          }
          final w = (rawWeights is List && i < rawWeights.length && rawWeights[i] is num)
              ? (rawWeights[i] as num).toDouble().clamp(0.05, 100.0)
              : 1.0;
          weights.add(w);
        }
      }
      if (children.isEmpty) {
        return const DockTabsNode(id: 'empty', panelIds: ['preview']);
      }
      if (children.length == 1) {
        return children.first;
      }
      return DockSplitNode(axis: axis, children: children, weights: weights);
    }

    final rawIds = json['panel_ids'];
    final panelIds = <String>[];
    if (rawIds is List) {
      for (final item in rawIds) {
        final s = item.toString();
        if (s.isNotEmpty && !panelIds.contains(s)) {
          panelIds.add(s);
        }
      }
    }
    if (panelIds.isEmpty) {
      panelIds.add('preview');
    }
    final activeIdx = (json['active_index'] is num)
        ? (json['active_index'] as num).toInt().clamp(0, panelIds.length - 1)
        : 0;
    return DockTabsNode(
      id: json['id']?.toString() ?? panelIds.join('_'),
      panelIds: panelIds,
      activeIndex: activeIdx,
    );
  }

  /// Constrói a árvore padrão oficial do Prisma Cut.
  factory DockNode.defaultTree({bool timelineOnTop = false}) {
    const mediaAndPresets = DockSplitNode(
      axis: Axis.horizontal,
      weights: [0.5235, 0.4765],
      children: [
        DockTabsNode(id: 'slot_media', panelIds: ['media']),
        DockTabsNode(id: 'slot_presets', panelIds: ['presets']),
      ],
    );
    const leftColumn = DockSplitNode(
      axis: Axis.vertical,
      weights: [0.9315, 0.0685],
      children: [
        mediaAndPresets,
        DockTabsNode(id: 'slot_toolbar', panelIds: ['toolbar']),
      ],
    );
    const topRow = DockSplitNode(
      axis: Axis.horizontal,
      weights: [0.3701, 0.2973, 0.0698, 0.2628],
      children: [
        leftColumn,
        DockTabsNode(id: 'slot_preview', panelIds: ['preview']),
        DockTabsNode(id: 'slot_audioMeter', panelIds: ['audioMeter']),
        DockTabsNode(id: 'slot_inspector', panelIds: ['inspector']),
      ],
    );
    const timelineSlot = DockTabsNode(
      id: 'slot_timeline',
      panelIds: ['timeline'],
    );
    return DockSplitNode(
      axis: Axis.vertical,
      weights: timelineOnTop ? const [0.3860, 0.6140] : const [0.6140, 0.3860],
      children: timelineOnTop
          ? const [timelineSlot, topRow]
          : const [topRow, timelineSlot],
    );
  }

  /// Lista todos os IDs de painéis presentes nesta subárvore.
  List<String> collectPanelIds();

  /// Remove um `panelId` da árvore, colapsando splits com apenas 1 filho.
  DockNode? removePanel(String panelId);

  /// Garante que um `panelId` visível exista na árvore (caso tenha sido adicionado depois).
  DockNode ensurePanel(String panelId);

  /// Atualiza o índice ativo de um `DockTabsNode` específico.
  DockNode setActiveTab(String tabsNodeId, int index);

  /// Atualiza os pesos de um `DockSplitNode` no caminho especificado.
  DockNode updateSplitWeights(List<int> path, List<double> nextWeights);

  /// Move `draggedId` para a `zone` de `targetTabsNodeId`.
  DockNode dockPanel({
    required String draggedId,
    required String targetTabsNodeId,
    required DockDropZone zone,
  }) {
    final withoutDragged = removePanel(draggedId);
    if (withoutDragged == null) {
      return DockTabsNode(id: 'slot_$draggedId', panelIds: [draggedId]);
    }
    return withoutDragged._insertPanel(
      draggedId: draggedId,
      targetTabsNodeId: targetTabsNodeId,
      zone: zone,
    );
  }

  DockNode _insertPanel({
    required String draggedId,
    required String targetTabsNodeId,
    required DockDropZone zone,
  });
}

class DockTabsNode extends DockNode {
  const DockTabsNode({
    required this.id,
    required this.panelIds,
    this.activeIndex = 0,
  });

  final String id;
  final List<String> panelIds;
  final int activeIndex;

  String get activePanelId =>
      panelIds[activeIndex.clamp(0, panelIds.length - 1)];

  @override
  Map<String, dynamic> toJson() => {
        'type': 'tabs',
        'id': id,
        'panel_ids': panelIds,
        'active_index': activeIndex,
      };

  @override
  List<String> collectPanelIds() => List<String>.from(panelIds);

  @override
  DockNode? removePanel(String panelId) {
    if (!panelIds.contains(panelId)) return this;
    final next = panelIds.where((id) => id != panelId).toList();
    if (next.isEmpty) return null;
    return DockTabsNode(
      id: id,
      panelIds: next,
      activeIndex: activeIndex.clamp(0, next.length - 1),
    );
  }

  @override
  DockNode ensurePanel(String panelId) {
    if (collectPanelIds().contains(panelId)) return this;
    return DockSplitNode(
      axis: Axis.horizontal,
      weights: const [0.80, 0.20],
      children: [
        this,
        DockTabsNode(id: 'slot_$panelId', panelIds: [panelId]),
      ],
    );
  }

  @override
  DockNode setActiveTab(String tabsNodeId, int index) {
    if (id != tabsNodeId) return this;
    return DockTabsNode(
      id: id,
      panelIds: panelIds,
      activeIndex: index.clamp(0, panelIds.length - 1),
    );
  }

  @override
  DockNode updateSplitWeights(List<int> path, List<double> nextWeights) => this;

  @override
  DockNode _insertPanel({
    required String draggedId,
    required String targetTabsNodeId,
    required DockDropZone zone,
  }) {
    if (id != targetTabsNodeId) return this;

    if (zone == DockDropZone.center) {
      final next = [...panelIds, draggedId];
      return DockTabsNode(
        id: id,
        panelIds: next,
        activeIndex: next.length - 1,
      );
    }

    final newLeaf = DockTabsNode(
      id: 'slot_${draggedId}_${DateTime.now().microsecondsSinceEpoch}',
      panelIds: [draggedId],
    );
    final isHorizontal =
        zone == DockDropZone.left || zone == DockDropZone.right;
    final insertBefore =
        zone == DockDropZone.left || zone == DockDropZone.top;
    final newWeight = draggedId == 'toolbar' ? 0.14 : 0.30;
    final oldWeight = 1.0 - newWeight;

    return DockSplitNode(
      axis: isHorizontal ? Axis.horizontal : Axis.vertical,
      children: insertBefore ? [newLeaf, this] : [this, newLeaf],
      weights: insertBefore ? [newWeight, oldWeight] : [oldWeight, newWeight],
    );
  }
}

class DockSplitNode extends DockNode {
  const DockSplitNode({
    required this.axis,
    required this.children,
    required this.weights,
  });

  final Axis axis;
  final List<DockNode> children;
  final List<double> weights;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'split',
        'axis': axis == Axis.vertical ? 'vertical' : 'horizontal',
        'weights': weights,
        'children': [for (final c in children) c.toJson()],
      };

  @override
  List<String> collectPanelIds() => [
        for (final c in children) ...c.collectPanelIds(),
      ];

  @override
  DockNode? removePanel(String panelId) {
    final nextChildren = <DockNode>[];
    final nextWeights = <double>[];
    for (var i = 0; i < children.length; i++) {
      final updated = children[i].removePanel(panelId);
      if (updated != null) {
        nextChildren.add(updated);
        nextWeights.add(i < weights.length ? weights[i] : 1.0);
      }
    }
    if (nextChildren.isEmpty) return null;
    if (nextChildren.length == 1) return nextChildren.first;
    final sum = nextWeights.fold<double>(0.0, (a, b) => a + b);
    final normalized = sum > 0
        ? [for (final w in nextWeights) w / sum]
        : List<double>.filled(nextChildren.length, 1.0 / nextChildren.length);
    return DockSplitNode(
      axis: axis,
      children: nextChildren,
      weights: normalized,
    );
  }

  @override
  DockNode ensurePanel(String panelId) {
    if (collectPanelIds().contains(panelId)) return this;
    final w = panelId == 'toolbar' ? 0.08 : 0.20;
    final scale = 1.0 - w;
    return DockSplitNode(
      axis: axis,
      children: [
        ...children,
        DockTabsNode(id: 'slot_$panelId', panelIds: [panelId]),
      ],
      weights: [
        for (final oldW in weights) oldW * scale,
        w,
      ],
    );
  }

  @override
  DockNode setActiveTab(String tabsNodeId, int index) {
    return DockSplitNode(
      axis: axis,
      weights: weights,
      children: [
        for (final c in children) c.setActiveTab(tabsNodeId, index),
      ],
    );
  }

  @override
  DockNode updateSplitWeights(List<int> path, List<double> nextWeights) {
    if (path.isEmpty) {
      return DockSplitNode(
        axis: axis,
        children: children,
        weights: nextWeights,
      );
    }
    final idx = path.first;
    if (idx < 0 || idx >= children.length) return this;
    final updated = [
      for (var i = 0; i < children.length; i++)
        i == idx
            ? children[i].updateSplitWeights(path.sublist(1), nextWeights)
            : children[i],
    ];
    return DockSplitNode(
      axis: axis,
      children: updated,
      weights: weights,
    );
  }

  @override
  DockNode _insertPanel({
    required String draggedId,
    required String targetTabsNodeId,
    required DockDropZone zone,
  }) {
    final nextChildren = <DockNode>[];
    final nextWeights = <double>[];
    final sameAxis =
        (axis == Axis.horizontal &&
            (zone == DockDropZone.left || zone == DockDropZone.right)) ||
        (axis == Axis.vertical &&
            (zone == DockDropZone.top || zone == DockDropZone.bottom));

    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      final childW = i < weights.length ? weights[i] : 1.0 / children.length;

      // Se o alvo direto está neste nível e o eixo coincide, insere como irmão no mesmo SplitNode!
      if (child is DockTabsNode &&
          child.id == targetTabsNodeId &&
          sameAxis &&
          zone != DockDropZone.center) {
        final insertBefore =
            zone == DockDropZone.left || zone == DockDropZone.top;
        final fraction = draggedId == 'toolbar' ? 0.18 : 0.35;
        final newW = childW * fraction;
        final remainW = childW * (1.0 - fraction);
        final newLeaf = DockTabsNode(
          id: 'slot_${draggedId}_${DateTime.now().microsecondsSinceEpoch}',
          panelIds: [draggedId],
        );
        if (insertBefore) {
          nextChildren.addAll([newLeaf, child]);
          nextWeights.addAll([newW, remainW]);
        } else {
          nextChildren.addAll([child, newLeaf]);
          nextWeights.addAll([remainW, newW]);
        }
      } else {
        nextChildren.add(
          child._insertPanel(
            draggedId: draggedId,
            targetTabsNodeId: targetTabsNodeId,
            zone: zone,
          ),
        );
        nextWeights.add(childW);
      }
    }

    return DockSplitNode(
      axis: axis,
      children: nextChildren,
      weights: nextWeights,
    );
  }
}
