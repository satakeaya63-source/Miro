import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../sync/models/cloud_sync_config.dart';
import '../sync/providers/sync_providers.dart';

@immutable
class AppPackageInfo {
  const AppPackageInfo({
    required this.versionName,
    required this.buildNumber,
    this.abis = const <String>[],
  });

  static const AppPackageInfo fallback = AppPackageInfo(
    versionName: '1.0.0',
    buildNumber: 1,
    abis: <String>['arm64-v8a'],
  );

  final String versionName;
  final int buildNumber;
  final List<String> abis;

  /// If a previous split-ABI APK carried Flutter's 1000*ABI prefix (e.g. 2001),
  /// normalize only when below the new unified 3000+ CI build number range.
  int get comparableBuildNumber {
    if (buildNumber >= 1000 && buildNumber < 3000) {
      return buildNumber % 1000;
    }
    return buildNumber;
  }

  String get displayLabel => 'v$versionName ($buildNumber)';
}

@immutable
class AppUpdateAsset {
  const AppUpdateAsset({
    required this.name,
    required this.url,
    required this.size,
  });

  final String name;
  final String url;
  final int size;

  factory AppUpdateAsset.fromJson(Map<String, dynamic> json) {
    return AppUpdateAsset(
      name: (json['name'] ?? '').toString(),
      url: (json['url'] ?? '').toString(),
      size: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}

@immutable
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.tag,
    required this.notes,
    required this.publishedAt,
    required this.signingMode,
    this.arm64,
    this.universal,
  });

  final String version;
  final int buildNumber;
  final String tag;
  final String notes;
  final String publishedAt;
  final String signingMode;
  final AppUpdateAsset? arm64;
  final AppUpdateAsset? universal;

  AppUpdateAsset? preferredAsset(List<String> abis) {
    final wantsArm64 = abis.any((a) => a.toLowerCase().contains('arm64'));
    if (wantsArm64 && arm64 != null && arm64!.url.isNotEmpty) {
      return arm64;
    }
    if (universal != null && universal!.url.isNotEmpty) {
      return universal;
    }
    return arm64;
  }

  bool isNewerThan(AppPackageInfo current) {
    if (buildNumber > 0 && current.comparableBuildNumber > 0) {
      if (buildNumber > current.comparableBuildNumber &&
          buildNumber > current.buildNumber) {
        return true;
      }
      if (buildNumber <= current.buildNumber &&
          buildNumber <= current.comparableBuildNumber) {
        return _compareSemver(version, current.versionName) > 0;
      }
    }
    return _compareSemver(version, current.versionName) > 0;
  }

  static int _compareSemver(String a, String b) {
    List<int> parse(String s) {
      final cleaned = s.replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
      return cleaned
          .split('.')
          .map((part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
          .toList(growable: false);
    }

    final pa = parse(a);
    final pb = parse(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    final assetsRaw = json['assets'];
    AppUpdateAsset? arm64;
    AppUpdateAsset? universal;
    if (assetsRaw is Map) {
      final arm64Raw = assetsRaw['arm64'];
      if (arm64Raw is Map) {
        arm64 = AppUpdateAsset.fromJson(Map<String, dynamic>.from(arm64Raw));
      }
      final uniRaw = assetsRaw['universal'];
      if (uniRaw is Map) {
        universal = AppUpdateAsset.fromJson(Map<String, dynamic>.from(uniRaw));
      }
    }
    return AppUpdateInfo(
      version: (json['version'] ?? '0.0.0').toString(),
      buildNumber: (json['build_number'] as num?)?.toInt() ?? 0,
      tag: (json['tag'] ?? 'latest').toString(),
      notes: (json['notes'] ?? '').toString(),
      publishedAt: (json['published_at'] ?? '').toString(),
      signingMode: (json['signing_mode'] ?? 'unknown').toString(),
      arm64: arm64,
      universal: universal,
    );
  }
}

class AppUpdateService {
  AppUpdateService({required this.dio});

  static const defaultUpdateEndpoint = 'https://update.692718.xyz';

  static String resolveEndpoint(CloudSyncState sync) {
    final endpoint = sync.normalizedEndpoint;
    // ponytail: default sync endpoint is still a placeholder; updates have a live host.
    return endpoint.isEmpty || endpoint == CloudSyncState.defaultWorkerEndpoint
        ? defaultUpdateEndpoint
        : endpoint;
  }

  static const MethodChannel _channel = MethodChannel(
    'com.reellog.reellog/app_updater',
  );

  final Dio dio;

  Future<AppPackageInfo> getCurrentPackageInfo() async {
    if (kIsWeb || !Platform.isAndroid) {
      return AppPackageInfo.fallback;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getPackageInfo',
      );
      if (raw == null) return AppPackageInfo.fallback;
      final abis = (raw['abis'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      return AppPackageInfo(
        versionName: (raw['versionName'] ?? '1.0.0').toString(),
        buildNumber: (raw['versionCode'] as num?)?.toInt() ?? 1,
        abis: abis,
      );
    } catch (_) {
      return AppPackageInfo.fallback;
    }
  }

  Future<AppUpdateInfo> fetchLatest({required String workerEndpoint}) async {
    var base = workerEndpoint.trim();
    if (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final resp = await dio.get<dynamic>(
      '$base/api/update/latest',
      options: Options(
        receiveTimeout: const Duration(seconds: 12),
        sendTimeout: const Duration(seconds: 8),
      ),
    );
    final data = resp.data;
    if (data is! Map) {
      throw StateError('更新接口返回了非 JSON 格式的数据');
    }
    return AppUpdateInfo.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> downloadApk({
    required AppUpdateAsset asset,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final updatesDir = Directory(p.join(tempDir.path, 'updates'));
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }
    final safeName = asset.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final savePath = p.join(updatesDir.path, safeName);
    await dio.download(
      asset.url,
      savePath,
      cancelToken: cancelToken,
      onReceiveProgress: (received, total) {
        onProgress(received, total > 0 ? total : asset.size);
      },
      options: Options(
        receiveTimeout: const Duration(minutes: 5),
        followRedirects: true,
      ),
    );
    return savePath;
  }

  Future<bool> installApk(String filePath) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('installApk', <String, String>{
      'path': filePath,
    });
    return ok ?? false;
  }
}

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  return AppUpdateService(dio: ref.watch(reellogDioProvider));
});

final appPackageInfoProvider = FutureProvider<AppPackageInfo>((ref) {
  return ref.watch(appUpdateServiceProvider).getCurrentPackageInfo();
});
