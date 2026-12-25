import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';

import '../../../data/db/app_database.dart';
import '../../../data/db/models/db_enums.dart';
import '../../../data/db/models/media_meta.dart';

/// 元数据提供方
enum MetadataProviderType {
  bangumi('BGM'),
  tmdb('TMDB'),
  local('LOCAL'),
  douban('豆瓣'),
  bilibili('B站');

  const MetadataProviderType(this.badge);
  final String badge;
}

/// 来自 TMDB / Bangumi 的标准化影视元数据候选项
@immutable
class MetadataCandidate {
  const MetadataCandidate({
    required this.externalId,
    required this.provider,
    required this.title,
    required this.category,
    this.originalTitle = '',
    this.year = '',
    this.posterUrl,
    this.totalEpisodes = 0,
    this.overview = '',
    this.rating,
    this.isReleased = false,
    this.airWeekday,
    this.emblemId = 'star',
    this.externalUrl = '',
    this.episodeTitles = const <String>[],
    this.episodeDurationMin,
    this.totalRuntimeMin,
  });

  /// 符合 SPEC 4.1 的规范 ID，例如 `tmdb_tv_1234`、`tmdb_movie_567`、`bgm_400602`
  final String externalId;
  final MetadataProviderType provider;
  final String title;
  final String originalTitle;
  final String category;
  final String year;
  final String? posterUrl;
  final int totalEpisodes;
  final String overview;
  final double? rating;

  /// 豆瓣返回的完结/已上映标记
  final bool isReleased;
  final int? airWeekday;
  final String emblemId;

  /// 外部详情页地址（豆瓣条目页 / B 站视频页）
  final String externalUrl;

  /// 每集名称（按第 1..N 集顺序收录）
  final List<String> episodeTitles;

  /// 单集时长或电影片长（分钟）
  final int? episodeDurationMin;

  /// 全片总时长（分钟）
  final int? totalRuntimeMin;

  /// 转换为可直接写入 `media_items` 的 Drift Companion
  MediaItemsCompanion toMediaCompanion({
    MediaStatus status = MediaStatus.wishlist,
  }) {
    final resolvedEpisodes = totalEpisodes > 0
        ? totalEpisodes
        : episodeTitles.length;
    final epLabel = category == MediaCategories.movie
        ? '正片'
        : (resolvedEpisodes > 0
              ? (isReleased
                    ? '完结 · 全$resolvedEpisodes集'
                    : '连载中 · 共$resolvedEpisodes集')
              : '连载中');
    final meta = MediaMeta(
      year: year,
      emblemId: emblemId,
      tintColor: _tintForCategory(category),
      epLabel: epLabel,
      playbillTag: '$category · $epLabel',
      overview: overview,
      externalUrl: externalUrl,
      rating: rating,
      episodeTitles: episodeTitles,
      episodeDurationMin: episodeDurationMin,
      totalRuntimeMin: totalRuntimeMin,
    );
    return MediaItemsCompanion.insert(
      id: externalId,
      title: title,
      category: category,
      posterUrl: Value(posterUrl),
      status: Value(status.dbValue),
      totalEpisodes: Value(resolvedEpisodes),
      currentEpisode: Value(category == MediaCategories.movie ? 1 : 0),
      currentEpTitle: Value(
        episodeTitles.isNotEmpty
            ? episodeTitles.first
            : (originalTitle.isNotEmpty ? originalTitle : null),
      ),
      lastPositionSec: const Value(0),
      airWeekday: Value(airWeekday),
      metaJson: Value(meta.toJsonString()),
      updatedAt: DateTime.now().toUtc(),
    );
  }

  static Color _tintForCategory(String category) {
    switch (category) {
      case MediaCategories.animeJp:
        return const Color(0xFF2E5254);
      case MediaCategories.animeUs:
        return const Color(0xFF8A2320);
      case MediaCategories.dramaCn:
        return const Color(0xFF9B7438);
      case MediaCategories.movie:
        return const Color(0xFFA82820);
      default:
        return const Color(0xFF2E5254);
    }
  }
}

/// 外部站点热门短评（豆瓣 / B 站）
@immutable
class ExternalComment {
  const ExternalComment({
    required this.author,
    required this.content,
    this.rating,
    this.likes = 0,
    this.timeLabel = '',
  });

  final String author;
  final String content;
  final double? rating;
  final int likes;
  final String timeLabel;
}

/// 影库「猜你喜欢」推荐条目（支持本地高时长/高分回退与远端关联推荐）
@immutable
class LibraryRecommendation {
  const LibraryRecommendation({
    required this.title,
    required this.subtitle,
    required this.reasonLabel,
    this.localMedia,
    this.remoteCandidate,
  });

  final String title;
  final String subtitle;
  final String reasonLabel;
  final MediaItem? localMedia;
  final MetadataCandidate? remoteCandidate;
}
