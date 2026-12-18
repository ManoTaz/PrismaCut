import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../core/timecode.dart';
import '../models/project_models.dart';
import '../models/render_models.dart';
import '../services/ipc_client.dart';

enum RenderIntervalMode { entire, inOut, custom }

typedef RenderStartCallback = Future<RenderResult> Function(
  RenderSettings settings,
  void Function(RenderProgress progress) onProgress,
);

typedef RenderCancelCallback = Future<bool> Function(String jobId);

typedef RenderOutputPathPicker = Future<String?> Function({
  required RenderFormat format,
  required String suggestedFileName,
});

class RenderDialog extends StatefulWidget {
  const RenderDialog({
    super.key,
    required this.project,
    required this.sequence,
    this.rangeInFrame,
    this.rangeOutFrame,
    required this.onStartRender,
    required this.onCancelRender,
    this.onPickOutputPath,
    this.initialOutputPath,
  });

  final Project project;
  final Sequence sequence;
  final int? rangeInFrame;
  final int? rangeOutFrame;
  final RenderStartCallback onStartRender;
  final RenderCancelCallback onCancelRender;
  final RenderOutputPathPicker? onPickOutputPath;
  final String? initialOutputPath;

  @override
  State<RenderDialog> createState() => _RenderDialogState();
}

class _RenderDialogState extends State<RenderDialog> {
  static const List<int> _videoBitratePresets = [2500, 5000, 8000, 15000];
  static const List<int> _audioBitrateOptions = [96, 128, 192, 256, 320];
  static const List<int> _sampleRateOptions = [44100, 48000];
  static const List<({double? value, String label})> _fpsOptions = [
    (value: null, label: 'Igual à sequência'),
    (value: 23.976, label: '23.976 fps'),
    (value: 24.0, label: '24 fps'),
    (value: 25.0, label: '25 fps'),
    (value: 29.97, label: '29.97 fps'),
    (value: 30.0, label: '30 fps'),
    (value: 50.0, label: '50 fps'),
    (value: 60.0, label: '60 fps'),
  ];

  RenderFormat _format = RenderFormat.mp4;
  late RenderIntervalMode _intervalMode;

  late final TextEditingController _outputPathCtrl;
  late final TextEditingController _customStartCtrl;
  late final TextEditingController _customEndCtrl;
  late final TextEditingController _customVideoBitrateCtrl;

  int? _videoBitratePreset = 8000;
  int _audioBitrateKbps = 192;
  double? _fps;
  int _sampleRate = 48000;

  bool _isRendering = false;
  bool _isCancelling = false;
  String? _activeJobId;
  int _jobCounter = 0;

  double _progress = 0.0;
  double _currentTimeSec = 0.0;
  double _totalTimeSec = 0.0;

  RenderResult? _result;
  String? _errorMessage;
  bool _wasCancelled = false;

  bool get _hasValidInOut =>
      widget.rangeInFrame != null &&
      widget.rangeOutFrame != null &&
      widget.rangeInFrame! >= 0 &&
      widget.rangeInFrame! < widget.rangeOutFrame!;

  @override
  void initState() {
    super.initState();
    _intervalMode = RenderIntervalMode.entire;
    _outputPathCtrl = TextEditingController(text: widget.initialOutputPath ?? '');
    final initialStart = widget.rangeInFrame ?? 0;
    final initialEnd =
        widget.rangeOutFrame ?? math.max(1, widget.sequence.durationFrames);
    _customStartCtrl = TextEditingController(text: '$initialStart');
    _customEndCtrl = TextEditingController(text: '$initialEnd');
    _customVideoBitrateCtrl = TextEditingController(text: '8000');
  }

  @override
  void dispose() {
    _outputPathCtrl.dispose();
    _customStartCtrl.dispose();
    _customEndCtrl.dispose();
    _customVideoBitrateCtrl.dispose();
    super.dispose();
  }

  String _sanitizedProjectName() {
    final cleaned = widget.project.name
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
    return cleaned.isEmpty ? 'render' : cleaned;
  }

  void _onFormatChanged(RenderFormat next) {
    if (_format == next) return;
    setState(() {
      _format = next;
      _result = null;
      _errorMessage = null;
      _wasCancelled = false;
      final current = _outputPathCtrl.text.trim();
      if (current.isNotEmpty) {
        final swapped = _replaceRenderExtension(current, next.extension);
        if (swapped != current) {
          _outputPathCtrl.text = swapped;
        }
      }
    });
  }

  String _replaceRenderExtension(String path, String newExt) {
    final lower = path.toLowerCase();
    for (final ext in const ['.mp4', '.mp3', '.wav']) {
      if (lower.endsWith(ext)) {
        return '${path.substring(0, path.length - ext.length)}.$newExt';
      }
    }
    return path;
  }

