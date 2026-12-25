import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/reel_emblems.dart';
import '../../../../core/theme/reel_palette.dart';
import '../../../../core/widgets/reel_star.dart';
import '../../../../data/db/app_database.dart';
import '../../../../data/db/models/media_meta.dart';

/// 首页胶卷下方剧目控制台：
/// - 30° / 45° / 60° 工业量角标尺线
/// - 当前聚焦作品（片名前置徽标、集数与单集名、游标卡尺进度条、ACTION 印章按钮）
/// - 剧院待看剧目单（严禁出现任何 01/02/03 序号，右下配微几何提灯装饰）
class HomeLowerStage extends StatelessWidget {
  const HomeLowerStage({
    super.key,
    required this.activeItem,
    required this.playbillItems,
    required this.globalEmblemId,
    required this.isWide,
    required this.onLaunchMedia,
    required this.onOpenLibrary,
  });

  final MediaItem activeItem;
  final List<MediaItem> playbillItems;
  final String? globalEmblemId;
  final bool isWide;
  final ValueChanged<MediaItem> onLaunchMedia;
  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final padding = isWide
        ? const EdgeInsets.fromLTRB(28, 8, 28, 20)
        : const EdgeInsets.fromLTRB(18, 12, 18, 22);

    final hero = _ProgramHero(
      item: activeItem,
      globalEmblemId: globalEmblemId,
      onLaunch: () => onLaunchMedia(activeItem),
    );

    final schedule = _TheaterPlaybill(
      items: playbillItems,
      globalEmblemId: globalEmblemId,
      onLaunchMedia: onLaunchMedia,
      onOpenLibrary: onOpenLibrary,
    );

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const _IndustrialRulerBar(),
          const SizedBox(height: 14),
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(flex: 105, child: hero),
                const SizedBox(width: 28),
                Expanded(flex: 100, child: schedule),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[hero, const SizedBox(height: 18), schedule],
            ),
        ],
      ),
    );
  }
}

class _IndustrialRulerBar extends StatelessWidget {
  const _IndustrialRulerBar();

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final labelStyle = TextStyle(
      fontFamily: 'monospace',
      fontSize: 9,
      letterSpacing: 1.3,
      color: palette.bronze,
    );

    return Container(
      padding: const EdgeInsets.only(bottom: 5),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.line, width: 1)),
      ),
      child: Row(
        children: <Widget>[
          ReelStar(size: 9, color: palette.accent),
          const SizedBox(width: 8),
          Text('30°', style: labelStyle),
          const SizedBox(width: 8),
          Expanded(
            child: CustomPaint(
              size: const Size(double.infinity, 8),
              painter: _RulerTicksPainter(
                color: palette.text.withValues(alpha: 0.36),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text('45° · PROGRAM', style: labelStyle),
          const SizedBox(width: 8),
          Text('60°', style: labelStyle),
        ],
      ),
    );
  }
}

class _RulerTicksPainter extends CustomPainter {
  const _RulerTicksPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0;

    for (double x = 0; x <= size.width; x += 7.0) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_RulerTicksPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _ProgramHero extends StatelessWidget {
  const _ProgramHero({
    required this.item,
    required this.globalEmblemId,
    required this.onLaunch,
  });

  final MediaItem item;
  final String? globalEmblemId;
  final VoidCallback onLaunch;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final meta = MediaMeta.parse(item.metaJson);
    final epBadge = meta.resolveEpisodeBadge(item.currentEpisode);
    final pct = meta.resolveProgressPct(
      currentEpisode: item.currentEpisode,
      totalEpisodes: item.totalEpisodes,
    );
    final emblem = ReelEmblems.resolveForMedia(
      mediaId: item.id,
      preferredEmblemId: meta.emblemId,
      globalEmblemId: globalEmblemId,
    );

    final catStamp = meta.year.isNotEmpty
        ? '${meta.year} · ${item.category}'
        : item.category;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            ReelIndexBox(text: epBadge, accent: true),
            ReelIndexBox(text: catStamp),
            if (item.currentEpTitle != null &&
                item.currentEpTitle!.trim().isNotEmpty)
              Text(
                item.currentEpTitle!,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: palette.textMuted,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            SvgPicture.string(
              emblem.buildSvg(palette.accent),
              width: 20,
              height: 20,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                item.title,
                key: const Key('home-active-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                  height: 1.15,
                  color: palette.text,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _VernierProgressBar(percent: pct),
        const SizedBox(height: 12),
        _ActionStampButton(onTap: onLaunch),
      ],
    );
  }
}

class _VernierProgressBar extends StatelessWidget {
  const _VernierProgressBar({required this.percent});

  final int percent;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final ratio = (percent.clamp(0, 100)) / 100.0;

