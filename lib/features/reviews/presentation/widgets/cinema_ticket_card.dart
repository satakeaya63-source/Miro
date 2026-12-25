import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/reel_palette.dart';
import '../../../../core/widgets/reel_star.dart';
import '../../../../data/db/models/db_enums.dart';
import '../../providers/reviews_providers.dart';

/// 实体复古电影票根卡片（严格对齐 docs/prototype.html lines 1296–1356 & 2549–2605）
///
/// - 支持骨白纸质版（TicketStyle.light）与墨黑典藏版（TicketStyle.dark）
/// - 两侧半圆打孔缺口、虚线撕裂线、竖排条形码、竖排 REEL 代号、倾斜朱红邮戳印章
class CinemaTicketCard extends StatelessWidget {
  const CinemaTicketCard({
    super.key,
    required this.item,
    required this.onTap,
    required this.onToggleStyle,
  });

  final ReviewTicketItem item;
  final VoidCallback onTap;
  final VoidCallback onToggleStyle;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final style = TicketStyle.fromDb(item.review.ticketStyle);
    final isInk = style == TicketStyle.dark;

    // 严格对齐 prototype.html `.ticket.bone` 与 `.ticket.ink`
    final faceBg = isInk ? const Color(0xFF13191B) : const Color(0xFFF2EDE2);
    final inkColor = isInk ? const Color(0xFFEAE5DA) : const Color(0xFF13191B);
    final borderColor = isInk ? palette.bronze : const Color(0xFF13191B);
    final shadowColor = isInk ? palette.accent : palette.shadowHard;
    final (dateText, durText) = item.summaryParts;
    final ratingStars = item.review.rating.round().clamp(1, 5);