  Future<void> _pickOutputPath() async {
    final suggested = '${_sanitizedProjectName()}.${_format.extension}';
    final picked = widget.onPickOutputPath != null
        ? await widget.onPickOutputPath!(
            format: _format,
            suggestedFileName: suggested,
          )
        : await FilePicker.platform.saveFile(
            dialogTitle: 'Salvar Mídia Renderizada',
            fileName: suggested,
            allowedExtensions: [_format.extension],
            type: FileType.custom,
          );
    if (picked == null || picked.trim().isEmpty || !mounted) return;
    var finalPath = picked.trim();
    final baseName = finalPath.split(RegExp(r'[\\/]')).last;
    if (!baseName.contains('.')) {
      finalPath = '$finalPath.${_format.extension}';
    }
    setState(() {
      _outputPathCtrl.text = finalPath;
      _errorMessage = null;
      _result = null;
    });
  }

  ({int start, int end})? _resolvedCustomRange() {
    final start = int.tryParse(_customStartCtrl.text.trim());
    final end = int.tryParse(_customEndCtrl.text.trim());
    if (start == null || end == null || start < 0 || end <= start) {
      return null;
    }
    return (start: start, end: end);
  }

  int? _resolvedVideoBitrateKbps() {
    if (_format != RenderFormat.mp4) return null;
    if (_videoBitratePreset != null) return _videoBitratePreset;
    final custom = int.tryParse(_customVideoBitrateCtrl.text.trim());
    if (custom == null || custom < 200 || custom > 100000) {
      return null;
    }
    return custom;
  }

  String? _intervalValidationError() {
    switch (_intervalMode) {
      case RenderIntervalMode.entire:
        if (widget.sequence.durationFrames <= 0) {
          return 'A sequência ativa está vazia (0 frames).';
        }
        return null;
      case RenderIntervalMode.inOut:
        if (!_hasValidInOut) {
          return 'Nenhum trecho I/O válido marcado na timeline.';
        }
        return null;
      case RenderIntervalMode.custom:
        if (_resolvedCustomRange() == null) {
          return 'Informe frames válidos (0 <= início < fim).';
        }
        return null;
    }
  }

  String? _videoBitrateValidationError() {
    if (_format != RenderFormat.mp4 || _videoBitratePreset != null) return null;
    final custom = int.tryParse(_customVideoBitrateCtrl.text.trim());
    if (custom == null || custom < 200 || custom > 100000) {
      return 'Bitrate de vídeo deve estar entre 200 e 100000 kbps.';
    }
    return null;
  }

  bool get _canStartRender {
    if (_isRendering) return false;
    if (_outputPathCtrl.text.trim().isEmpty) return false;
    if (_intervalValidationError() != null) return false;
    if (_videoBitrateValidationError() != null) return false;
    return true;
  }

  String _formatSecondsAsTimecode(double sec) {
    final safeSec = math.max(0.0, sec);
    final frames = TimecodeMath.secondsToFrames(
      safeSec,
      widget.sequence.timebase,
      ntsc: widget.sequence.ntsc,
    );
    return TimecodeMath.framesToTimecode(frames, widget.sequence.timebase);
  }

