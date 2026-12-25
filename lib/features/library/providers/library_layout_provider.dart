import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme_controller.dart';

/// 馆藏网格每行作品数（1 / 2 / 3），本地偏好持久化
class LibraryLayoutController extends Notifier<int> {
  static const String _key = 'reel_library_grid_columns';

  @override
  int build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getInt(_key) ?? 2;
    return (raw >= 1 && raw <= 3) ? raw : 2;
  }

  Future<void> setColumns(int value) async {
    if (value < 1 || value > 3 || value == state) return;
    state = value;
    await ref.read(sharedPreferencesProvider).setInt(_key, value);
  }
}

final libraryLayoutProvider = NotifierProvider<LibraryLayoutController, int>(
  LibraryLayoutController.new,
);

/// 帷幕之下每行作品数（1 / 2 / 3），本地偏好持久化（默认 2 列）
class WatchedLayoutController extends Notifier<int> {
  static const String _key = 'reel_watched_grid_columns';

  @override
  int build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getInt(_key) ?? 2;
    return (raw >= 1 && raw <= 3) ? raw : 2;
  }

  Future<void> setColumns(int value) async {
    if (value < 1 || value > 3 || value == state) return;
    state = value;
    await ref.read(sharedPreferencesProvider).setInt(_key, value);
  }
}

final watchedLayoutProvider = NotifierProvider<WatchedLayoutController, int>(
  WatchedLayoutController.new,
);
