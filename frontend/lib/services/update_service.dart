import 'dart:convert';
import 'dart:io';

class AppReleaseInfo {
  const AppReleaseInfo({
    required this.version,
    required this.tagName,
    required this.title,
    required this.notes,
    required this.htmlUrl,
    this.downloadUrl,
    this.assetName,
    this.assetSizeBytes,
  });

  final String version;
  final String tagName;
  final String title;
  final String notes;
  final String htmlUrl;
  final String? downloadUrl;
  final String? assetName;
  final int? assetSizeBytes;
}

class UpdateService {
  static const String currentVersion = '1.0.2';
  static const String githubRepo = 'ManoTaz/PrismaCut';

  static List<int> _parseSemVer(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[-+]')).first;
    final parts = cleaned.split('.');
    return [
      for (var i = 0; i < 3; i++)
        i < parts.length ? (int.tryParse(parts[i].trim()) ?? 0) : 0,
    ];
  }

  /// Retorna > 0 se [a] > [b], < 0 se [a] < [b], e 0 se iguais.
  static int compareVersions(String a, String b) {
    final va = _parseSemVer(a);
    final vb = _parseSemVer(b);
    for (var i = 0; i < 3; i++) {
      if (va[i] != vb[i]) return va[i].compareTo(vb[i]);
    }
    return 0;
  }

  static AppReleaseInfo? parseLatestReleaseJson(
    Map<String, dynamic> json, {
    String currentVer = currentVersion,
  }) {
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = (json['tag_name'] as String?)?.trim() ?? '';
    if (tag.isEmpty) return null;
    final remoteVer = tag.replaceFirst(RegExp(r'^[vV]'), '');
    if (compareVersions(remoteVer, currentVer) <= 0) {
      return null;
    }

    String? downloadUrl;
    String? assetName;
    int? assetSize;
    final rawAssets = json['assets'];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        if (item is! Map<String, dynamic>) continue;
        final name = (item['name'] as String?) ?? '';
        final url = (item['browser_download_url'] as String?) ?? '';
        if (name.toLowerCase().endsWith('.exe') && url.isNotEmpty) {
          downloadUrl = url;
          assetName = name;
          assetSize = (item['size'] as num?)?.toInt();
          break;
        }
      }
    }

    return AppReleaseInfo(
      version: remoteVer,
      tagName: tag,
      title: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : 'Prisma Cut $tag',
      notes: (json['body'] as String?)?.trim() ?? '',
      htmlUrl: (json['html_url'] as String?) ?? 'https://github.com/$githubRepo/releases/latest',
      downloadUrl: downloadUrl,
      assetName: assetName,
      assetSizeBytes: assetSize,
    );
  }

  Future<AppReleaseInfo?> checkForUpdate({
    String currentVer = currentVersion,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri.parse('https://api.github.com/repos/$githubRepo/releases/latest');
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'PrismaCut-Updater/$currentVer');
      final res = await req.close().timeout(timeout);
      if (res.statusCode == 404) return null;
      if (res.statusCode != 200) {
        throw HttpException('GitHub retornou HTTP ${res.statusCode}', uri: uri);
      }
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      return parseLatestReleaseJson(decoded, currentVer: currentVer);
    } finally {
      client.close();
    }
  }

  Future<String> downloadInstaller(
    AppReleaseInfo release, {
    required void Function(int receivedBytes, int totalBytes) onProgress,
    bool Function()? isCancelled,
  }) async {
    final url = release.downloadUrl;
    if (url == null || url.isEmpty) {
      throw StateError('Nenhum instalador (.exe) anexado nesta release.');
    }

    final sep = Platform.pathSeparator;
    final safeName = (release.assetName ?? 'PrismaCut-Setup-${release.version}-win64.exe')
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    final outFile = File('${Directory.systemTemp.path}$sep$safeName');
    final tmpFile = File('${outFile.path}.part');
    if (await tmpFile.exists()) {
      await tmpFile.delete();
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    IOSink? sink;
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, 'PrismaCut-Updater/$currentVersion');
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException('Falha no download (HTTP ${res.statusCode})', uri: Uri.parse(url));
      }

      final total = res.contentLength > 0
          ? res.contentLength
          : (release.assetSizeBytes ?? -1);
      var received = 0;
      sink = tmpFile.openWrite();

      await for (final chunk in res) {
        if (isCancelled?.call() == true) {
          throw StateError('Download cancelado pelo usuário.');
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, total);
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (await outFile.exists()) {
        await outFile.delete();
      }
      await tmpFile.rename(outFile.path);
      return outFile.path;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> launchInstaller(String installerPath) async {
    await Process.start(
      installerPath,
      const ['/CLOSEAPPLICATIONS'],
      mode: ProcessStartMode.detached,
    );
  }
}
