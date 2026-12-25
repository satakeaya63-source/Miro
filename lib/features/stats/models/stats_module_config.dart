import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/theme_controller.dart';

/// 统计中心模块化看板的 10 个内置板块（支持开关隐藏与拖拽排序，不提供删除）
enum StatsModuleId {
  summary('summary', '总览档案表'),
  chronicle('chronicle', '光影编年史（年代跨度）'),
  badges('badges', '观影徽章殿堂（30枚）'),
  timeline('timeline', '精确放映日志'),
  moon('moon', '28天月相热力图'),
  dial('dial', '24H 星象作息盘'),
  records('records', '个人最高纪录'),
  split('split', '黑胶分区偏好'),
  deviceSplit('deviceSplit', '手机 vs iPad 设备对比'),
  completion('completion', '追剧通关率');

  const StatsModuleId(this.key, this.title);

  final String key;
  final String title;

  static StatsModuleId? fromKey(String key) {
    for (final item in values) {
      if (item.key == key) return item;
    }
    return null;
  }
}

/// 统计板块显示与排序持久化状态
@immutable
class StatsLayoutState {
  const StatsLayoutState({required this.order, required this.visible});

  factory StatsLayoutState.defaults() {
    return StatsLayoutState(
      order: List<StatsModuleId>.unmodifiable(StatsModuleId.values),
      visible: Map<StatsModuleId, bool>.unmodifiable(<StatsModuleId, bool>{
        for (final id in StatsModuleId.values) id: true,
      }),
    );
  }

  final List<StatsModuleId> order;
  final Map<StatsModuleId, bool> visible;

  bool isVisible(StatsModuleId id) => visible[id] ?? true;

  List<StatsModuleId> get visibleOrdered =>
      order.where(isVisible).toList(growable: false);

  StatsLayoutState copyWith({
    List<StatsModuleId>? order,
    Map<StatsModuleId, bool>? visible,
  }) {
    return StatsLayoutState(
      order: order ?? this.order,
      visible: visible ?? this.visible,
    );
  }

  String toJsonString() {
    return jsonEncode(<String, Object?>{
      'order': order.map((e) => e.key).toList(growable: false),
      'visible': <String, bool>{
        for (final entry in visible.entries) entry.key.key: entry.value,
      },
    });
  }

  static StatsLayoutState fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return StatsLayoutState.defaults();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return StatsLayoutState.defaults();
      }
      final rawOrder = decoded['order'];
      final parsedOrder = <StatsModuleId>[];
      if (rawOrder is List) {
        for (final item in rawOrder) {
          if (item is String) {
            final id = StatsModuleId.fromKey(item);
            if (id != null && !parsedOrder.contains(id)) {
              parsedOrder.add(id);
            }
          }
        }
      }
      for (final id in StatsModuleId.values) {
        if (!parsedOrder.contains(id)) {
          parsedOrder.add(id);
        }
      }

      final rawVisible = decoded['visible'];
      final parsedVisible = <StatsModuleId, bool>{
        for (final id in StatsModuleId.values) id: true,
      };
      if (rawVisible is Map) {
        for (final entry in rawVisible.entries) {
          final id = StatsModuleId.fromKey(entry.key.toString());
          if (id != null && entry.value is bool) {
            parsedVisible[id] = entry.value as bool;
          }
        }
      }

      return StatsLayoutState(
        order: List<StatsModuleId>.unmodifiable(parsedOrder),
        visible: Map<StatsModuleId, bool>.unmodifiable(parsedVisible),
      );
    } catch (_) {
      return StatsLayoutState.defaults();
    }
  }
}

class StatsLayoutController extends Notifier<StatsLayoutState> {
  static const String storageKey = 'reellog.stats.module_layout';

  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  @override
  StatsLayoutState build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return StatsLayoutState.fromJsonString(prefs.getString(storageKey));
  }

  Future<void> setModuleVisible(StatsModuleId id, bool enabled) async {
    final nextVisible = Map<StatsModuleId, bool>.from(state.visible)
      ..[id] = enabled;
    state = state.copyWith(
      visible: Map<StatsModuleId, bool>.unmodifiable(nextVisible),
    );
    await _prefs.setString(storageKey, state.toJsonString());
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    var target = newIndex;
    if (oldIndex < target) {
      target -= 1;
    }
    await moveToIndex(oldIndex, target);
  }

  /// 直接移动到目标下标（对齐 Flutter 3.41+ ReorderableListView.onReorderItem 已调整后的语义）
  Future<void> moveToIndex(int oldIndex, int targetIndex) async {
    final nextOrder = List<StatsModuleId>.from(state.order);
    if (oldIndex < 0 ||
        oldIndex >= nextOrder.length ||
        targetIndex < 0 ||
        targetIndex >= nextOrder.length ||
        oldIndex == targetIndex) {
      return;
    }
    final moved = nextOrder.removeAt(oldIndex);
    nextOrder.insert(targetIndex, moved);
    state = state.copyWith(order: List<StatsModuleId>.unmodifiable(nextOrder));
    await _prefs.setString(storageKey, state.toJsonString());
  }

  Future<void> resetDefaults() async {
    state = StatsLayoutState.defaults();
    await _prefs.remove(storageKey);
  }
}

final statsLayoutControllerProvider =
    NotifierProvider<StatsLayoutController, StatsLayoutState>(
      StatsLayoutController.new,
    );