  Future<void> _startRender() async {
    final outputPath = _outputPathCtrl.text.trim();
    if (outputPath.isEmpty) {
      setState(() => _errorMessage = 'Informe o caminho de saída.');
      return;
    }
    final intervalErr = _intervalValidationError();
    if (intervalErr != null) {
      setState(() => _errorMessage = intervalErr);
      return;
    }
    final videoBitrateErr = _videoBitrateValidationError();
    if (videoBitrateErr != null) {
      setState(() => _errorMessage = videoBitrateErr);
      return;
    }

    late final RenderRangeMode rangeMode;
    int? rangeIn;
    int? rangeOut;
    late final int expectedFrames;

    switch (_intervalMode) {
      case RenderIntervalMode.entire:
        rangeMode = RenderRangeMode.entire;
        expectedFrames = widget.sequence.durationFrames;
      case RenderIntervalMode.inOut:
        rangeMode = RenderRangeMode.range;
        rangeIn = widget.rangeInFrame!;
        rangeOut = widget.rangeOutFrame!;
        expectedFrames = rangeOut - rangeIn;
      case RenderIntervalMode.custom:
        final custom = _resolvedCustomRange()!;
        rangeMode = RenderRangeMode.range;
        rangeIn = custom.start;
        rangeOut = custom.end;
        expectedFrames = rangeOut - rangeIn;
    }

    final expectedSec = TimecodeMath.framesToSeconds(
      expectedFrames,
      widget.sequence.timebase,
      ntsc: widget.sequence.ntsc,
    );

    _jobCounter++;
    final jobId =
        'render-${DateTime.now().microsecondsSinceEpoch}-$_jobCounter';

    final settings = RenderSettings(
      format: _format,
      outputPath: outputPath,
      rangeMode: rangeMode,
      rangeInFrame: rangeIn,
      rangeOutFrame: rangeOut,
      videoBitrateKbps: _resolvedVideoBitrateKbps(),
      audioBitrateKbps: _format == RenderFormat.wav ? null : _audioBitrateKbps,
      fps: _format == RenderFormat.mp4 ? _fps : null,
      sampleRate: _sampleRate,
      sequenceId: widget.sequence.id,
      jobId: jobId,
    );

    setState(() {
      _isRendering = true;
      _isCancelling = false;
      _activeJobId = jobId;
      _progress = 0.0;
      _currentTimeSec = 0.0;
      _totalTimeSec = expectedSec;
      _result = null;
      _errorMessage = null;
      _wasCancelled = false;
    });

    try {
      final result = await widget.onStartRender(settings, (p) {
        if (!mounted || _activeJobId != p.jobId) return;
        setState(() {
          _progress = p.progress.clamp(0.0, 1.0);
          _currentTimeSec = p.currentTimeSec;
          if (p.totalTimeSec > 0) {
            _totalTimeSec = p.totalTimeSec;
          }
        });
      });
      if (!mounted) return;
      setState(() {
        _isRendering = false;
        _isCancelling = false;
        _progress = 1.0;
        _currentTimeSec = result.durationSec;
        _totalTimeSec = result.durationSec;
        _result = result;
      });
    } catch (e) {
      if (!mounted) return;
      final rawMsg = e is IpcException ? e.message : e.toString();
      final cancelled = _isCancelling ||
          rawMsg.toLowerCase().contains('cancelad');
      setState(() {
        _isRendering = false;
        _isCancelling = false;
        _wasCancelled = cancelled;
        _errorMessage = cancelled
            ? 'Renderização cancelada pelo usuário.'
            : rawMsg;
      });
    }
  }

  Future<void> _cancelRender() async {
    final jobId = _activeJobId;
    if (!_isRendering || jobId == null || _isCancelling) return;
    setState(() => _isCancelling = true);
    try {
      await widget.onCancelRender(jobId);
    } catch (_) {
      // O retorno de onStartRender tratará o estado final
    }
  }

