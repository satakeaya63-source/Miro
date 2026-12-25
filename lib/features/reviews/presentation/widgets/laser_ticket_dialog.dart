import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/reel_palette.dart';
import '../../../../core/widgets/print_poster_art.dart';
import '../../../../core/widgets/reel_star.dart';
import '../../../../data/db/models/db_enums.dart';
import '../../providers/reviews_providers.dart';

/// 镭射典藏电影票弹窗（封面正面 -> 点击撕下票根 -> 3D 翻面查看完整影评）
class LaserTicketDialog extends StatefulWidget {
  const LaserTicketDialog({
    super.key,
    required this.item,
    this.onEdit,
  });

  final ReviewTicketItem item;
  final VoidCallback? onEdit;

  static Future<void> show({
    required BuildContext context,
    required ReviewTicketItem item,
    VoidCallback? onEdit,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: const Color(0xE006080A),
      builder: (_) => LaserTicketDialog(item: item, onEdit: onEdit),
    );
  }

  @override
  State<LaserTicketDialog> createState() => _LaserTicketDialogState();
}

class _LaserTicketDialogState extends State<LaserTicketDialog>
    with TickerProviderStateMixin {
  late final AnimationController _shimmerCtrl;
  late final AnimationController _tearCtrl;
  late final AnimationController _flipCtrl;

  bool _stubTorn = false;
  bool _showingBack = false;
  double _tiltX = 0.0;
  double _tiltY = 0.0;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();
    _tearCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _flipCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    );
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    _tearCtrl.dispose();
    _flipCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleTicketTap() async {
    if (!_stubTorn) {
      HapticFeedback.mediumImpact();
      setState(() => _stubTorn = true);
      await _tearCtrl.forward();
      if (!mounted) return;
      await Future<void>.delayed(const Duration(milliseconds: 140));
      if (!mounted) return;
      setState(() => _showingBack = true);
      await _flipCtrl.forward();
      return;
    }
    _toggleFlip();
  }

  Future<void> _toggleFlip() async {
    HapticFeedback.selectionClick();
    if (_showingBack) {
      setState(() => _showingBack = false);
      await _flipCtrl.reverse();
    } else {
      setState(() => _showingBack = true);
      await _flipCtrl.forward();
    }
  }

  void _resetTicket() {
    HapticFeedback.selectionClick();
    _flipCtrl.reverse();
    _tearCtrl.reverse();
    setState(() {
      _stubTorn = false;
      _showingBack = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final size = MediaQuery.sizeOf(context);
    final ticketWidth = math.min(316.0, size.width - 44);
    final ticketHeight = math.min(510.0, size.height - 170);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        key: const Key('laser-ticket-dialog'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 顶部引导提示
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              !_stubTorn
                  ? '✦ 点击镭射票撕下票根并翻阅影评 ✦'
                  : (_showingBack ? 'BACK · 影评正文（上下滑动阅读）' : 'FRONT · 已验票封面'),
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                letterSpacing: 1.2,
                color: palette.bronze,
              ),
            ),
          ),
          // 3D 翻面容器 + 手势倾斜光泽
          GestureDetector(
            key: const Key('laser-ticket-surface'),
            onTap: _handleTicketTap,
            onPanUpdate: (d) {
              setState(() {
                _tiltX = (_tiltX + d.delta.dx * 0.008).clamp(-0.22, 0.22);
                _tiltY = (_tiltY - d.delta.dy * 0.008).clamp(-0.22, 0.22);
              });
            },
            onPanEnd: (_) => setState(() {
              _tiltX = 0;
              _tiltY = 0;
            }),
            child: AnimatedBuilder(
              animation: Listenable.merge(<Listenable>[
                _shimmerCtrl,
                _tearCtrl,
                _flipCtrl,
              ]),
              builder: (context, _) {
                final flipT = Curves.easeInOutCubic.transform(_flipCtrl.value);
                final angle = flipT * math.pi;
                final isBackVisible = angle > math.pi / 2;
                final shimmerPos =
                    (_shimmerCtrl.value + _tiltX * 0.6).remainder(1.0);

                final transform = Matrix4.identity()
                  ..setEntry(3, 2, 0.0014)
                  ..rotateX(_tiltY * 0.35)
                  ..rotateY(angle + _tiltX * 0.35);

                return Transform(
                  alignment: Alignment.center,
                  transform: transform,
                  child: SizedBox(
                    width: ticketWidth,
                    height: ticketHeight,
                    child: isBackVisible
                        ? Transform(
                            alignment: Alignment.center,
                            transform: Matrix4.rotationY(math.pi),
                            child: _buildBackSide(
                              palette: palette,
                              shimmerPos: shimmerPos,
                            ),
                          )
                        : _buildFrontSide(
                            palette: palette,
                            shimmerPos: shimmerPos,
                            tearProgress: Curves.easeInCubic.transform(
                              _tearCtrl.value,
                            ),
                          ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          // 底部统一高度操作按钮条
          SizedBox(
            width: ticketWidth,
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _LaserActionBtn(
                    key: const Key('laser-ticket-flip-btn'),
                    label: !_stubTorn
                        ? '撕票翻面'
                        : (_showingBack ? '翻回封面' : '重看撕票'),
                    onTap: !_stubTorn
                        ? _handleTicketTap
                        : (_showingBack ? _toggleFlip : _resetTicket),
                  ),
                ),
                if (widget.onEdit != null) ...<Widget>[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _LaserActionBtn(
                      key: const Key('laser-ticket-edit-btn'),
                      label: '编辑影评',
                      accent: true,
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onEdit?.call();
                      },
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Expanded(
                  child: _LaserActionBtn(
                    key: const Key('laser-ticket-close-btn'),
                    label: '收起',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFrontSide({
    required ReelPalette palette,
    required double shimmerPos,
    required double tearProgress,
  }) {
    final item = widget.item;
    final (dateText, durText) = item.summaryParts;
    final stars = item.review.rating.round().clamp(1, 5);
    const mainRatio = 0.72;

    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final w = constraints.maxWidth;
        final mainH = h * mainRatio;
        final stubH = h - mainH;

        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            // 主票封面区
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: mainH,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0E1216),
                  border: Border.all(
                    color: const Color(0xFFD6C39A),
                    width: 1.6,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: const Color(0xFF7CE7FF).withValues(alpha: 0.24),
                      blurRadius: 22,
                      spreadRadius: -4,
                    ),
                    BoxShadow(
                      color: palette.accent.withValues(alpha: 0.35),
                      offset: const Offset(5, 5),
                      blurRadius: 0,
                    ),
                  ],
                ),
                clipBehavior: Clip.hardEdge,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    // 影片封面作为主体视觉
                    PrintPosterArt(
                      title: item.mediaTitle,
                      subtitle: item.year.isNotEmpty
                          ? '${item.category} · ${item.year}'
                          : item.category,
                      posterUrl: item.posterUrl,
                      posterKey: item.posterKey,
                      applyPrintFilter: false,
                    ),
                    // 底部电影海报压暗渐变，保证片名可读
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: <double>[0.0, 0.25, 0.58, 1.0],
                          colors: <Color>[
                            Color(0x990A0D10),
                            Color(0x140A0D10),
                            Color(0x380A0D10),
                            Color(0xE80A0D10),
                          ],
                        ),
                      ),
                    ),
                    // 镭射七彩全息光栅叠加层
                    IgnorePointer(
                      child: CustomPaint(
                        painter: _LaserHologramPainter(phase: shimmerPos),
                      ),
                    ),
                    // 顶部镭射烫金徽章
                    Positioned(
                      top: 10,
                      left: 10,
                      right: 10,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xB30B0F13),
                              border: Border.all(
                                color: const Color(0xFFE7D3A7),
                                width: 1,
                              ),
                            ),
                            child: Text(
                              'MIRO · LASER TICKET',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.2,
                                color: const Color(0xFFF3E7C9),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xB30B0F13),
                              border: Border.all(
                                color: const Color(0xFF9BE7FF),
                                width: 1,
                              ),
                            ),
                            child: Text(
                              'REEL · ${item.reelLetter}',
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.0,
                                color: Color(0xFFBCEFFF),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 底部片名、星级与撕票引导
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              ...List<Widget>.generate(5, (i) {
                                return Padding(
                                  padding: const EdgeInsets.only(right: 3),
                                  child: ReelStar(
                                    size: 11,
                                    color: i < stars
                                        ? const Color(0xFFF4D38B)
                                        : const Color(0x55EAE5DA),
                                  ),
                                );
                              }),
                              const SizedBox(width: 6),
                              Text(
                                <String>[
                                  item.category,
                                  if (item.year.isNotEmpty) item.year,
                                ].join(' · '),
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 9.5,
                                  color: Color(0xFFD6CEC0),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            item.mediaTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'serif',
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFF5F0E6),
                              height: 1.18,
                            ),
                          ),
                          if (tearProgress > 0.2) ...<Widget>[
                            const SizedBox(height: 6),
                            const Text(
                              '已检票 · 正在翻至背面影评…',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9,
                                color: Color(0xFF9BE7FF),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    // 底部撕口锯齿线
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 6,
                      child: CustomPaint(
                        painter: _PerforatedEdgePainter(
                          color: const Color(0xFFE7D3A7),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 可撕下票根区（包含看完时间、总计时间、基础信息与条码）
            if (tearProgress < 0.99)
              Positioned(
                top: mainH + tearProgress * 78,
                left: tearProgress * 12,
                width: w,
                height: stubH,
                child: Opacity(
                  opacity: (1.0 - tearProgress * 1.15).clamp(0.0, 1.0),
                  child: Transform.rotate(
                    angle: tearProgress * 0.14,
                    alignment: Alignment.topLeft,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[
                            Color(0xFF171E24),
                            Color(0xFF1D1824),
                            Color(0xFF132226),
                          ],
                        ),
                        border: const Border(
                          left: BorderSide(color: Color(0xFFD6C39A), width: 1.6),
                          right: BorderSide(
                            color: Color(0xFFD6C39A),
                            width: 1.6,
                          ),
                          bottom: BorderSide(
                            color: Color(0xFFD6C39A),
                            width: 1.6,
                          ),
                        ),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: palette.accent.withValues(alpha: 0.35),
                            offset: const Offset(5, 5),
                            blurRadius: 0,
                          ),
                        ],
                      ),
                      child: Stack(
                        children: <Widget>[
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _LaserHologramPainter(
                                  phase: (shimmerPos + 0.35).remainder(1.0),
                                  intensity: 0.22,
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: <Widget>[
                                    const Text(
                                      '✂ TEAR STUB · 点击撕下票根',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 8.5,
                                        letterSpacing: 1.0,
                                        color: Color(0xFF9BE7FF),
                                      ),
                                    ),
                                    Text(
                                      'ADMIT ONE',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 8.5,
                                        letterSpacing: 1.1,
                                        color: const Color(0xFFE7D3A7),
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: _StubInfoCol(
                                        label: 'WATCHED · 观影日期',
                                        value: dateText,
                                      ),
                                    ),
                                    Container(
                                      width: 1,
                                      height: 28,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      color: const Color(0x33EAE5DA),
                                    ),
                                    Expanded(
                                      child: _StubInfoCol(
                                        label: 'TOTAL · 总计耗时',
                                        value: durText,
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: <Widget>[
                                    Text(
                                      'NO. MIRO-${item.reelLetter}${(item.review.reviewId.hashCode.abs() % 9000 + 1000)}',
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 8.5,
                                        letterSpacing: 0.8,
                                        color: Color(0xB3EAE5DA),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 72,
                                      height: 14,
                                      child: CustomPaint(
                                        painter: _HorizontalMiniBarcodePainter(
                                          color: const Color(0xFFE7D3A7),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildBackSide({
    required ReelPalette palette,
    required double shimmerPos,
  }) {
    final item = widget.item;
    final isInk = TicketStyle.fromDb(item.review.ticketStyle) == TicketStyle.dark;
    final bg = isInk ? const Color(0xFF101519) : const Color(0xFFF4EFE4);
    final ink = isInk ? const Color(0xFFEAE5DA) : const Color(0xFF151B1E);
    final muted = isInk ? const Color(0xFFA7B1B5) : const Color(0xFF5D6569);
    final foil = isInk ? const Color(0xFFD9C396) : const Color(0xFF8A6F3E);
    final (dateText, durText) = item.summaryParts;
    final stars = item.review.rating.round().clamp(1, 5);

    return Container(
      key: const Key('laser-ticket-back'),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: foil, width: 1.8),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(0xFF9BE7FF).withValues(alpha: 0.18),
            blurRadius: 20,
            spreadRadius: -4,
          ),
          BoxShadow(
            color: palette.accent.withValues(alpha: 0.35),
            offset: const Offset(5, 5),
            blurRadius: 0,
          ),
        ],
      ),
      child: Stack(
        children: <Widget>[
          // 背面轻微镭射珠光质感
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _LaserHologramPainter(
                  phase: shimmerPos,
                  intensity: isInk ? 0.14 : 0.11,
                ),
              ),
            ),
          ),
          // 内嵌双细线版画框
          Positioned.fill(
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: foil.withValues(alpha: 0.45),
                      width: 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 顶部抬头
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'REVIEW · 观影手记',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w700,
                        color: foil,
                      ),
                    ),
                    Text(
                      'REEL · ${item.reelLetter}',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9,
                        letterSpacing: 1.1,
                        color: muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  item.mediaTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: ink,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    ...List<Widget>.generate(5, (i) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 3),
                        child: ReelStar(
                          size: 11,
                          color: i < stars
                              ? palette.accent
                              : muted.withValues(alpha: 0.3),
                        ),
                      );
                    }),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$dateText · $durText',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          color: muted,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // 中央星标分割线
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Container(
                        height: 1,
                        color: foil.withValues(alpha: 0.45),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: ReelStar(size: 10, color: palette.accent),
                    ),
                    Expanded(
                      child: Container(
                        height: 1,
                        color: foil.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // 可滚动完整影评正文
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '“',
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontSize: 28,
                            height: 0.8,
                            color: palette.accent.withValues(alpha: 0.6),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.review.content,
                          key: const Key('laser-ticket-full-content'),
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontSize: 14,
                            height: 1.78,
                            letterSpacing: 0.3,
                            color: ink.withValues(alpha: 0.94),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Container(height: 1, color: foil.withValues(alpha: 0.35)),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      '放映室 · ARCHIVED TICKET',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 8.5,
                        letterSpacing: 1.0,
                        color: muted,
                      ),
                    ),
                    SizedBox(
                      width: 64,
                      height: 12,
                      child: CustomPaint(
                        painter: _HorizontalMiniBarcodePainter(
                          color: foil.withValues(alpha: 0.8),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StubInfoCol extends StatelessWidget {
  const _StubInfoCol({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 8,
            letterSpacing: 0.8,
            color: Color(0x99EAE5DA),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFFF5F0E6),
          ),
        ),
      ],
    );
  }
}

class _LaserActionBtn extends StatelessWidget {
  const _LaserActionBtn({
    super.key,
    required this.label,
    required this.onTap,
    this.accent = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: accent ? palette.accent : const Color(0xE6141A1E),
          border: Border.all(
            color: accent ? palette.accent : const Color(0xFFD6C39A),
            width: 1.2,
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFFEAE5DA),
          ),
        ),
      ),
    );
  }
}

/// 镭射七彩光栅与流光绘制
class _LaserHologramPainter extends CustomPainter {
  const _LaserHologramPainter({
    required this.phase,
    this.intensity = 0.28,
  });

  final double phase;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shift = (phase * 2.4) - 0.7;
    final gradient = LinearGradient(
      begin: Alignment(-1.2 + shift, -1.0),
      end: Alignment(0.8 + shift, 1.0),
      colors: <Color>[
        Colors.transparent,
        const Color(0xFF7BE8FF).withValues(alpha: intensity * 0.65),
        const Color(0xFFE5A4FF).withValues(alpha: intensity * 0.8),
        const Color(0xFFFFE59A).withValues(alpha: intensity * 0.75),
        const Color(0xFF8CFFCB).withValues(alpha: intensity * 0.65),
        Colors.transparent,
      ],
      stops: const <double>[0.0, 0.26, 0.44, 0.56, 0.72, 1.0],
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = gradient.createShader(rect)
        ..blendMode = BlendMode.screen,
    );

    // 细腻斜向镭射微光线条
    final linePaint = Paint()
      ..color = const Color(0xFFFFFFFF).withValues(alpha: intensity * 0.22)
      ..strokeWidth = 0.6;
    for (double x = -size.height; x < size.width + size.height; x += 22) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x + size.height * 0.45, size.height),
        linePaint,
      );
    }
  }

  @override
  bool shouldRepaint(_LaserHologramPainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.intensity != intensity;
}

class _PerforatedEdgePainter extends CustomPainter {
  const _PerforatedEdgePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.75)
      ..strokeWidth = 1.2;
    double x = 4;
    while (x < size.width - 4) {
      canvas.drawLine(
        Offset(x, size.height - 1),
        Offset(math.min(x + 5, size.width - 4), size.height - 1),
        paint,
      );
      x += 9;
    }
  }

  @override
  bool shouldRepaint(_PerforatedEdgePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _HorizontalMiniBarcodePainter extends CustomPainter {
  const _HorizontalMiniBarcodePainter({required this.color});

  final Color color;

  static const List<double> _widths = <double>[
    2,
    1,
    3,
    1,
    1.5,
    2.5,
    1,
    2,
    1,
    3,
    1,
    2,
    1.5,
    1,
    2.5,
    1,
    2,
    1,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    double x = 0;
    for (var i = 0; i < _widths.length; i++) {
      final w = _widths[i];
      if (x + w > size.width) break;
      canvas.drawRect(Rect.fromLTWH(x, 0, w, size.height), paint);
      x += w + (i.isEven ? 1.8 : 1.2);
    }
  }

  @override
  bool shouldRepaint(_HorizontalMiniBarcodePainter oldDelegate) =>
      oldDelegate.color != color;
}
