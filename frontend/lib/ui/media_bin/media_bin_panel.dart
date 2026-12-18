import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/timecode.dart';
import '../../models/project_models.dart';
import '../widgets/panel_header.dart';

enum _MediaSortMode {
  name('Nome'),
  type('Tipo'),
  duration('Duração');

  const _MediaSortMode(this.label);
  final String label;
}

class MediaBinPanel extends StatefulWidget {
  const MediaBinPanel({
    super.key,
    required this.assets,
    required this.filmstrips,
    required this.timebase,
    required this.isImporting,
    required this.onImportPressed,
    required this.onAddAssetToTimeline,
    required this.onPreviewAsset,
    required this.onRemoveAsset,
    required this.onRelocateAsset,
    this.onRemoveUnusedAssets,
    this.usageCounts = const {},
    this.width = 250,
    this.onMoveLeft,
    this.onMoveRight,
    this.onClose,
  });

  final List<MediaAsset> assets;
  final Map<String, List<({double timeSec, String path})>> filmstrips;
  final int timebase;
  final bool isImporting;
  final VoidCallback onImportPressed;
  final ValueChanged<MediaAsset> onAddAssetToTimeline;
  final ValueChanged<MediaAsset> onPreviewAsset;
  final ValueChanged<MediaAsset> onRemoveAsset;
  final ValueChanged<MediaAsset> onRelocateAsset;
  final VoidCallback? onRemoveUnusedAssets;
  final Map<String, int> usageCounts;
  final double width;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onClose;

  @override
  State<MediaBinPanel> createState() => _MediaBinPanelState();
}

class _MediaBinPanelState extends State<MediaBinPanel> {
  String _searchQuery = '';
  MediaType? _typeFilter;
  _MediaSortMode _sortMode = _MediaSortMode.name;
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  IconData _iconForType(MediaType type) {
    switch (type) {
      case MediaType.video:
        return Icons.movie_outlined;
      case MediaType.audio:
        return Icons.audiotrack_outlined;
      case MediaType.image:
        return Icons.image_outlined;
      case MediaType.composition:
        return Icons.layers_outlined;
    }
  }

  String _fileNameOf(MediaAsset asset) => asset.filePath.split(RegExp(r'[\\/]')).last;

