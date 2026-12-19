import 'dart:io';

import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../services/update_service.dart';

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.release,
    required this.updateService,
    required this.onInstallStarted,
  });

  final AppReleaseInfo release;
  final UpdateService updateService;
  final VoidCallback onInstallStarted;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _isDownloading = false;
  bool _cancelled = false;
  int _receivedBytes = 0;
  int _totalBytes = -1;
  String? _downloadedPath;
  String? _error;

  String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  Future<void> _startDownload() async {
    setState(() {
      _isDownloading = true;
      _cancelled = false;
      _receivedBytes = 0;
      _totalBytes = widget.release.assetSizeBytes ?? -1;
      _error = null;
    });
    try {
      final path = await widget.updateService.downloadInstaller(
        widget.release,
        onProgress: (rec, tot) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = rec;
            _totalBytes = tot;
          });
        },
        isCancelled: () => _cancelled,
      );
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloadedPath = path;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _error = _cancelled ? 'Download cancelado.' : '$e';
      });
    }
  }

  Future<void> _installNow() async {
    final path = _downloadedPath;
    if (path == null) return;
    try {
      await widget.updateService.launchInstaller(path);
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onInstallStarted();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Não foi possível abrir o instalador: $e');
    }
  }

  Future<void> _openReleasePage() async {
    final url = widget.release.htmlUrl;
    if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', url], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.start('open', [url], mode: ProcessStartMode.detached);
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_totalBytes > 0)
        ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0)
        : null;
    final pctText = progress != null ? '${(progress * 100).round()}%' : null;

    return AlertDialog(
      backgroundColor: EditorTheme.bgPanel,
      title: Row(
        children: [
          const Icon(Icons.system_update_alt, size: 18, color: EditorTheme.selection),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Atualização Disponível (${widget.release.tagName})',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Versão atual: v${UpdateService.currentVersion}  →  Nova versão: v${widget.release.version}',
              style: const TextStyle(fontSize: 12, color: EditorTheme.textSecondary),
            ),
            if (widget.release.notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                constraints: const BoxConstraints(maxHeight: 160),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: EditorTheme.bgDark,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: EditorTheme.border),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    widget.release.notes,
                    style: const TextStyle(fontSize: 11.5, color: EditorTheme.textPrimary),
                  ),
                ),
              ),
            ],
            if (_isDownloading) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _totalBytes > 0
                          ? 'Baixando instalador: ${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes)} MB'
                          : 'Baixando instalador: ${_formatMb(_receivedBytes)} MB',
                      style: const TextStyle(fontSize: 11, color: EditorTheme.textSecondary),
                    ),
                  ),
                  if (pctText != null)
                    Text(
                      pctText,
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w600,
                        color: EditorTheme.selection,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  color: EditorTheme.accent,
                  backgroundColor: EditorTheme.borderStrong,
                ),
              ),
            ],
            if (_downloadedPath != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: EditorTheme.accentGreen.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: EditorTheme.accentGreen.withValues(alpha: 0.5)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.check_circle_outline, size: 16, color: EditorTheme.accentGreen),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Download concluído! Clique em "Instalar agora" para atualizar.',
                        style: TextStyle(fontSize: 11.5, color: EditorTheme.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(fontSize: 11, color: Colors.redAccent),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (_isDownloading) {
              _cancelled = true;
            } else {
              Navigator.of(context).pop();
            }
          },
          child: Text(_isDownloading ? 'Cancelar Download' : 'Depois'),
        ),
        if (widget.release.downloadUrl == null)
          FilledButton.icon(
            onPressed: _openReleasePage,
            icon: const Icon(Icons.open_in_new, size: 15),
            label: const Text('Abrir no GitHub'),
          )
        else if (_downloadedPath != null)
          FilledButton.icon(
            onPressed: _installNow,
            icon: const Icon(Icons.install_desktop, size: 15),
            label: const Text('Instalar agora'),
          )
        else
          FilledButton.icon(
            onPressed: _isDownloading ? null : _startDownload,
            icon: const Icon(Icons.download, size: 15),
            label: Text(_isDownloading ? 'Baixando...' : 'Baixar atualização'),
          ),
      ],
    );
  }
}
