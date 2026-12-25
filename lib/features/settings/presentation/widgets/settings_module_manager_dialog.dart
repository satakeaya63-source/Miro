import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/reel_palette.dart';
import '../../../../core/widgets/reel_star.dart';
import '../../models/settings_module_config.dart';

/// 设置页模块管理弹窗：支持勾选隐藏不需要的模块与调整顺序（仅隐藏，绝不删除）
class SettingsModuleManagerDialog extends ConsumerWidget {
  const SettingsModuleManagerDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierColor: const Color(0xD607090A),
      builder: (_) => const SettingsModuleManagerDialog(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.reelPalette;
    final layout = ref.watch(settingsLayoutControllerProvider);
    final controller = ref.read(settingsLayoutControllerProvider.notifier);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400, maxHeight: 540),
        child: Container(
          key: const Key('settings-module-manager-dialog'),
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border.all(color: palette.borderStrong, width: 2),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.accent,
                offset: const Offset(6, 6),
                blurRadius: 0,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: palette.borderStrong, width: 1.5),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    ReelStar(size: 10, color: palette.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '设置模块管理（隐藏与排序）',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                    ),
                    GestureDetector(
                      key: const Key('settings-module-manager-close'),
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Text(
                          '✕',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 14,
                            color: palette.text,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
                child: Text(
                  '关闭已配置好的模块仅做隐藏处理，不会删除任何设置或数据，随时可在此重新开启。',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    color: palette.bronze,
                    height: 1.4,
                  ),
                ),
              ),
              Flexible(
                child: ReorderableListView.builder(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  itemCount: layout.order.length,
                  onReorderItem: controller.moveToIndex,
                  itemBuilder: (context, index) {
                    final id = layout.order[index];
                    final visible = layout.isVisible(id);
                    return Container(
                      key: ValueKey<SettingsModuleId>(id),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        border: Border(
                          bottom: BorderSide(color: palette.line, width: 1),
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Row(
                        children: <Widget>[
                          ReorderableDragStartListener(
                            index: index,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Icon(
                                Icons.drag_indicator,
                                size: 18,
                                color: palette.bronze,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              id.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: visible
                                    ? palette.text
                                    : palette.textMuted,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: index > 0
                                ? () => controller.moveToIndex(index, index - 1)
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              child: Text(
                                '↑',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: index > 0
                                      ? palette.text
                                      : palette.line,
                                ),
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: index < layout.order.length - 1
                                ? () => controller.moveToIndex(index, index + 1)
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              child: Text(
                                '↓',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: index < layout.order.length - 1
                                      ? palette.text
                                      : palette.line,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            key: Key('settings-module-toggle-${id.key}'),
                            onTap: () =>
                                controller.setModuleVisible(id, !visible),
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: visible
                                    ? palette.accent
                                    : palette.surfaceAlt,
                                border: Border.all(
                                  color: visible
                                      ? palette.accent
                                      : palette.borderStrong,
                                  width: 1.5,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: visible
                                  ? const Text(
                                      '✓',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFEAE5DA),
                                        height: 1.0,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: palette.line)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    GestureDetector(
                      key: const Key('settings-module-reset'),
                      onTap: controller.resetDefaults,
                      child: Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border.all(color: palette.borderStrong),
                        ),
                        child: Text(
                          '全部恢复显示',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            color: palette.bronze,
                          ),
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        color: palette.accent,
                        alignment: Alignment.center,
                        child: const Text(
                          '完成',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFEAE5DA),
                          ),
                        ),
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