  @override
  Widget build(BuildContext context) {
    final seq = widget.sequence;
    final seqFps = TimecodeMath.effectiveFps(seq.timebase, ntsc: seq.ntsc);
    final seqFpsLabel =
        seq.ntsc ? seqFps.toStringAsFixed(2) : '${seq.timebase}';
    final totalTc =
        TimecodeMath.framesToTimecode(seq.durationFrames, seq.timebase);
    final inOutLabel = _hasValidInOut
        ? '${TimecodeMath.framesToTimecode(widget.rangeInFrame!, seq.timebase)} – ${TimecodeMath.framesToTimecode(widget.rangeOutFrame!, seq.timebase)}'
        : 'Nenhum I/O marcado';
    final intervalErr = _intervalValidationError();
    final videoBitrateErr = _videoBitrateValidationError();

    return PopScope(
      canPop: !_isRendering,
      child: AlertDialog(
        title: Row(
          children: [
            const Icon(
              Icons.movie_creation_outlined,
              size: 18,
              color: EditorTheme.accent,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Renderizar / Exportar Mídia',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: EditorTheme.textPrimary,
                ),
              ),
            ),
            Text(
              seq.name,
              style: const TextStyle(
                fontSize: 11,
                color: EditorTheme.textSecondary,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sectionLabel('Formato de Saída'),
                  const SizedBox(height: 6),
                  SegmentedButton<RenderFormat>(
                    style: SegmentedButton.styleFrom(
                      backgroundColor: EditorTheme.bgDark,
                      selectedBackgroundColor: EditorTheme.bgElevated,
                      selectedForegroundColor: EditorTheme.textPrimary,
                      foregroundColor: EditorTheme.textSecondary,
                      side: const BorderSide(color: EditorTheme.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    segments: const [
                      ButtonSegment(
                        value: RenderFormat.mp4,
                        label: Text(
                          'MP4 (Vídeo + Áudio)',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                      ButtonSegment(
                        value: RenderFormat.mp3,
                        label: Text(
                          'MP3 (Áudio)',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                      ButtonSegment(
                        value: RenderFormat.wav,
                        label: Text(
                          'WAV (Áudio PCM)',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                    ],
                    selected: {_format},
                    onSelectionChanged: _isRendering
                        ? null
                        : (sel) => _onFormatChanged(sel.first),
                  ),
                  const SizedBox(height: 12),
                  _sectionLabel('Arquivo de Saída'),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _outputPathCtrl,
                          enabled: !_isRendering,
                          onChanged: (_) => setState(() {
                            _errorMessage = null;
                            _result = null;
                          }),
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                            hintText: 'Selecione ou digite o caminho de saída...',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _isRendering ? null : _pickOutputPath,
                        icon: const Icon(Icons.folder_open, size: 14),
                        label: const Text('Escolher...'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _sectionLabel('Intervalo'),
                  const SizedBox(height: 6),
                  _buildIntervalOption(
                    mode: RenderIntervalMode.entire,
                    title: 'Timeline inteira',
                    trailing: seq.durationFrames > 0
                        ? '00:00:00:00 – $totalTc (${seq.durationFrames}f)'
                        : 'Timeline vazia',
                    enabled: !_isRendering,
                  ),
                  const SizedBox(height: 4),
                  _buildIntervalOption(
                    mode: RenderIntervalMode.inOut,
                    title: 'Trecho I/O marcado',
                    trailing: inOutLabel,
                    enabled: !_isRendering && _hasValidInOut,
                  ),
                  const SizedBox(height: 4),
                  _buildIntervalOption(
                    mode: RenderIntervalMode.custom,
                    title: 'Intervalo personalizado',
                    trailing: _intervalMode == RenderIntervalMode.custom &&
                            _resolvedCustomRange() != null
                        ? '${TimecodeMath.framesToTimecode(_resolvedCustomRange()!.start, seq.timebase)} – ${TimecodeMath.framesToTimecode(_resolvedCustomRange()!.end, seq.timebase)}'
                        : 'Frames',
                    enabled: !_isRendering,
                  ),
                  if (_intervalMode == RenderIntervalMode.custom) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _customStartCtrl,
                            enabled: !_isRendering,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            onChanged: (_) => setState(() {}),
                            style: const TextStyle(fontSize: 12),
                            decoration: const InputDecoration(
                              labelText: 'Frame inicial',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _customEndCtrl,
                            enabled: !_isRendering,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            onChanged: (_) => setState(() {}),
                            style: const TextStyle(fontSize: 12),
                            decoration: const InputDecoration(
                              labelText: 'Frame final',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (intervalErr != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        intervalErr,
                        style: const TextStyle(
                          fontSize: 11,
                          color: EditorTheme.accentAmber,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  _sectionLabel('Qualidade / Codificação'),
                  const SizedBox(height: 6),
                  if (_format == RenderFormat.mp4) ...[
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int?>(
                            initialValue: _videoBitratePreset,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Bitrate de vídeo',
                              isDense: true,
                            ),
                            dropdownColor: EditorTheme.bgElevated,
                            items: [
                              for (final br in _videoBitratePresets)
                                DropdownMenuItem<int?>(
                                  value: br,
                                  child: Text('$br kbps'),
                                ),
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text('Personalizado'),
                              ),
                            ],
                            onChanged: _isRendering
                                ? null
                                : (val) => setState(() {
                                      _videoBitratePreset = val;
                                      if (val != null) {
                                        _customVideoBitrateCtrl.text = '$val';
                                      }
                                    }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<double?>(
                            initialValue: _fps,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'FPS',
                              isDense: true,
                            ),
                            dropdownColor: EditorTheme.bgElevated,
                            items: [
                              for (final opt in _fpsOptions)
                                DropdownMenuItem<double?>(
                                  value: opt.value,
                                  child: Text(
                                    opt.value == null
                                        ? '${opt.label} (${seqFpsLabel}fps)'
                                        : opt.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: _isRendering
                                ? null
                                : (val) => setState(() => _fps = val),
                          ),
                        ),
                      ],
                    ),
                    if (_videoBitratePreset == null) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _customVideoBitrateCtrl,
                        enabled: !_isRendering,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (_) => setState(() {}),
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          labelText: 'Bitrate personalizado (kbps)',
                          hintText: '200 – 100000',
                          isDense: true,
                        ),
                      ),
                    ],
                    if (videoBitrateErr != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          videoBitrateErr,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.redAccent,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                  ],
                  if (_format == RenderFormat.mp4 ||
                      _format == RenderFormat.mp3)
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: _audioBitrateKbps,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Bitrate de áudio',
                              isDense: true,
                            ),
                            dropdownColor: EditorTheme.bgElevated,
                            items: [
                              for (final br in _audioBitrateOptions)
                                DropdownMenuItem<int>(
                                  value: br,
                                  child: Text('$br kbps'),
                                ),
                            ],
                            onChanged: _isRendering
                                ? null
                                : (val) {
                                    if (val != null) {
                                      setState(() => _audioBitrateKbps = val);
                                    }
                                  },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: _buildSampleRateDropdown()),
                      ],
                    ),
                  if (_format == RenderFormat.wav) ...[
                    _buildSampleRateDropdown(),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: EditorTheme.bgDark,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: EditorTheme.border),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.graphic_eq,
                            size: 14,
                            color: EditorTheme.accentGreen,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'PCM 16-bit estéreo sem perdas',
                            style: TextStyle(
                              fontSize: 11,
                              color: EditorTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_isRendering) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: EditorTheme.bgDark,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: EditorTheme.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _isCancelling
                                    ? 'Cancelando renderização...'
                                    : 'Renderizando...',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: EditorTheme.textPrimary,
                                ),
                              ),
                              Text(
                                '${(_progress * 100).round()}%',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w600,
                                  color: EditorTheme.accent,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(value: _progress),
                          const SizedBox(height: 6),
                          Text(
                            '${_formatSecondsAsTimecode(_currentTimeSec)} / ${_formatSecondsAsTimecode(_totalTimeSec)}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: EditorTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_result != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: EditorTheme.accentGreen.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: EditorTheme.accentGreen.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.check_circle_outline,
                                size: 16,
                                color: EditorTheme.accentGreen,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Renderização concluída com sucesso!',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: EditorTheme.accentGreen,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _result!.outputPath,
                            style: const TextStyle(
                              fontSize: 11,
                              color: EditorTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Duração: ${_formatSecondsAsTimecode(_result!.durationSec)} (${_result!.durationFrames}f)',
                            style: const TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: EditorTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: (_wasCancelled
                                ? EditorTheme.accentAmber
                                : Colors.redAccent)
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: (_wasCancelled
                                  ? EditorTheme.accentAmber
                                  : Colors.redAccent)
                              .withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            _wasCancelled
                                ? Icons.cancel_outlined
                                : Icons.error_outline,
                            size: 16,
                            color: _wasCancelled
                                ? EditorTheme.accentAmber
                                : Colors.redAccent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: _wasCancelled
                                    ? EditorTheme.accentAmber
                                    : Colors.redAccent,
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
          ),
        ),
        actions: _isRendering
            ? [
                OutlinedButton(
                  onPressed: _isCancelling ? null : _cancelRender,
                  child: Text(_isCancelling ? 'Cancelando...' : 'Cancelar'),
                ),
              ]
            : [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(_result),
                  child: const Text('Fechar'),
                ),
                FilledButton.icon(
                  onPressed: _canStartRender ? _startRender : null,
                  icon: const Icon(Icons.movie_creation_outlined, size: 15),
                  label: const Text('Renderizar'),
                ),
              ],
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: EditorTheme.textSecondary,
      ),
    );
  }

  Widget _buildSampleRateDropdown() {
    return DropdownButtonFormField<int>(
      initialValue: _sampleRate,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Taxa de amostragem',
        isDense: true,
      ),
      dropdownColor: EditorTheme.bgElevated,
      items: [
        for (final sr in _sampleRateOptions)
          DropdownMenuItem<int>(
            value: sr,
            child: Text('$sr Hz'),
          ),
      ],
      onChanged: _isRendering
          ? null
          : (val) {
              if (val != null) setState(() => _sampleRate = val);
            },
    );
  }

  Widget _buildIntervalOption({
    required RenderIntervalMode mode,
    required String title,
    required String trailing,
    required bool enabled,
  }) {
    final selected = _intervalMode == mode;
    return InkWell(
      onTap: enabled
          ? () => setState(() {
                _intervalMode = mode;
                _errorMessage = null;
              })
          : null,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? EditorTheme.bgElevated : EditorTheme.bgDark,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: selected ? EditorTheme.accent : EditorTheme.border,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 15,
              color: !enabled
                  ? EditorTheme.textMuted.withValues(alpha: 0.45)
                  : (selected
                      ? EditorTheme.accent
                      : EditorTheme.textSecondary),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  color: enabled
                      ? EditorTheme.textPrimary
                      : EditorTheme.textMuted.withValues(alpha: 0.5),
                ),
              ),
            ),
            Text(
              trailing,
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: enabled
                    ? EditorTheme.textSecondary
                    : EditorTheme.textMuted.withValues(alpha: 0.45),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
