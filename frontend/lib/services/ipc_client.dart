import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Exceção retornada pelo sidecar Python via JSON-RPC.
class IpcException implements Exception {
  IpcException(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'IpcException($code): $message';
}

/// Cliente JSON-RPC via stdin/stdout para comunicação com o sidecar Python.
class PythonIpcClient {
  PythonIpcClient({
    required this.pythonExecutable,
    required this.backendEntrypoint,
  });

  final String pythonExecutable;
  final String backendEntrypoint;

  Process? _process;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  final StreamController<Map<String, dynamic>> _notificationsController =
      StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;

  bool get isRunning => _process != null;
  Stream<Map<String, dynamic>> get notifications =>
      _notificationsController.stream;

  Future<void> start({
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    if (_process != null) return;

    final args = backendEntrypoint.isEmpty ? const <String>[] : [backendEntrypoint];
    final proc = await Process.start(
      pythonExecutable,
      args,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    _process = proc;

    _stdoutSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_handleLine);

    _stderrSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((_) {});

    proc.exitCode.then((code) {
      if (_process == proc) {
        _process = null;
      }
      for (final completer in _pending.values) {
        if (!completer.isCompleted) {
          completer.completeError(StateError('Sidecar Python encerrou (código $code).'));
        }
      }
      _pending.clear();
    });
  }

  @visibleForTesting
  void handleLineForTest(String line) => _handleLine(line);

  void _handleLine(String line) {
    if (line.trim().isEmpty) return;
    final Map<String, dynamic> decoded;
    try {
      final raw = jsonDecode(line);
      if (raw is! Map<String, dynamic>) return;
      decoded = raw;
    } catch (_) {
      return;
    }

    final rawId = decoded['id'];
    if (rawId == null) {
      if (decoded['method'] is String && !_notificationsController.isClosed) {
        _notificationsController.add(decoded);
      }
      return;
    }

    final id = rawId is int ? rawId : (rawId is num ? rawId.toInt() : null);
    if (id == null) return;

    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;

    final rawError = decoded['error'];
    if (rawError != null) {
      final err = rawError is Map<String, dynamic>
          ? rawError
          : <String, dynamic>{};
      completer.completeError(
        IpcException(
          (err['code'] as num?)?.toInt() ?? -32000,
          err['message']?.toString() ?? 'Erro IPC',
        ),
      );
      return;
    }

    final rawResult = decoded['result'];
    completer.complete(
      rawResult is Map<String, dynamic> ? rawResult : <String, dynamic>{},
    );
  }

  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic>? params,
    Duration? timeout = const Duration(seconds: 180),
  ]) async {
    final proc = _process;
    if (proc == null) {
      throw StateError('PythonIpcClient não foi iniciado.');
    }

    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;

    final payload = jsonEncode({
      'id': id,
      'method': method,
      'params': params ?? <String, dynamic>{},
    });
    proc.stdin.writeln(payload);
    await proc.stdin.flush();

    if (timeout == null) {
      return completer.future;
    }
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw TimeoutException('Tempo limite excedido na chamada IPC: $method');
      },
    );
  }

  Future<void> dispose() async {
    final proc = _process;
    _process = null;
    await _stdoutSub?.cancel();
    _stdoutSub = null;
    await _stderrSub?.cancel();
    _stderrSub = null;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('IPC encerrado.'));
      }
    }
    _pending.clear();
    if (!_notificationsController.isClosed) {
      await _notificationsController.close();
    }
    if (proc != null) {
      try {
        await proc.stdin.close();
      } catch (_) {}
      final exited = await proc.exitCode
          .then((_) => true)
          .timeout(const Duration(milliseconds: 350), onTimeout: () => false);
      if (!exited) {
        if (Platform.isWindows) {
          try {
            await Process.run('taskkill', ['/PID', '${proc.pid}', '/T', '/F']);
          } catch (_) {}
        }
        proc.kill();
      }
    }
  }
}