    return Row(
      children: <Widget>[
        Expanded(
          child: SizedBox(
            height: 14,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final trackWidth = constraints.maxWidth;
                final fillWidth = trackWidth * ratio;
                final needleLeft = (fillWidth - 3).clamp(0.0, trackWidth - 6);

                return Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 2,
                      height: 12,
                      child: CustomPaint(
                        painter: _VernierTrackPainter(
                          borderColor: palette.borderStrong,
                          tickColor: palette.text.withValues(alpha: 0.72),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      bottom: 2,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeOut,
                        width: fillWidth,
                        height: 5,
                        color: palette.accent,
                      ),
                    ),
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOut,
                      left: needleLeft,
                      bottom: 0,
                      child: Container(
                        width: 6,
                        height: 12,
                        color: palette.text,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          '$percent%',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: palette.text,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _VernierTrackPainter extends CustomPainter {
  const _VernierTrackPainter({
    required this.borderColor,
    required this.tickColor,
  });

  final Color borderColor;
  final Color tickColor;

  @override
  void paint(Canvas canvas, Size size) {
    final tickPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 1.0;

    for (double x = 0; x <= size.width; x += 6.0) {
      canvas.drawLine(
        Offset(x, size.height - 5),
        Offset(x, size.height),
        tickPaint,
      );
    }

    final basePaint = Paint()
      ..color = borderColor
      ..strokeWidth = 1.5;
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, size.height),
      basePaint,
    );
  }

  @override
  bool shouldRepaint(_VernierTrackPainter oldDelegate) =>
      oldDelegate.borderColor != borderColor ||
      oldDelegate.tickColor != tickColor;
}

class _ActionStampButton extends StatefulWidget {
  const _ActionStampButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_ActionStampButton> createState() => _ActionStampButtonState();
}

class _ActionStampButtonState extends State<_ActionStampButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final offset = _pressed ? const Offset(2, 2) : Offset.zero;
    final shadowOffset = _pressed ? const Offset(2, 2) : const Offset(4, 4);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 290),
      child: GestureDetector(
        key: const Key('home-action-button'),
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) {
          setState(() => _pressed = false);
          widget.onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          transform: Matrix4.translationValues(offset.dx, offset.dy, 0),
          decoration: BoxDecoration(
            color: palette.accent,
            border: Border.all(color: palette.borderStrong, width: 1.5),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.shadowHard,
                offset: shadowOffset,
                blurRadius: 0,
              ),
            ],
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Container(
                  width: 18,
                  decoration: BoxDecoration(
                    border: Border(
                      right: BorderSide(
                        color: palette.borderStrong,
                        width: 1.5,
                      ),
                    ),
                  ),
                  child: const CustomPaint(painter: _ClapperStripePainter()),
                ),
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        ReelStar(size: 11, color: Color(0xFFEAE5DA)),
                        SizedBox(width: 8),
                        Text(
                          'ACTION · 继续播放',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.8,
                            color: Color(0xFFEAE5DA),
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
      ),
    );
  }
}

class _ClapperStripePainter extends CustomPainter {
  const _ClapperStripePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF111618),
    );

    final stripePaint = Paint()
      ..color = const Color(0xFFEAE5DA)
      ..strokeWidth = 4.0;

    for (double y = -size.width; y < size.height + size.width; y += 11.0) {
      canvas.drawLine(
        Offset(-4, y),
        Offset(size.width + 4, y + size.width + 8),
        stripePaint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ClapperStripePainter oldDelegate) => false;
}

class _TheaterPlaybill extends StatelessWidget {
  const _TheaterPlaybill({
    required this.items,
    required this.globalEmblemId,
    required this.onLaunchMedia,
    required this.onOpenLibrary,
  });

  final List<MediaItem> items;
  final String? globalEmblemId;
  final ValueChanged<MediaItem> onLaunchMedia;
  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;

    return Container(
      padding: const EdgeInsets.only(top: 9),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.line, width: 1)),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          // 右下微几何提灯装饰
          Positioned(
            right: -8,
            bottom: -8,
            child: IgnorePointer(
              child: Opacity(
                opacity: 0.22,
                child: SvgPicture.string(
                  _lanternCornerSvg(palette),
                  width: 64,
                  height: 64,
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'PLAYBILL · 剧院待看剧目',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      letterSpacing: 1.4,
                      color: palette.bronze,
                    ),
                  ),
                  GestureDetector(
                    key: const Key('playbill-open-library'),
                    onTap: onOpenLibrary,
                    child: Text(
                      '全部影库 →',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: palette.accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (var i = 0; i < items.length; i++)
                _PlaybillRow(
                  item: items[i],
                  globalEmblemId: globalEmblemId,
                  showBottomDivider: i != items.length - 1,
                  onTap: () => onLaunchMedia(items[i]),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _lanternCornerSvg(ReelPalette p) {
    final text = _hex(p.text);
    final accent = _hex(p.accent);
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 80 80" fill="none">'
        '<circle cx="56" cy="56" r="32" stroke="$text" stroke-width="0.9" stroke-dasharray="3 4"/>'
        '<circle cx="56" cy="56" r="18" stroke="$accent" stroke-width="1" stroke-dasharray="1.5 4"/>'
        '<path d="M56 46 L60 56 L56 66 L52 56 Z" stroke="$text" stroke-width="1.2"/>'
        '</svg>';
  }

  static String _hex(Color c) {
    final r = (c.r * 255).round().toRadixString(16).padLeft(2, '0');
    final g = (c.g * 255).round().toRadixString(16).padLeft(2, '0');
    final b = (c.b * 255).round().toRadixString(16).padLeft(2, '0');
    return '#$r$g$b';
  }
}

class _PlaybillRow extends StatelessWidget {
  const _PlaybillRow({
    required this.item,
    required this.globalEmblemId,
    required this.showBottomDivider,
    required this.onTap,
  });

  final MediaItem item;
  final String? globalEmblemId;
  final bool showBottomDivider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.reelPalette;
    final meta = MediaMeta.parse(item.metaJson);
    final emblem = ReelEmblems.resolveForMedia(
      mediaId: item.id,
      preferredEmblemId: meta.emblemId,
      globalEmblemId: globalEmblemId,
    );
    final tag =
        meta.playbillTag ??
        '${item.category} · ${meta.resolveEpisodeBadge(item.currentEpisode)}';

    return InkWell(
      onTap: onTap,
      hoverColor: palette.accent.withValues(alpha: 0.08),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          border: showBottomDivider
              ? Border(bottom: BorderSide(color: palette.line, width: 1))
              : null,
        ),
        child: Row(
          children: <Widget>[
            SvgPicture.string(
              emblem.buildSvg(palette.accent),
              width: 16,
              height: 16,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.text,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              tag,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                color: palette.textMuted,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '▶',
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
    );
  }
}
