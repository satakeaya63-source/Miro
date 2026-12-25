import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/reel_palette.dart';
import '../core/widgets/print_grain_overlay.dart';
import '../core/widgets/reel_nav_icons.dart';
import '../data/db/db_provider.dart';
import '../features/home/providers/home_providers.dart';
import '../features/home/presentation/home_screen.dart';
import '../features/library/presentation/library_screen.dart';
import '../features/player/engine/sleep_guard_storage.dart';
import '../features/player/presentation/sleep_guard_dialog.dart';
import '../features/library/presentation/watched_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/stats/presentation/stats_screen.dart';
import '../features/sync/models/cloud_sync_config.dart';
import '../features/sync/providers/sync_providers.dart';
import '../features/update/app_update_dialog.dart';
import '../features/update/app_update_service.dart';

/// 放映室 ReelLog 自适应主壳层
///
/// - 手机端（宽度 < 720dp）：底部 5 枚纯矢量版画图标导航栏（无文字、无数字）
/// - iPad 横屏 / 宽屏（宽度 >= 720dp）：左侧 70dp 竖向导轨 Navigation Rail（顶部「映」印章 + 5 枚矢量图标 + 底部竖排 VPS·SYNC）
class ReelShell extends ConsumerStatefulWidget {
  const ReelShell({super.key});

  static const double ipadBreakpoint = 720;

  @override
  ConsumerState<ReelShell> createState() => _ReelShellState();
}

class _ReelShellState extends ConsumerState<ReelShell>
    with WidgetsBindingObserver {
  bool _checkingSleepGuard = false;
  bool _checkedAppUpdate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkPendingSleepGuard();
      unawaited(
        ref.read(cloudSyncControllerProvider.notifier).checkOnLaunchOrResume(),
      );
      unawaited(_checkAppUpdateSilently());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPendingSleepGuard();
      unawaited(
        ref.read(cloudSyncControllerProvider.notifier).checkOnLaunchOrResume(),
      );
    } else if (state == AppLifecycleState.paused) {
      unawaited(
        ref.read(cloudSyncControllerProvider.notifier).syncOnBackground(),
      );
    }
  }

  Future<void> _checkAppUpdateSilently() async {
    if (_checkedAppUpdate || !mounted) return;
    _checkedAppUpdate = true;
    final endpoint = ref.read(cloudSyncControllerProvider).normalizedEndpoint;
    if (endpoint.isEmpty || endpoint == CloudSyncState.defaultWorkerEndpoint) {
      return;
    }
    try {
      final service = ref.read(appUpdateServiceProvider);
      final current = await service.getCurrentPackageInfo();
      final latest = await service.fetchLatest(workerEndpoint: endpoint);
      if (!mounted || !latest.isNewerThan(current)) return;
      await AppUpdateDialog.show(
        context: context,
        current: current,
        update: latest,
        service: service,
      );
    } catch (_) {
      // 静默忽略网络异常，不干扰正常启动
    }
  }

  Future<void> _checkPendingSleepGuard() async {
    if (_checkingSleepGuard || !mounted) return;
    final storage = ref.read(sleepGuardStorageProvider);
    final pending = storage.readPending();
    if (pending == null) return;

    _checkingSleepGuard = true;
    try {
      await SleepGuardDialog.show(
        context: context,
        record: pending,
        sessionDao: ref.read(sessionDaoProvider),
        storage: storage,
      );
    } finally {
      _checkingSleepGuard = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final activeTab = ref.watch(activeTabProvider);
    final tabController = ref.read(activeTabProvider.notifier);
    final isWide = MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;

    final pages = const <Widget>[
      HomeScreen(),
      LibraryScreen(),
      StatsScreen(),
      WatchedScreen(),
      SettingsScreen(),
    ];

    final viewport = ColoredBox(
      color: palette.bg,
      child: IndexedStack(index: activeTab.index, children: pages),
    );

    return Scaffold(
      backgroundColor: palette.bg,
      body: Stack(
        children: <Widget>[
          if (isWide)
            Row(
              children: <Widget>[
                _IpadNavigationRail(
                  activeTab: activeTab,
                  onSelect: tabController.select,
                ),
                Expanded(child: viewport),
              ],
            )
          else
            Column(
              children: <Widget>[
                Expanded(child: viewport),
                _PhoneBottomNav(
                  activeTab: activeTab,
                  onSelect: tabController.select,
                ),
              ],
            ),
          const Positioned.fill(child: PrintGrainOverlay()),
        ],
      ),
    );
  }
}

class _PhoneBottomNav extends StatelessWidget {
  const _PhoneBottomNav({required this.activeTab, required this.onSelect});

  final ReelTab activeTab;
  final ValueChanged<ReelTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return Container(
      key: const Key('phone-bottom-nav'),
      decoration: BoxDecoration(
        color: palette.navBg,
        border: Border(top: BorderSide(color: palette.navBorder, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: ReelTab.values
                .map(
                  (tab) => Expanded(
                    child: ReelNavIconButton(
                      key: Key('nav-tab-${tab.name}'),
                      tab: tab,
                      active: tab == activeTab,
                      onTap: () => onSelect(tab),
                    ),
                  ),
                )
                .toList(growable: false),
          ),
        ),
      ),
    );
  }
}

class _IpadNavigationRail extends StatelessWidget {
  const _IpadNavigationRail({required this.activeTab, required this.onSelect});

  final ReelTab activeTab;
  final ValueChanged<ReelTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return Container(
      key: const Key('ipad-nav-rail'),
      width: 70,
      decoration: BoxDecoration(
        color: palette.navBg,
        border: Border(right: BorderSide(color: palette.navBorder, width: 1)),
      ),
      child: SafeArea(
        right: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              // 顶部双框「映」字剧场印章
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  border: Border.all(color: palette.borderStrong, width: 1),
                ),
                padding: const EdgeInsets.all(2.5),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: palette.accent, width: 1),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '映',
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: palette.text,
                      height: 1.0,
                    ),
                  ),
                ),
              ),
              // 中部 5 枚定制版画矢量图标
              Column(
                mainAxisSize: MainAxisSize.min,
                children: ReelTab.values
                    .map(
                      (tab) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: ReelNavIconButton(
                          key: Key('rail-tab-${tab.name}'),
                          tab: tab,
                          active: tab == activeTab,
                          isRail: true,
                          onTap: () => onSelect(tab),
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
              // 底部竖排 VPS·SYNC 印记
              RotatedBox(
                quarterTurns: 1,
                child: Text(
                  'VPS·SYNC',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 9,
                    letterSpacing: 1.5,
                    color: palette.bronze,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
