import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/theme_controller.dart';

/// 设置页可折叠/可隐藏管理的模块清单（仅隐藏不删除）
enum SettingsModuleId {
  appearance('appearance', '外观与排版（日夜/色系/列数）'),
  emblems('emblems', '10 枚片名徽标图鉴'),
  cloudSync('cloudSync', '零知识加密云同步与导出'),
  metadata('metadata', '影视资料识别优先级'),
  sources('sources', '开源影视源管理'),
  appUpdate('appUpdate', '版本更新与免梯渠道');

  const SettingsModuleId(this.key, this.title);

  final String key;
  final String title;

  static SettingsModuleId? fromKey(String key) {
    for (final item in values) {
      if (item.key == key) return item;
    }
    return null;
  }
}

/// 设置模块显示、折叠与排序持久化状态
@immutable
class SettingsLayoutState {
  const SettingsLayoutState({
    required this.order,
    required this.visible,
    required this.collapsed,
  });

  factory SettingsLayoutState.defaults() {
    return SettingsLayoutState(
      order: List<SettingsModuleId>.unmodifiable(SettingsModuleId.values),
      visible: Map<SettingsModuleId, bool>.unmodifiable(<SettingsModuleId, bool>{
        for (final id in SettingsModuleId.values) id: true,
      }),
      collapsed: Map<SettingsModuleId, bool>.unmodifiable(
        <SettingsModuleId, bool>{
          for (final id in SettingsModuleId.values) id: false,
        },
      ),
    );
  }

  final List<SettingsModuleId> order;
  final Map<SettingsModuleId, bool> visible;
  final Map<SettingsModuleId, bool> collapsed;

  bool isVisible(SettingsModuleId id) => visible[id] ?? true;
  bool isCollapsed(SettingsModuleId id) => collapsed[id] ?? false;

  List<SettingsModuleId> get visibleOrdered =>
      order.where(isVisible).toList(growable: false);

  bool get allVisibleCollapsed =>
      visibleOrdered.isNotEmpty && visibleOrdered.every(isCollapsed);

  SettingsLayoutState copyWith({
    List<SettingsModuleId>? order,
    Map<SettingsModuleId, bool>? visible,
    Map<SettingsModuleId, bool>? collapsed,
  }) {
    return SettingsLayoutState(
      order: order ?? this.order,
      visible: visible ?? this.visible,
      collapsed: collapsed ?? this.collapsed,
    );
  }

  String toJsonString() {
    return jsonEncode(<String, Object?>{
      'order': order.map((e) => e.key).toList(growable: false),
      'visible': <String, bool>{
        for (final e in visible.entries) e.key.key: e.value,
      },
      'collapsed': <String, bool>{
        for (final e in collapsed.entries) e.key.key: e.value,
      },
    });
  }

  static SettingsLayoutState fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return SettingsLayoutState.defaults();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return SettingsLayoutState.defaults();
      }
      final parsedOrder = <SettingsModuleId>[];
      final rawOrder = decoded['order'];
      if (rawOrder is List) {
        for (final item in rawOrder) {
          if (item is String) {
            final id = SettingsModuleId.fromKey(item);
            if (id != null && !parsedOrder.contains(id)) {
              parsedOrder.add(id);
            }
          }
        }
      }
      for (final id in SettingsModuleId.values) {
        if (!parsedOrder.contains(id)) parsedOrder.add(id);
      }

      final parsedVisible = <SettingsModuleId, bool>{
        for (final id in SettingsModuleId.values) id: true,
      };
      final rawVisible = decoded['visible'];
      if (rawVisible is Map) {
        for (final entry in rawVisible.entries) {
          final id = SettingsModuleId.fromKey(entry.key.toString());
          if (id != null && entry.value is bool) {
            parsedVisible[id] = entry.value as bool;
          }
        }
      }

      final parsedCollapsed = <SettingsModuleId, bool>{
        for (final id in SettingsModuleId.values) id: false,
      };
      final rawCollapsed = decoded['collapsed'];
      if (rawCollapsed is Map) {
        for (final entry in rawCollapsed.entries) {
          final id = SettingsModuleId.fromKey(entry.key.toString());
          if (id != null && entry.value is bool) {
            parsedCollapsed[id] = entry.value as bool;
          }
        }
      }

      return SettingsLayoutState(
        order: List<SettingsModuleId>.unmodifiable(parsedOrder),
        visible: Map<SettingsModuleId, bool>.unmodifiable(parsedVisible),
        collapsed: Map<SettingsModuleId, bool>.unmodifiable(parsedCollapsed),
      );
    } catch (_) {
      return SettingsLayoutState.defaults();
    }
  }
}

class SettingsLayoutController extends Notifier<SettingsLayoutState> {
  static const String storageKey = 'reellog.settings.module_layout';

  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  @override
  SettingsLayoutState build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return SettingsLayoutState.fromJsonString(prefs.getString(storageKey));
  }

  Future<void> setModuleVisible(SettingsModuleId id, bool enabled) async {
    final next = Map<SettingsModuleId, bool>.from(state.visible)..[id] = enabled;
    state = state.copyWith(visible: Map<SettingsModuleId, bool>.unmodifiable(next));
    await _prefs.setString(storageKey, state.toJsonString());
  }

  Future<void> toggleCollapsed(SettingsModuleId id) async {
    final next = Map<SettingsModuleId, bool>.from(state.collapsed)
      ..[id] = !state.isCollapsed(id);
    state = state.copyWith(
      collapsed: Map<SettingsModuleId, bool>.unmodifiable(next),
    );
    await _prefs.setString(storageKey, state.toJsonString());
  }

  Future<void> setAllCollapsed(bool collapsed) async {
    final next = <SettingsModuleId, bool>{
      for (final id in SettingsModuleId.values) id: collapsed,
    };
    state = state.copyWith(
      collapsed: Map<SettingsModuleId, bool>.unmodifiable(next),
    );
    await _prefs.setString(storageKey, state.toJsonString());
  }

  Future<void> moveToIndex(int oldIndex, int targetIndex) async {
    final nextOrder = List<SettingsModuleId>.from(state.order);
    if (oldIndex < 0 ||
        oldIndex >= nextOrder.length ||
        targetIndex < 0 ||
        targetIndex >= nextOrder.length ||
        oldIndex == targetIndex) {
      return;
    }
    final moved = nextOrder.removeAt(oldIndex);
    nextOrder.insert(targetIndex, moved);
    state = state.copyWith(order: List<SettingsModuleId>.unmodifiable(nextOrder));
    await _prefs.setString(storageKey, state.toJsonString());
  }

  Future<void> resetDefaults() async {
    state = SettingsLayoutState.defaults();
    await _prefs.remove(storageKey);
  }
}

final settingsLayoutControllerProvider =
    NotifierProvider<SettingsLayoutController, SettingsLayoutState>(
      SettingsLayoutController.new,
    );