    return GestureDetector(
      key: Key('cinema-ticket-${item.review.reviewId}'),
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          // 票根主体外框与硬偏移阴影
          Container(
            constraints: const BoxConstraints(minHeight: 178),
            decoration: BoxDecoration(
              color: faceBg,
              border: Border.all(color: borderColor, width: 1.5),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: shadowColor,
                  offset: const Offset(4, 4),
                  blurRadius: 0,
                ),
              ],
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // 左侧 73% 主票面
                  Expanded(
                    flex: 73,
                    child: Stack(
                      children: <Widget>[
                        // 右上角倾斜朱红邮戳印章（-12°）
                        Positioned(
                          top: 12,
                          right: 8,
                          child: IgnorePointer(
                            child: Transform.rotate(
                              angle: -12 * math.pi / 180,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: palette.accent,
                                    width: 1.5,
                                  ),
                                ),
                                child: Text(
                                  '已映 · ARCHIVED',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 7.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.0,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: <Widget>[
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: inkColor.withValues(alpha: 0.85),
                                        width: 1,
                                      ),
                                    ),
                                    child: Text(
                                      'ARCHIVE · ${item.reelLetter}',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 9,
                                        color: inkColor.withValues(alpha: 0.85),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Padding(
                                    padding: const EdgeInsets.only(right: 82),
                                    child: Text(
                                      item.mediaTitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'serif',
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        color: inkColor,
                                        height: 1.2,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Row(
                                    children: List<Widget>.generate(5, (i) {
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          right: 3,
                                        ),
                                        child: ReelStar(
                                          size: 11,
                                          color: i < ratingStars
                                              ? palette.accent
                                              : const Color(0xFF969696)
                                                    .withValues(alpha: 0.3),
                                        ),
                                      );
                                    }),
                                  ),
                                ],
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      '“${item.review.content}”',
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.5,
                                        color: inkColor.withValues(alpha: 0.92),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '✦ 点击拆封镭射票',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 8.5,
                                        letterSpacing: 0.8,
                                        color: palette.accent.withValues(
                                          alpha: 0.9,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  _HorizontalDashedLine(
                                    color: inkColor.withValues(alpha: 0.55),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: <Widget>[
                                      Flexible(
                                        child: Text(
                                          'DATE $dateText',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontFamily: 'monospace',
                                            fontSize: 9,
                                            color: inkColor.withValues(
                                              alpha: 0.75,
                                            ),
                                            fontFeatures: const <FontFeature>[
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'TIME $durText',
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 9,
                                          color: inkColor.withValues(
                                            alpha: 0.75,
                                          ),
                                          fontFeatures: const <FontFeature>[
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 中间竖向撕裂虚线
                  SizedBox(
                    width: 2,
                    child: CustomPaint(
                      painter: _VerticalDashedPainter(
                        color: inkColor.withValues(alpha: 0.65),
                      ),
                    ),
                  ),

                  // 右侧 27% 副券（ADMIT ONE + 竖排条形码 + 竖排 REEL + 票面快速切换星标）
                  Expanded(
                    flex: 27,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 10,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            'ADMIT ONE',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 8,
                              letterSpacing: 1.0,
                              color: inkColor,
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              SizedBox(
                                width: 18,
                                height: 72,
                                child: CustomPaint(
                                  painter: _VerticalBarcodePainter(
                                    color: inkColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 5),
                              RotatedBox(
                                quarterTurns: 1,
                                child: Text(
                                  'REEL · ${item.reelLetter}',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: inkColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          GestureDetector(
                            key: Key(
                              'ticket-style-toggle-${item.review.reviewId}',
                            ),
                            onTap: onToggleStyle,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  ReelStar(size: 11, color: palette.accent),
                                  const SizedBox(width: 3),
                                  Text(
                                    isInk ? '墨黑' : '骨白',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 8.5,
                                      color: inkColor.withValues(alpha: 0.78),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 左侧半圆打孔缺口（.notch-l）
          Positioned(
            left: -9,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Center(
                child: _TicketNotch(
                  bgColor: palette.bg,
                  borderColor: borderColor,
                  isLeft: true,
                ),
              ),
            ),
          ),

          // 右侧半圆打孔缺口（.notch-r）
          Positioned(
            right: -9,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Center(
                child: _TicketNotch(
                  bgColor: palette.bg,
                  borderColor: borderColor,
                  isLeft: false,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TicketNotch extends StatelessWidget {
  const _TicketNotch({
    required this.bgColor,
    required this.borderColor,
    required this.isLeft,
  });

  final Color bgColor;
  final Color borderColor;
  final bool isLeft;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 18,
      height: 18,
      child: CustomPaint(
        painter: _TicketNotchPainter(
          bgColor: bgColor,
          borderColor: borderColor,
          isLeft: isLeft,
        ),
      ),
    );
  }
}

class _TicketNotchPainter extends CustomPainter {
  const _TicketNotchPainter({
    required this.bgColor,
    required this.borderColor,
    required this.isLeft,
  });

  final Color bgColor;
  final Color borderColor;
  final bool isLeft;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 0.75;
    canvas.drawCircle(center, radius, Paint()..color = bgColor);
    // 仅绘制朝向票面内侧的半圆缺口描边，外侧无缝融入背景
    final rect = Rect.fromCircle(center: center, radius: radius);
    final startAngle = isLeft ? -math.pi / 2 : math.pi / 2;
    canvas.drawArc(
      rect,
      startAngle,
      math.pi,
      false,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_TicketNotchPainter oldDelegate) =>
      oldDelegate.bgColor != bgColor ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.isLeft != isLeft;
}

class _VerticalDashedPainter extends CustomPainter {
  const _VerticalDashedPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    const dash = 4.0;
    const gap = 4.0;
    double y = 4;
    while (y < size.height - 4) {
      canvas.drawLine(
        Offset(size.width / 2, y),
        Offset(size.width / 2, math.min(y + dash, size.height - 4)),
        paint,
      );
      y += dash + gap;
    }
  }

  @override
  bool shouldRepaint(_VerticalDashedPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _HorizontalDashedLine extends StatelessWidget {
  const _HorizontalDashedLine({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 1,
      child: CustomPaint(painter: _HorizontalDashedPainter(color: color)),
    );
  }
}

class _HorizontalDashedPainter extends CustomPainter {
  const _HorizontalDashedPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    double x = 0;
    while (x < size.width) {
      canvas.drawLine(
        Offset(x, 0.5),
        Offset(math.min(x + 4, size.width), 0.5),
        paint,
      );
      x += 7;
    }
  }

  @override
  bool shouldRepaint(_HorizontalDashedPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 竖排条形码绘制（精确复用 docs/prototype.html buildBarcodeSvg 序列）
class _VerticalBarcodePainter extends CustomPainter {
  const _VerticalBarcodePainter({required this.color});

  final Color color;

  static const List<double> _bars = <double>[
    2,
    1,
    3,
    1,
    1,
    2,
    3,
    1,
    2,
    1,
    1,
    3,
    2,
    1,
    2,
    2,
    1,
    3,
    1,
    2,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    double y = 0;
    for (var i = 0; i < _bars.length; i++) {
      final h = _bars[i];
      if (y + h > size.height) break;
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, h), paint);
      y += h + (i.isEven ? 2.0 : 1.5);
    }
  }

  @override
  bool shouldRepaint(_VerticalBarcodePainter oldDelegate) =>
      oldDelegate.color != color;
}
