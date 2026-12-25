import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/reel_shell.dart';
import '../../../core/theme/reel_palette.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/widgets/reel_star.dart';
import '../../../data/db/app_database.dart';
import '../../../data/db/models/media_meta.dart';
import '../providers/home_providers.dart';
import '../../library/providers/library_providers.dart';
import '../../player/presentation/reel_playback_launcher.dart';
import 'widgets/foreground_white_lily.dart';
import 'widgets/home_lower_stage.dart';
import 'widgets/tilted_filmstrip_carousel.dart';

/// 放映室首页：斜切剧场 + 前景白百合视差 + -14° 物理 35mm 胶卷 + 剧院待看剧目单
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _activeIndex = 0;
  double _lilyOffsetPx = 0.0;
  double _lilyRotDeg = 0.0;
  bool _lilySnap = false;

  void _handleParallaxChanged(double dragDeltaPx, bool snap) {
    final px = (dragDeltaPx * 0.06).clamp(-20.0, 20.0);
    final rot = (dragDeltaPx * 0.014).clamp(-4.0, 4.0);
    if (px == _lilyOffsetPx && rot == _lilyRotDeg && snap == _lilySnap) {
      return;
    }
    setState(() {
      _lilyOffsetPx = px;
      _lilyRotDeg = rot;
      _lilySnap = snap;
    });
  }

  Future<void> _handleLaunchMedia(BuildContext context, MediaItem item) async {
    await ReelPlaybackLauncher.launch(context: context, ref: ref, item: item);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final appearance = ref.watch(appearanceControllerProvider);
    final carouselAsync = ref.watch(homeCarouselItemsProvider);
    final playbillAsync = ref.watch(homePlaybillItemsProvider);
    final isWide = MediaQuery.sizeOf(context).width >= ReelShell.ipadBreakpoint;

    return carouselAsync.when(
      loading: () => Center(
        child: Text(
          'LOADING 35MM REEL…',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            letterSpacing: 1.8,
            color: palette.bronze,
          ),
        ),
      ),
      error: (err, _) => Center(
        child: Text('胶卷读取异常：$err', style: TextStyle(color: palette.accent)),
      ),
      data: (items) {
        if (items.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                ReelStar(size: 16, color: palette.accent),
                const SizedBox(height: 10),
                Text(
                  '暂无在看剧目 · 前往影库添加第一卷胶片',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          );
        }

        final safeIndex = _activeIndex.clamp(0, items.length - 1);
        final activeItem = items[safeIndex];
        final activeMeta = MediaMeta.parse(activeItem.metaJson);
        final playbillItems = playbillAsync.value ?? const <MediaItem>[];

        return LayoutBuilder(
          builder: (context, constraints) {
            final topInset = MediaQuery.paddingOf(context).top;
            final minStageHeight = math.max(
              0.0,
              constraints.maxHeight - topInset,
            );
            // 补偿 -14° 胶卷左下角垂落高度，避免在竖屏手机上与下方标尺和待看剧目单粘连
            final filmClearance = isWide ? 28.0 : 58.0;

            return SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: ColoredBox(
                  color: palette.homeUpper,
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    children: <Widget>[
                      // 1. 选中影片氛围微光层（与 prototype.html `.home-ambient-tint` 一致）
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 550),
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(0.5, -0.5),
                                radius: 1.05,
                                colors: <Color>[
                                  activeMeta.tintColor.withValues(alpha: 0.22),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      // 2. 斜切底层背景面（与 prototype.html `.home-lower-split` 一致）
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ClipPath(
                            clipper: _DiagonalSplitClipper(isWide: isWide),
                            child: ColoredBox(color: palette.homeLower),
                          ),
                        ),
                      ),
                      // 3. 主视觉内容流：右上角标 + -14° 物理胶卷 + 下方剧目单
                      SafeArea(
                        bottom: false,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: minStageHeight,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  // 右上角标（无杂乱功能按钮）
                                  SizedBox(
                                    height: isWide ? 94 : 106,
                                    child: Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        16,
                                        14,
                                        isWide ? 26 : 16,
                                        0,
                                      ),
                                      child: Align(
                                        alignment: Alignment.topRight,
                                        child: IgnorePointer(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: <Widget>[
                                              const ReelIndexBox(
                                                text: 'REEL · 35MM',
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                palette.isDark
                                                    ? 'NIGHT ROOM'
                                                    : 'DAY PRINT',
                                                style: TextStyle(
                                                  fontFamily: 'monospace',
                                                  fontSize: 9,
                                                  letterSpacing: 1.4,
                                                  color: palette.bronze,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              ReelStar(
                                                size: 11,
                                                color: palette.accent,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  // 斜穿屏幕 -14° 物理 35mm 胶卷
                                  TiltedFilmstripCarousel(
                                    items: items,
                                    activeIndex: safeIndex,
                                    applyPrintFilter:
                                        appearance.posterPrintFilter,
                                    onActiveIndexChanged: (nextIdx) {
                                      setState(() {
                                        _activeIndex = nextIdx;
                                      });
                                    },
                                    onLaunchMedia: (media) =>
                                        _handleLaunchMedia(context, media),
                                    onParallaxChanged: _handleParallaxChanged,
                                  ),
                                  SizedBox(height: filmClearance),
                                ],
                              ),
                              // 胶卷下方区：量角标尺 + 当前剧目 + 游标进度 + ACTION + 待看单
                              HomeLowerStage(
                                activeItem: activeItem,
                                playbillItems: playbillItems,
                                globalEmblemId: appearance.globalEmblemId,
                                isWide: isWide,
                                onLaunchMedia: (media) =>
                                    _handleLaunchMedia(context, media),
                                onOpenLibrary: () {
                                  ref
                                      .read(libraryModeProvider.notifier)
                                      .select('library');
                                  ref
                                      .read(activeTabProvider.notifier)
                                      .select(ReelTab.library);
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      // 4. 前景白百合（位于左上角并微调偏上，仅叶尖轻掠胶卷上缘，完全 IgnorePointer）
                      Positioned(
                        top: isWide ? -54 : -48,
                        left: isWide ? -14 : -24,
                        child: ForegroundWhiteLily(
                          key: const Key('foreground-white-lily'),
                          parallaxOffsetPx: _lilyOffsetPx,
                          parallaxRotationDeg: _lilyRotDeg,
                          isWide: isWide,
                          animateSnap: _lilySnap,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _DiagonalSplitClipper extends CustomClipper<Path> {
  const _DiagonalSplitClipper({required this.isWide});

  final bool isWide;

  @override
  Path getClip(Size size) {
    final leftY = size.height * (isWide ? 0.62 : 0.56);
    final rightY = size.height * (isWide ? 0.24 : 0.30);
    return Path()
      ..moveTo(0, leftY)
      ..lineTo(size.width, rightY)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(_DiagonalSplitClipper oldClipper) =>
      oldClipper.isWide != isWide;
}
