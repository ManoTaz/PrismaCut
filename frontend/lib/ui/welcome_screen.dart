import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/project_models.dart' show Project;
import '../services/preferences_service.dart';
import 'widgets/prisma_cut_logo.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
    super.key,
    required this.onCreateProject,
    required this.onOpenProject,
  });

  final void Function(String name, String? projectFilePath) onCreateProject;
  final void Function(Project project, String projectFilePath) onOpenProject;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final TextEditingController _nameController = TextEditingController(text: 'Novo Projeto');
  String? _selectedFolder;
  String? _error;
  bool _folderHovered = false;
  List<RecentProjectEntry> _recents = [];

  @override
  void initState() {
    super.initState();
    _loadRecents();
  }

  Future<void> _loadRecents() async {
    final list = await PreferencesService.loadRecentProjects();
    if (mounted) setState(() => _recents = list);
  }

  Future<void> _openRecent(RecentProjectEntry entry) async {
    try {
      final raw = await File(entry.path).readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      widget.onOpenProject(Project.fromJson(decoded), entry.path);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir o projeto recente: $e');
      }
    }
  }

  void _createProject() {
    final rawName = _nameController.text.trim();
    final name = rawName.isEmpty ? 'Novo Projeto' : rawName;
    final safeFolder = name.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
    final folderName = safeFolder.isEmpty ? 'Novo Projeto' : safeFolder;
    final sep = Platform.pathSeparator;
    final filePath = _selectedFolder == null
        ? null
        : '$_selectedFolder$sep$folderName$sep$folderName.edc.json';
    widget.onCreateProject(name, filePath);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    final folder = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Escolher Pasta para Salvar o Projeto',
    );
    if (folder != null && mounted) {
      setState(() => _selectedFolder = folder);
    }
  }

  Future<void> _pickAndOpenProject() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Abrir Projeto Prisma Cut',
        allowedExtensions: ['json', 'edc'],
        type: FileType.custom,
      );
      if (result == null || result.files.isEmpty) return;
      final path = result.files.first.path;
      if (path == null) return;

      final raw = await File(path).readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final project = Project.fromJson(decoded);
      widget.onOpenProject(project, path);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Não foi possível abrir o projeto: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: EditorTheme.bgVoid,
      body: Container(
        decoration: BoxDecoration(
          color: EditorTheme.bgVoid,
          gradient: RadialGradient(
            center: Alignment.center,
            radius: 0.85,
            colors: [
              EditorTheme.accent.withValues(alpha: 0.14),
              EditorTheme.bgVoid,
            ],
          ),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780, minHeight: 430),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: EditorTheme.bgDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: EditorTheme.border),
                  boxShadow: [
                    BoxShadow(
                      color: EditorTheme.accent.withValues(alpha: 0.10),
                      blurRadius: 48,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth >= 660;
                    if (isWide) {
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(width: 330, child: _buildLeftColumn()),
                            Expanded(child: _buildRightColumn(isWide: true)),
                          ],
                        ),
                      );
                    }
                    return SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildLeftColumn(),
                          SizedBox(
                            height: 240,
                            child: _buildRightColumn(isWide: false),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeftColumn() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              PrismaCutLogo(size: 56, borderRadius: 12),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Prisma Cut',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: EditorTheme.textPrimary,
                        letterSpacing: 0.2,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Montagem ágil, corte de silêncios e XML para Premiere.',
                      style: TextStyle(
                        fontSize: 12,
                        color: EditorTheme.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          const Text(
            'Nome do Projeto',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: EditorTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _nameController,
            onSubmitted: (_) => _createProject(),
            style: const TextStyle(fontSize: 13, color: EditorTheme.textPrimary),
            decoration: InputDecoration(
              hintText: 'Ex.: Vlog Episódio 14',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: EditorTheme.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: EditorTheme.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: EditorTheme.selection, width: 2),
              ),
            ),
          ),
          const SizedBox(height: 10),
          MouseRegion(
            onEnter: (_) => setState(() => _folderHovered = true),
            onExit: (_) => setState(() => _folderHovered = false),
            child: InkWell(
              onTap: _pickFolder,
              borderRadius: BorderRadius.circular(6),
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: EditorTheme.bgVoid,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: _folderHovered ? EditorTheme.borderStrong : EditorTheme.border,
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.folder_outlined,
                      size: 16,
                      color: EditorTheme.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _selectedFolder ?? 'Pasta: escolher ao salvar',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: _selectedFolder != null
                              ? EditorTheme.textPrimary
                              : EditorTheme.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(
                      Icons.folder_outlined,
                      size: 16,
                      color: EditorTheme.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 38,
            child: FilledButton(
              onPressed: _createProject,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
              child: const Text('Criar Projeto'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 38,
            child: OutlinedButton(
              onPressed: _pickAndOpenProject,
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
              child: const Text('Abrir Projeto (.edc / .json)'),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: EditorTheme.playhead.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: EditorTheme.playhead.withValues(alpha: 0.40),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline,
                    size: 15,
                    color: EditorTheme.playhead,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: EditorTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRightColumn({required bool isWide}) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: EditorTheme.bgTrackAlt,
        border: Border(
          left: isWide
              ? const BorderSide(color: EditorTheme.border)
              : BorderSide.none,
          top: isWide
              ? BorderSide.none
              : const BorderSide(color: EditorTheme.border),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Projetos Recentes',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: EditorTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _recents.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.history,
                          size: 28,
                          color: EditorTheme.textMuted.withValues(alpha: 0.45),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Seus projetos recentes aparecerão aqui',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: EditorTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: _recents.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final entry = _recents[idx];
                      return _RecentProjectCard(
                        entry: entry,
                        onTap: () => _openRecent(entry),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _RecentProjectCard extends StatefulWidget {
  const _RecentProjectCard({
    required this.entry,
    required this.onTap,
  });

  final RecentProjectEntry entry;
  final VoidCallback onTap;

  @override
  State<_RecentProjectCard> createState() => _RecentProjectCardState();
}

class _RecentProjectCardState extends State<_RecentProjectCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final highlighted = _hovered || _focused;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        onFocusChange: (f) => setState(() => _focused = f),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: EditorTheme.bgPanel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: highlighted ? EditorTheme.selection : EditorTheme.border,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.movie_outlined,
                size: 18,
                color: highlighted ? EditorTheme.selection : EditorTheme.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: EditorTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.entry.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: EditorTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