  void _cycleSortMode() {
    final values = _MediaSortMode.values;
    setState(() {
      _sortMode = values[(_sortMode.index + 1) % values.length];
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasUnused = widget.onRemoveUnusedAssets != null &&
        widget.assets.any((a) => (widget.usageCounts[a.id] ?? 0) == 0);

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
            title: 'Mídia',
            icon: Icons.perm_media_outlined,
            onMoveLeft: widget.onMoveLeft,
            onMoveRight: widget.onMoveRight,
            onClose: widget.onClose,
            trailing: hasUnused
                ? Tooltip(
                    message: 'Remover mídias não usadas',
                    child: InkWell(
                      onTap: widget.onRemoveUnusedAssets,
                      borderRadius: BorderRadius.circular(3),
                      child: const SizedBox(
                        width: 22,
                        height: 22,
                        child: Icon(
                          Icons.cleaning_services_outlined,
                          size: 13,
                          color: EditorTheme.textSecondary,
                        ),
                      ),
                    ),
                  )
                : null,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final filtered = _filteredSortedAssets();
                if (constraints.maxHeight < 240) {
                  return CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(child: _buildActionBar()),
                      const SliverToBoxAdapter(child: Divider(height: 1)),
                      if (widget.assets.isEmpty)
                        SliverToBoxAdapter(child: _buildEmptyAssetsMessage())
                      else ...[
                        SliverToBoxAdapter(child: _buildSearchField()),
                        SliverToBoxAdapter(child: _buildFilterChips()),
                        if (filtered.isEmpty)
                          SliverToBoxAdapter(child: _buildNoMatchMessage())
                        else
                          SliverPadding(
                            padding: const EdgeInsets.all(8),
                            sliver: SliverList.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 4),
                              itemBuilder: (context, index) => _buildAssetItem(filtered[index]),
                            ),
                          ),
                      ],
                    ],
                  );
                }

                return Column(
                  children: [
                    _buildActionBar(),
                    const Divider(height: 1),
                    Expanded(
                      child: widget.assets.isEmpty
                          ? Center(child: _buildEmptyAssetsMessage())
                          : Column(
                              children: [
                                _buildSearchField(),
                                _buildFilterChips(),
                                Expanded(
                                  child: filtered.isEmpty
                                      ? Center(child: _buildNoMatchMessage())
                                      : ListView.separated(
                                          padding: const EdgeInsets.all(8),
                                          itemCount: filtered.length,
                                          separatorBuilder: (_, _) => const SizedBox(height: 4),
                                          itemBuilder: (context, index) =>
                                              _buildAssetItem(filtered[index]),
                                        ),
                                ),
                              ],
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final importBtn = FilledButton.icon(
            onPressed: widget.isImporting ? null : widget.onImportPressed,
            icon: widget.isImporting
                ? const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add, size: 15),
            label: const Text('Importar'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 28),
              textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
            ),
          );

          final sortBtn = Tooltip(
            message: 'Ordenar por: ${_sortMode.label} (clique para alternar)',
            child: InkWell(
              onTap: _cycleSortMode,
              borderRadius: BorderRadius.circular(4),
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                decoration: BoxDecoration(
                  color: EditorTheme.bgDark,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: EditorTheme.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.sort, size: 13, color: EditorTheme.textSecondary),
                    const SizedBox(width: 4),
                    Text(
                      _sortMode.label,
                      style: const TextStyle(fontSize: 10, color: EditorTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          );

          if (constraints.maxWidth < 200) {
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [importBtn, sortBtn],
            );
          }

          return Row(
            children: [
              Expanded(child: importBtn),
              const SizedBox(width: 6),
              sortBtn,
            ],
          );
        },
      ),
    );
  }

  List<MediaAsset> _filteredSortedAssets() {
    final filtered = widget.assets.where((a) {
      if (_typeFilter != null && a.type != _typeFilter) return false;
      if (_searchQuery.isEmpty) return true;
      return _fileNameOf(a).toLowerCase().contains(_searchQuery.toLowerCase());
    }).toList();

    filtered.sort((a, b) {
      switch (_sortMode) {
        case _MediaSortMode.name:
          return _fileNameOf(a).toLowerCase().compareTo(_fileNameOf(b).toLowerCase());
        case _MediaSortMode.type:
          final typeCmp = a.type.index.compareTo(b.type.index);
          if (typeCmp != 0) return typeCmp;
          return _fileNameOf(a).toLowerCase().compareTo(_fileNameOf(b).toLowerCase());
        case _MediaSortMode.duration:
          final durCmp = b.durationFrames.compareTo(a.durationFrames);
          if (durCmp != 0) return durCmp;
          return _fileNameOf(a).toLowerCase().compareTo(_fileNameOf(b).toLowerCase());
      }
    });
    return filtered;
  }

  Widget _buildEmptyAssetsMessage() {
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Text(
        'Importe vídeos, áudios ou imagens para começar.',
        textAlign: TextAlign.center,
        style: TextStyle(color: EditorTheme.textMuted, fontSize: 11),
      ),
    );
  }

  Widget _buildNoMatchMessage() {
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Text(
        'Nenhuma mídia encontrada.',
        textAlign: TextAlign.center,
        style: TextStyle(color: EditorTheme.textMuted, fontSize: 11),
      ),
    );
  }

  Widget _buildSearchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: TextField(
        controller: _searchCtrl,
        decoration: InputDecoration(
          hintText: 'Buscar mídia...',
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
    );
  }

  Widget _buildFilterChips() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            _buildTypeChip(null, 'Todos'),
            _buildTypeChip(MediaType.video, 'Vídeo'),
            _buildTypeChip(MediaType.audio, 'Áudio'),
            _buildTypeChip(MediaType.image, 'Imagem'),
          ],
        ),
      ),
    );
  }

  Widget _buildLeadingThumb(MediaAsset asset, bool isOffline) {
    if (isOffline) {
      return const Icon(Icons.warning_amber_rounded, size: 20, color: Colors.redAccent);
    }
    if (asset.type == MediaType.image && File(asset.filePath).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Image.file(
          File(asset.filePath),
          width: 32,
          height: 22,
          fit: BoxFit.cover,
          cacheWidth: 64,
          errorBuilder: (_, _, _) =>
              Icon(_iconForType(asset.type), size: 18, color: EditorTheme.textSecondary),
        ),
      );
    }
    final frames = widget.filmstrips[asset.id];
    if (asset.type == MediaType.video && frames != null && frames.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Image.file(
          File(frames.first.path),
          width: 32,
          height: 22,
          fit: BoxFit.cover,
          cacheWidth: 64,
          errorBuilder: (_, _, _) =>
              Icon(_iconForType(asset.type), size: 18, color: EditorTheme.textSecondary),
        ),
      );
    }
    return Icon(_iconForType(asset.type), size: 18, color: EditorTheme.textSecondary);
  }

  Widget _buildTypeChip(MediaType? type, String label) {
    final selected = _typeFilter == type;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: selected ? EditorTheme.textPrimary : EditorTheme.textSecondary,
        ),
      ),
      selected: selected,
      showCheckmark: false,
      backgroundColor: EditorTheme.bgDark,
      selectedColor: EditorTheme.bgElevated,
      side: BorderSide(
        color: selected ? EditorTheme.accentBlue : EditorTheme.border,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
      labelPadding: const EdgeInsets.symmetric(horizontal: 2),
      onSelected: (_) => setState(() => _typeFilter = type),
    );
  }

  Widget _buildAssetItem(MediaAsset asset) {
    final fileName = _fileNameOf(asset);
    final tc = TimecodeMath.framesToTimecode(asset.durationFrames, widget.timebase);
    final isOffline = asset.type != MediaType.composition && !File(asset.filePath).existsSync();
    final usageCount = widget.usageCounts[asset.id] ?? 0;

    final itemCard = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
      decoration: BoxDecoration(
        color: EditorTheme.bgTrack,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: isOffline ? Colors.redAccent.withValues(alpha: 0.7) : EditorTheme.border,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            child: Center(child: _buildLeadingThumb(asset, isOffline)),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: isOffline ? Colors.redAccent : EditorTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        isOffline ? 'OFFLINE • $tc' : '${asset.type.name.toUpperCase()} • $tc',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: isOffline
                              ? Colors.redAccent.withValues(alpha: 0.85)
                              : EditorTheme.textSecondary,
                        ),
                      ),
                    ),
                    if (usageCount > 0) ...[
                      const SizedBox(width: 4),
                      Tooltip(
                        message: 'Usado ${usageCount}x na timeline',
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: EditorTheme.accentBlue.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '${usageCount}x',
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: EditorTheme.accentBlue,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 2),
          if (isOffline)
            IconButton(
              tooltip: 'Relocalizar arquivo...',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.folder_open,
                size: 15,
                color: EditorTheme.accentAmber,
              ),
              onPressed: () => widget.onRelocateAsset(asset),
            )
          else
            IconButton(
              tooltip: 'Adicionar à Timeline',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.playlist_add,
                size: 16,
                color: EditorTheme.textPrimary,
              ),
              onPressed: () => widget.onAddAssetToTimeline(asset),
            ),
          IconButton(
            tooltip: 'Remover da Media Bin',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Icons.delete_outline,
              size: 15,
              color: EditorTheme.textSecondary,
            ),
            onPressed: () => widget.onRemoveAsset(asset),
          ),
        ],
      ),
    );

    return Draggable<MediaAsset>(
      data: asset,
      feedback: Material(
        color: Colors.transparent,
        child: Container(
          width: 220,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: EditorTheme.accentBlue.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: Colors.white54),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_iconForType(asset.type), size: 15, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.45, child: itemCard),
      child: GestureDetector(
        onDoubleTap: () => widget.onPreviewAsset(asset),
        child: itemCard,
      ),
    );
  }
}
