import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/reel_palette.dart';
import 'app_update_service.dart';

/// 放映室版画风应用内免梯更新弹窗（支持实时进度条与原地覆盖安装）
class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.current,
    required this.update,
    required this.service,
  });

  final AppPackageInfo current;
  final AppUpdateInfo update;
  final AppUpdateService service;

  static Future<void> show({
    required BuildContext context,
    required AppPackageInfo current,
    required AppUpdateInfo update,
    required AppUpdateService service,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) =>
          AppUpdateDialog(current: current, update: update, service: service),
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _downloading = false;
  int _received = 0;
  int _total = 0;
  String? _statusMessage;
  String? _errorMessage;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel('dialog closed');
    super.dispose();
  }

  Future<void> _startDownloadAndInstall() async {
    final asset = widget.update.preferredAsset(widget.current.abis);
    if (asset == null || asset.url.isEmpty) {
      setState(() {
        _errorMessage = '该版本未附带 Android APK 安装包，请稍后重试。';
      });
      return;
    }

    final token = CancelToken();
    setState(() {
      _cancelToken = token;
      _downloading = true;
      _received = 0;
      _total = asset.size;
      _errorMessage = null;
      _statusMessage = '正在通过 Cloudflare 渠道拉取 ${asset.name}…';
    });

    try {
      final path = await widget.service.downloadApk(
        asset: asset,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _statusMessage = '下载完成，正在调起系统安装器（原地覆盖，数据不丢失）…';
      });
      final launched = await widget.service.installApk(path);
      if (!mounted) return;
      if (!launched) {
        setState(() {
          _statusMessage = '安装包已保存至 $path（当前平台不支持自动调起 Android 安装器）';
        });
      }
    } on DioException catch (e) {
      if (!mounted) return;
      if (CancelToken.isCancel(e)) {
        setState(() {
          _downloading = false;
          _statusMessage = '已取消下载';
        });
      } else {
        setState(() {
          _downloading = false;
          _errorMessage = '下载失败：${e.message ?? e.type.name}';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _errorMessage = '安装失败：$e';
      });
    }
  }

  String _formatMb(int bytes) {
    if (bytes <= 0) return '0.0 MB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final asset = widget.update.preferredAsset(widget.current.abis);
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : 0.0;

    return Dialog(
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 440),
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border.all(color: palette.borderStrong, width: 1.5),
          boxShadow: <BoxShadow>[
            BoxShadow(color: palette.borderStrong, offset: const Offset(4, 4)),
          ],
        ),
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'NEW REEL · 发现新版本',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                          color: palette.accent,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '放映室 v${widget.update.version}',
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceAlt,
                    border: Border.all(color: palette.borderStrong),
                  ),
                  child: Text(
                    'BUILD ${widget.update.buildNumber}',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: palette.bronze,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: palette.surfaceAlt,
                border: Border.all(color: palette.line),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '当前 ${widget.current.displayLabel}  →  最新 v${widget.update.version} (${widget.update.buildNumber})',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                  if (asset != null && asset.size > 0)
                    Text(
                      _formatMb(asset.size),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: palette.accent,
                      ),
                    ),
                ],
              ),
            ),
            if (widget.update.notes.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 150),
                child: SingleChildScrollView(
                  child: Text(
                    widget.update.notes.trim(),
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.55,
                      color: palette.text,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              '同签名 Release 安装包将直接覆盖升级，无需卸载，本地观影记录、影评与快门笔记完整保留。',
              style: TextStyle(
                fontSize: 11,
                height: 1.5,
                color: palette.textMuted,
              ),
            ),
            if (_downloading) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                height: 8,
                decoration: BoxDecoration(
                  color: palette.surfaceAlt,
                  border: Border.all(color: palette.borderStrong),
                ),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: progress,
                  child: ColoredBox(color: palette.accent),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    '${(progress * 100).toStringAsFixed(0)}%',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                    ),
                  ),
                  Text(
                    '${_formatMb(_received)} / ${_formatMb(_total)}',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
            ],
            if (_statusMessage != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _statusMessage!,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10.5,
                  color: palette.bronze,
                ),
              ),
            ],
            if (_errorMessage != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _errorMessage!,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10.5,
                  color: palette.accent,
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      if (_downloading) {
                        _cancelToken?.cancel('user cancelled');
                      } else {
                        Navigator.of(context).pop();
                      }
                    },
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border.all(color: palette.borderStrong),
                      ),
                      child: Text(
                        _downloading ? '取消下载' : '稍后再说',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    key: const Key('app-update-install-btn'),
                    onTap: _downloading ? null : _startDownloadAndInstall,
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _downloading
                            ? palette.surfaceAlt
                            : palette.accent,
                        border: Border.all(
                          color: _downloading
                              ? palette.borderStrong
                              : palette.accent,
                        ),
                      ),
                      child: Text(
                        _downloading ? '下载中…' : '免梯下载并覆盖安装',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: _downloading
                              ? palette.textMuted
                              : const Color(0xFFEAE5DA),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
