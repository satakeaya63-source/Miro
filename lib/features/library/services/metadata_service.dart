import 'dart:convert';

import 'package:dio/dio.dart';

import '../../../core/constants/reel_emblems.dart';
import '../../../data/db/app_database.dart';
import '../../../data/db/models/db_enums.dart';
import '../../../data/db/models/media_meta.dart';
import 'metadata_models.dart';
import 'metadata_preferences.dart';

/// TMDB + Bangumi 元数据双轨检索与关联推荐服务
///
/// - Bangumi API v0 无需强制 Key 即可检索日漫与番剧（可选附加 Bearer Token）；
/// - TMDB API v3 在用户配置 API Key 或 Bearer Read Access Token 后自动启用；
/// - 并发检索双方并在网络不可用时优雅降级，不影响本地影库体验。
class MetadataService {
  MetadataService({Dio? dio, this.tmdbApiKey = '', this.bangumiToken = ''})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 8),
              headers: const <String, Object>{
                'User-Agent':
                    'ReelLog/1.0 (https://github.com/satakeaya63-source/Miro)',
                'Accept': 'application/json',
              },
            ),
          );

  static const String tmdbImageBase = 'https://image.tmdb.org/t/p/w500';
  static const String bangumiBaseUrl = 'https://api.bgm.tv';
  static const String tmdbBaseUrl = 'https://api.themoviedb.org/3';

  final Dio _dio;
  final String tmdbApiKey;
  final String bangumiToken;

  bool get hasTmdbKey => tmdbApiKey.trim().isNotEmpty;

  /// 并发搜索 Bangumi 与 TMDB，按相关度合并去重
  Future<List<MetadataCandidate>> search(
    String query, {
    String? categoryFilter,
    int limit = 12,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <MetadataCandidate>[];

    final tasks = <Future<List<MetadataCandidate>>>[
      searchBangumi(trimmed, limit: limit),
      if (hasTmdbKey) searchTmdb(trimmed, limit: limit),
    ];

    final settled = await Future.wait(
      tasks.map((task) => task.catchError((_) => const <MetadataCandidate>[])),
    );

    final merged = <MetadataCandidate>[];
    final seenTitles = <String>{};
    for (final batch in settled) {
      for (final item in batch) {
        if (categoryFilter != null &&
            categoryFilter.isNotEmpty &&
            categoryFilter != '全部' &&
            item.category != categoryFilter) {
          continue;
        }
        final normKey = '${item.title.toLowerCase()}_${item.year}';
        if (seenTitles.add(normKey)) {
          merged.add(item);
        }
      }
    }
    return merged.take(limit).toList(growable: false);
  }

  /// Bangumi API v0 检索（日漫 / 三次元剧集）
  Future<List<MetadataCandidate>> searchBangumi(
    String query, {
    int limit = 10,
  }) async {
    final headers = <String, Object>{
      'User-Agent': 'ReelLog/1.0 (https://github.com/satakeaya63-source/Miro)',
      if (bangumiToken.trim().isNotEmpty)
        'Authorization': 'Bearer ${bangumiToken.trim()}',
    };

    final response = await _dio.post<dynamic>(
      '$bangumiBaseUrl/v0/search/subjects',
      queryParameters: <String, Object>{'limit': limit, 'offset': 0},
      data: <String, Object>{
        'keyword': query,
        'filter': <String, Object>{
          // 2 = 动画, 6 = 三次元剧集
          'type': <int>[2, 6],
        },
      },
      options: Options(headers: headers),
    );

    final data = response.data;
    if (data is! Map<String, dynamic>) return const <MetadataCandidate>[];
    final rawList = data['data'];
    if (rawList is! List) return const <MetadataCandidate>[];

    final results = <MetadataCandidate>[];
    for (final raw in rawList) {
      if (raw is! Map<String, dynamic>) continue;
      final id = raw['id'];
      if (id == null) continue;
      final nameCn = (raw['name_cn'] as String?)?.trim() ?? '';
      final name = (raw['name'] as String?)?.trim() ?? '';
      final title = nameCn.isNotEmpty ? nameCn : name;
      if (title.isEmpty) continue;

      final typeCode = (raw['type'] as num?)?.toInt() ?? 2;
      final dateStr = (raw['date'] as String?) ?? '';
      final year = dateStr.length >= 4 ? dateStr.substring(0, 4) : '';
      final eps =
          (raw['eps'] as num?)?.toInt() ??
          (raw['total_episodes'] as num?)?.toInt() ??
          0;
      final images = raw['images'];
      String? poster;
      if (images is Map<String, dynamic>) {
        poster =
            (images['large'] as String?) ??
            (images['common'] as String?) ??
            (images['medium'] as String?);
      }
      double? score;
      final ratingMap = raw['rating'];
      if (ratingMap is Map<String, dynamic>) {
        score = (ratingMap['score'] as num?)?.toDouble();
      }

      results.add(
        MetadataCandidate(
          externalId: 'bgm_$id',
          provider: MetadataProviderType.bangumi,
          title: title,
          originalTitle: name,
          category: typeCode == 2
              ? MediaCategories.animeJp
              : MediaCategories.dramaCn,
          year: year,
          posterUrl: poster,
          totalEpisodes: eps,
          overview: (raw['summary'] as String?)?.trim() ?? '',
          rating: score,
          emblemId: ReelEmblems.forSeed(title).id,
        ),
      );
    }
    return results;
  }

  /// TMDB API v3 多媒体检索（电影 / 剧集 / 美漫 / 国产剧）
  Future<List<MetadataCandidate>> searchTmdb(
    String query, {
    int limit = 10,
  }) async {
    final key = tmdbApiKey.trim();
    if (key.isEmpty) return const <MetadataCandidate>[];

    final isBearer = key.length > 40 || key.contains('.');
    final queryParams = <String, Object>{
      'query': query,
      'language': 'zh-CN',
      'include_adult': false,
      if (!isBearer) 'api_key': key,
    };
    final headers = <String, Object>{
      if (isBearer) 'Authorization': 'Bearer $key',
    };

    final response = await _dio.get<dynamic>(
      '$tmdbBaseUrl/search/multi',
      queryParameters: queryParams,
      options: Options(headers: headers),
    );

    final data = response.data;
    if (data is! Map<String, dynamic>) return const <MetadataCandidate>[];
    final rawList = data['results'];
    if (rawList is! List) return const <MetadataCandidate>[];

    final results = <MetadataCandidate>[];
    for (final raw in rawList) {
      if (raw is! Map<String, dynamic>) continue;
      final mediaType = (raw['media_type'] as String?) ?? '';
      if (mediaType != 'tv' && mediaType != 'movie') continue;
      final id = raw['id'];
      if (id == null) continue;

      final title = ((raw['title'] ?? raw['name']) as String?)?.trim() ?? '';
      if (title.isEmpty) continue;
      final origTitle =
          ((raw['original_title'] ?? raw['original_name']) as String?)
              ?.trim() ??
          '';
      final dateStr =
          ((raw['release_date'] ?? raw['first_air_date']) as String?) ?? '';
      final year = dateStr.length >= 4 ? dateStr.substring(0, 4) : '';
      final posterPath = raw['poster_path'] as String?;
      final posterUrl = (posterPath != null && posterPath.isNotEmpty)
          ? '$tmdbImageBase$posterPath'
          : null;
      final score = (raw['vote_average'] as num?)?.toDouble();
      final genreIds = (raw['genre_ids'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<num>()
          .map((e) => e.toInt())
          .toSet();
      final originCountries =
          (raw['origin_country'] as List<dynamic>? ?? const <dynamic>[])
              .whereType<String>()
              .toSet();
      final origLang = (raw['original_language'] as String?) ?? '';

      final category = _classifyTmdbCategory(
        mediaType: mediaType,
        genreIds: genreIds,
        originCountries: originCountries,
        origLang: origLang,
      );

      results.add(
        MetadataCandidate(
          externalId: 'tmdb_${mediaType}_$id',
          provider: MetadataProviderType.tmdb,
          title: title,
          originalTitle: origTitle,
          category: category,
          year: year,
          posterUrl: posterUrl,
          totalEpisodes: mediaType == 'movie' ? 1 : 0,
          overview: (raw['overview'] as String?)?.trim() ?? '',
          rating: score,
          emblemId: ReelEmblems.forSeed(title).id,
        ),
      );
      if (results.length >= limit) break;
    }
    return results;
  }

  static const String _mobileUa =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.0.0 Mobile Safari/537.36';
  static const String _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String _biliCookie =
      'buvid3=3F4A1B2C-9D8E-4F7A-B6C5-D4E3F2A1B0C9infoc';

  static Map<String, dynamic>? _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {}
    }
    return null;
  }

  static String _stripHtml(String raw) {
    return raw
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();
  }

  static double? _numToDouble(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }

  /// 豆瓣移动端搜索（无需 API Key）
  Future<List<MetadataCandidate>> searchDouban(
    String query, {
    int limit = 8,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <MetadataCandidate>[];
    final response = await _dio.get<dynamic>(
      'https://m.douban.com/rexxar/api/v2/search',
      queryParameters: <String, Object>{'q': trimmed, 'scope': 'movies'},
      options: Options(
        headers: <String, Object>{
          'User-Agent': _mobileUa,
          'Referer': 'https://m.douban.com/search/',
        },
      ),
    );
    final data = _asMap(response.data);
    final subjects = _asMap(data?['subjects']);
    final rawList = subjects?['items'];
    if (rawList is! List) return const <MetadataCandidate>[];
    final results = <MetadataCandidate>[];
    for (final raw in rawList) {
      final item = _asMap(raw);
      if (item == null) continue;
      final target = _asMap(item['target']) ?? item;
      final id = (target['id'] ?? item['target_id'])?.toString() ?? '';
      final title = (target['title'] as String?)?.trim() ?? '';
      if (id.isEmpty || title.isEmpty) continue;
      final uri = (target['uri'] as String?) ?? '';
      final isMovie = uri.contains('/movie/');
      final pubdate = (target['pubdate'] as String?) ?? '';
      final year = (target['year'] as String?)?.trim().isNotEmpty == true
          ? (target['year'] as String).trim()
          : (pubdate.length >= 4 ? pubdate.substring(0, 4) : '');
      final cover = (target['cover_url'] as String?)?.trim();
      final pic = _asMap(target['pic']);
      final poster = cover?.isNotEmpty == true
          ? cover
          : (pic?['normal'] as String?) ?? (pic?['large'] as String?);
      double? rating;
      final ratingMap = _asMap(target['rating']);
      if (ratingMap != null) rating = _numToDouble(ratingMap['value']);
      final cardSub = (target['card_subtitle'] as String?) ?? '';
      final category = isMovie
          ? MediaCategories.movie
          : (cardSub.contains('动画') || uri.contains('/anime/')
                ? MediaCategories.animeJp
                : MediaCategories.dramaCn);
      results.add(
        MetadataCandidate(
          externalId: 'douban_$id',
          provider: MetadataProviderType.douban,
          title: title,
          category: category,
          year: year,
          posterUrl: poster,
          totalEpisodes: isMovie ? 1 : 0,
          overview: (target['abstract'] as String?)?.trim() ?? '',
          rating: rating,
          emblemId: ReelEmblems.forSeed(title).id,
          externalUrl: 'https://movie.douban.com/subject/$id/',
        ),
      );
      if (results.length >= limit) break;
    }
    return results;
  }

  static int? _parseDurationMinutes(dynamic raw) {
    if (raw is num && raw > 0) return raw.round();
    if (raw is List && raw.isNotEmpty) {
      for (final item in raw) {
        final parsed = _parseDurationMinutes(item);
        if (parsed != null && parsed > 0) return parsed;
      }
      return null;
    }
    if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty) return null;
      // HH:MM:SS or MM:SS
      final hms = RegExp(r'^(\d+):(\d{2})(?::(\d{2}))?$').firstMatch(s);
      if (hms != null) {
        final a = int.parse(hms.group(1)!);
        final b = int.parse(hms.group(2)!);
        final c = hms.group(3) != null ? int.parse(hms.group(3)!) : null;
        if (c != null) return a * 60 + b;
        return a;
      }
      final minMatch = RegExp(r'(\d+)\s*(?:分钟|分|min|m\b)', caseSensitive: false)
          .firstMatch(s);
      if (minMatch != null) return int.tryParse(minMatch.group(1)!);
      final bare = int.tryParse(s);
      if (bare != null && bare > 0) return bare;
    }
    return null;
  }

  /// 统一详情补全：同时补全简介、海报、真实时长与每集名称
  Future<MetadataCandidate> fetchDetailWithEpisodes(
    MetadataCandidate candidate,
  ) async {
    return switch (candidate.provider) {
      MetadataProviderType.douban => await fetchDoubanDetail(candidate),
      MetadataProviderType.bangumi => await fetchBangumiDetail(candidate),
      MetadataProviderType.tmdb => await fetchTmdbDetail(candidate),
      MetadataProviderType.bilibili => await fetchBilibiliDetail(candidate),
      MetadataProviderType.local => candidate,
    };
  }

  /// 补全 Bangumi 条目详情 + 每集名称与真实时长（/v0/episodes）
  Future<MetadataCandidate> fetchBangumiDetail(
    MetadataCandidate candidate,
  ) async {
    final id = candidate.externalId.replaceFirst('bgm_', '');
    if (id.isEmpty) return candidate;
    final headers = <String, Object>{
      'User-Agent': 'ReelLog/1.0 (https://github.com/satakeaya63-source/Miro)',
      if (bangumiToken.trim().isNotEmpty)
        'Authorization': 'Bearer ${bangumiToken.trim()}',
    };

    var title = candidate.title;
    var overview = candidate.overview;
    var totalEps = candidate.totalEpisodes;
    var poster = candidate.posterUrl;
    var rating = candidate.rating;

    try {
      final subRes = await _dio.get<dynamic>(
        '$bangumiBaseUrl/v0/subjects/$id',
        options: Options(headers: headers),
      );
      final sub = _asMap(subRes.data);
      if (sub != null) {
        final cn = (sub['name_cn'] as String?)?.trim() ?? '';
        final orig = (sub['name'] as String?)?.trim() ?? '';
        if (cn.isNotEmpty) {
          title = cn;
        } else if (orig.isNotEmpty) {
          title = orig;
        }
        final sum = (sub['summary'] as String?)?.trim() ?? '';
        if (sum.isNotEmpty) overview = sum;
        final eps =
            (sub['eps'] as num?)?.toInt() ??
            (sub['total_episodes'] as num?)?.toInt() ??
            0;
        if (eps > 0) totalEps = eps;
        final imgs = _asMap(sub['images']);
        poster =
            (imgs?['large'] as String?) ??
            (imgs?['common'] as String?) ??
            poster;
        final rMap = _asMap(sub['rating']);
        if (rMap != null) rating = _numToDouble(rMap['score']) ?? rating;
      }
    } catch (_) {}

    final epTitles = <String>[];
    final epDurations = <int>[];
    try {
      var offset = 0;
      const limit = 100;
      for (var page = 0; page < 5; page++) {
        final epRes = await _dio.get<dynamic>(
          '$bangumiBaseUrl/v0/episodes',
          queryParameters: <String, Object>{
            'subject_id': id,
            'type': 0,
            'limit': limit,
            'offset': offset,
          },
          options: Options(headers: headers),
        );
        final payload = _asMap(epRes.data);
        final list = payload?['data'];
        if (list is! List || list.isEmpty) break;
        for (final raw in list) {
          final m = _asMap(raw);
          if (m == null) continue;
          final cn = (m['name_cn'] as String?)?.trim() ?? '';
          final orig = (m['name'] as String?)?.trim() ?? '';
          epTitles.add(cn.isNotEmpty ? cn : orig);
          final durSec = (m['duration_seconds'] as num?)?.toInt();
          if (durSec != null && durSec > 0) {
            epDurations.add((durSec / 60).round().clamp(1, 600));
          } else {
            final parsedMin = _parseDurationMinutes(m['duration']);
            if (parsedMin != null && parsedMin > 0) epDurations.add(parsedMin);
          }
        }
        final total = (payload?['total'] as num?)?.toInt() ?? list.length;
        offset += list.length;
        if (offset >= total || list.length < limit) break;
      }
    } catch (_) {}

    final finalTotalEps = totalEps > 0 ? totalEps : epTitles.length;
    final avgDur = epDurations.isNotEmpty
        ? (epDurations.reduce((a, b) => a + b) / epDurations.length).round()
        : null;
    final totalMin = epDurations.length >= finalTotalEps && epDurations.isNotEmpty
        ? epDurations.reduce((a, b) => a + b)
        : (avgDur != null && finalTotalEps > 0 ? avgDur * finalTotalEps : null);

    return MetadataCandidate(
      externalId: candidate.externalId,
      provider: MetadataProviderType.bangumi,
      title: title,
      originalTitle: candidate.originalTitle,
      category: candidate.category,
      year: candidate.year,
      posterUrl: poster,
      totalEpisodes: finalTotalEps,
      overview: overview,
      rating: rating,
      isReleased: candidate.isReleased,
      airWeekday: candidate.airWeekday,
      emblemId: ReelEmblems.forSeed(title).id,
      externalUrl: candidate.externalUrl.isNotEmpty
          ? candidate.externalUrl
          : 'https://bgm.tv/subject/$id',
      episodeTitles: epTitles,
      episodeDurationMin: avgDur,
      totalRuntimeMin: totalMin,
    );
  }

  /// 补全 TMDB 详情（含电影真实片长 / 剧集各季每集名称与时长）
  Future<MetadataCandidate> fetchTmdbDetail(
    MetadataCandidate candidate,
  ) async {
    final key = tmdbApiKey.trim();
    if (key.isEmpty) return candidate;
    final parts = candidate.externalId.split('_');
    if (parts.length != 3) return candidate;
    final mediaType = parts[1];
    final tmdbId = parts[2];
    final isBearer = key.length > 40 || key.contains('.');
    final headers = <String, Object>{
      if (isBearer) 'Authorization': 'Bearer $key',
    };
    final baseQuery = <String, Object>{
      'language': 'zh-CN',
      if (!isBearer) 'api_key': key,
    };

    try {
      final res = await _dio.get<dynamic>(
        '$tmdbBaseUrl/$mediaType/$tmdbId',
        queryParameters: baseQuery,
        options: Options(headers: headers),
      );
      final data = _asMap(res.data);
      if (data == null) return candidate;

      if (mediaType == 'movie') {
        final runtime = (data['runtime'] as num?)?.toInt();
        return MetadataCandidate(
          externalId: candidate.externalId,
          provider: MetadataProviderType.tmdb,
          title: ((data['title'] as String?)?.trim().isNotEmpty == true)
              ? (data['title'] as String).trim()
              : candidate.title,
          originalTitle: candidate.originalTitle,
          category: candidate.category,
          year: candidate.year,
          posterUrl: candidate.posterUrl,
          totalEpisodes: 1,
          overview: ((data['overview'] as String?)?.trim().isNotEmpty == true)
              ? (data['overview'] as String).trim()
              : candidate.overview,
          rating: _numToDouble(data['vote_average']) ?? candidate.rating,
          isReleased: true,
          emblemId: candidate.emblemId,
          externalUrl: 'https://www.themoviedb.org/movie/$tmdbId',
          episodeDurationMin: runtime,
          totalRuntimeMin: runtime,
        );
      }

      // TV: 拉取各季每集名称与单集时长
      final totalEps =
          (data['number_of_episodes'] as num?)?.toInt() ??
          candidate.totalEpisodes;
      final epRunTimes = (data['episode_run_time'] as List?)
          ?.whereType<num>()
          .map((e) => e.toInt())
          .where((e) => e > 0)
          .toList();
      final fallbackEpMin = epRunTimes != null && epRunTimes.isNotEmpty
          ? epRunTimes.first
          : null;

      final seasons = (data['seasons'] as List?)
          ?.map(_asMap)
          .whereType<Map<String, dynamic>>()
          .where((s) => ((s['season_number'] as num?)?.toInt() ?? 0) > 0)
          .take(8)
          .toList(growable: false);

      final epTitles = <String>[];
      final epMinutes = <int>[];
      if (seasons != null && seasons.isNotEmpty) {
        for (final season in seasons) {
          final sNum = (season['season_number'] as num).toInt();
          try {
            final sRes = await _dio.get<dynamic>(
              '$tmdbBaseUrl/tv/$tmdbId/season/$sNum',
              queryParameters: baseQuery,
              options: Options(headers: headers),
            );
            final sData = _asMap(sRes.data);
            final eps = sData?['episodes'];
            if (eps is List) {
              for (final rawEp in eps) {
                final epMap = _asMap(rawEp);
                if (epMap == null) continue;
                epTitles.add((epMap['name'] as String?)?.trim() ?? '');
                final rt = (epMap['runtime'] as num?)?.toInt();
                if (rt != null && rt > 0) epMinutes.add(rt);
              }
            }
          } catch (_) {}
        }
      }

      final resolvedEps = totalEps > 0 ? totalEps : epTitles.length;
      final avgMin = epMinutes.isNotEmpty
          ? (epMinutes.reduce((a, b) => a + b) / epMinutes.length).round()
          : fallbackEpMin;
      final totalMin = epMinutes.length >= resolvedEps && epMinutes.isNotEmpty
          ? epMinutes.reduce((a, b) => a + b)
          : (avgMin != null && resolvedEps > 0 ? avgMin * resolvedEps : null);

      return MetadataCandidate(
        externalId: candidate.externalId,
        provider: MetadataProviderType.tmdb,
        title: ((data['name'] as String?)?.trim().isNotEmpty == true)
            ? (data['name'] as String).trim()
            : candidate.title,
        originalTitle: candidate.originalTitle,
        category: candidate.category,
        year: candidate.year,
        posterUrl: candidate.posterUrl,
        totalEpisodes: resolvedEps,
        overview: ((data['overview'] as String?)?.trim().isNotEmpty == true)
            ? (data['overview'] as String).trim()
            : candidate.overview,
        rating: _numToDouble(data['vote_average']) ?? candidate.rating,
        isReleased: (data['status'] as String?) == 'Ended',
        emblemId: candidate.emblemId,
        externalUrl: 'https://www.themoviedb.org/tv/$tmdbId',
        episodeTitles: epTitles,
        episodeDurationMin: avgMin,
        totalRuntimeMin: totalMin,
      );
    } catch (_) {
      return candidate;
    }
  }

  /// 跨源补充每集名称（当豆瓣等站点未直接返回分集名时，自动尝试从 Bangumi / TMDB 匹配收录）
  Future<({List<String> titles, int? epMin, int? totalMin})>
  _crossFetchEpisodeTitles(String title, String category) async {
    try {
      final bgmHits = await searchBangumi(title, limit: 3);
      if (bgmHits.isNotEmpty) {
        final exact = bgmHits.firstWhere(
          (e) => e.title.trim() == title.trim(),
          orElse: () => bgmHits.first,
        );
        final detail = await fetchBangumiDetail(exact);
        if (detail.episodeTitles.isNotEmpty) {
          return (
            titles: detail.episodeTitles,
            epMin: detail.episodeDurationMin,
            totalMin: detail.totalRuntimeMin,
          );
        }
      }
    } catch (_) {}

    if (hasTmdbKey) {
      try {
        final tmdbHits = await searchTmdb(title, limit: 3);
        final tvHit = tmdbHits
            .where((e) => e.externalId.startsWith('tmdb_tv_'))
            .firstOrNull;
        if (tvHit != null) {
          final detail = await fetchTmdbDetail(tvHit);
          if (detail.episodeTitles.isNotEmpty) {
            return (
              titles: detail.episodeTitles,
              epMin: detail.episodeDurationMin,
              totalMin: detail.totalRuntimeMin,
            );
          }
        }
      } catch (_) {}
    }

    return (titles: const <String>[], epMin: null, totalMin: null);
  }

  /// 补全豆瓣条目详情（简介、海报、集数、评分、真实时长 + 自动跨源收录每集名称）
  Future<MetadataCandidate> fetchDoubanDetail(
    MetadataCandidate candidate,
  ) async {
    final id = candidate.externalId.replaceFirst('douban_', '');
    final order = candidate.category == MediaCategories.movie
        ? const <String>['movie', 'tv']
        : const <String>['tv', 'movie'];
    for (final kind in order) {
      try {
        final response = await _dio.get<dynamic>(
          'https://m.douban.com/rexxar/api/v2/$kind/$id',
          options: Options(
            headers: <String, Object>{
              'User-Agent': _mobileUa,
              'Referer': 'https://m.douban.com/',
            },
          ),
        );
        final data = _asMap(response.data);
        if (data == null ||
            (data['title'] as String?)?.trim().isEmpty == true) {
          continue;
        }
        final title = (data['title'] as String).trim();
        final pic = _asMap(data['pic']);
        final poster =
            (pic?['large'] as String?) ??
            (pic?['normal'] as String?) ??
            (data['cover_url'] as String?) ??
            candidate.posterUrl;
        final ratingMap = _asMap(data['rating']);
        final durationList = data['durations'];
        final isMovie = kind == 'movie';
        final parsedDurMin = _parseDurationMinutes(durationList);
        final episodes =
            (data['episodes_count'] as num?)?.toInt() ??
            (durationList is List && durationList.isNotEmpty ? 1 : 0);

        List<String> episodeTitles = const <String>[];
        int? epMin = parsedDurMin;
        int? totalMin = isMovie
            ? parsedDurMin
            : (parsedDurMin != null && episodes > 0
                  ? parsedDurMin * episodes
                  : null);

        // 非电影剧集自动跨源收录每集名字
        if (!isMovie && episodes != 1) {
          final enriched = await _crossFetchEpisodeTitles(
            title,
            candidate.category,
          );
          if (enriched.titles.isNotEmpty) {
            episodeTitles = enriched.titles;
          }
          epMin ??= enriched.epMin;
          totalMin ??= enriched.totalMin;
        }

        final finalEpisodes = isMovie
            ? 1
            : (episodes > 0 ? episodes : episodeTitles.length);

        return MetadataCandidate(
          externalId: candidate.externalId,
          provider: MetadataProviderType.douban,
          title: title,
          originalTitle: (data['original_title'] as String?)?.trim() ?? '',
          category: candidate.category,
          year: (data['year'] as String?)?.trim() ?? candidate.year,
          posterUrl: poster,
          totalEpisodes: finalEpisodes,
          overview: (data['intro'] as String?)?.trim() ?? candidate.overview,
          rating: ratingMap != null
              ? _numToDouble(ratingMap['value']) ?? candidate.rating
              : candidate.rating,
          isReleased: data['is_released'] == true,
          emblemId: ReelEmblems.forSeed(title).id,
          externalUrl: candidate.externalUrl,
          episodeTitles: episodeTitles,
          episodeDurationMin: epMin,
          totalRuntimeMin: totalMin,
        );
      } catch (_) {
        // 尝试另一种条目类型
      }
    }
    return candidate;
  }

  /// B 站视频搜索（无需登录，带游客 cookie 规避 412）
  Future<List<MetadataCandidate>> searchBilibili(
    String query, {
    int limit = 8,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <MetadataCandidate>[];
    final response = await _dio.get<dynamic>(
      'https://api.bilibili.com/x/web-interface/search/type',
      queryParameters: <String, Object>{
        'search_type': 'video',
        'keyword': trimmed,
        'page': 1,
      },
      options: Options(
        headers: <String, Object>{
          'User-Agent': _desktopUa,
          'Referer': 'https://search.bilibili.com/',
          'Cookie': _biliCookie,
        },
      ),
    );
    final data = _asMap(response.data);
    final payload = _asMap(data?['data']);
    final rawList = payload?['result'];
    if (rawList is! List) return const <MetadataCandidate>[];
    final results = <MetadataCandidate>[];
    for (final raw in rawList) {
      final item = _asMap(raw);
      if (item == null) continue;
      final bvid = (item['bvid'] as String?)?.trim() ?? '';
      final title = _stripHtml((item['title'] as String?) ?? '');
      if (bvid.isEmpty || title.isEmpty) continue;
      final pic = (item['pic'] as String?)?.trim() ?? '';
      final poster = pic.startsWith('//') ? 'https:$pic' : pic;
      final desc = _stripHtml((item['description'] as String?) ?? '');
      final author = (item['author'] as String?)?.trim() ?? '';
      results.add(
        MetadataCandidate(
          externalId: 'bili_$bvid',
          provider: MetadataProviderType.bilibili,
          title: title,
          originalTitle: author.isNotEmpty ? 'UP主：$author' : '',
          category: MediaCategories.movie,
          posterUrl: poster.isNotEmpty ? poster : null,
          totalEpisodes: 1,
          overview: desc,
          emblemId: ReelEmblems.forSeed(title).id,
          externalUrl: 'https://www.bilibili.com/video/$bvid',
        ),
      );
      if (results.length >= limit) break;
    }
    return results;
  }

  Future<Map<String, dynamic>?> _fetchBilibiliView(String bvid) async {
    try {
      final response = await _dio.get<dynamic>(
        'https://api.bilibili.com/x/web-interface/view',
        queryParameters: <String, Object>{'bvid': bvid},
        options: Options(
          headers: <String, Object>{
            'User-Agent': _desktopUa,
            'Referer': 'https://www.bilibili.com/',
            'Cookie': _biliCookie,
          },
        ),
      );
      final data = _asMap(response.data);
      if (data?['code'] != 0) return null;
      return _asMap(data?['data']);
    } catch (_) {
      return null;
    }
  }

  /// 补全 B 站视频详情（简介、海报、分P名称与真实总时长）
  Future<MetadataCandidate> fetchBilibiliDetail(
    MetadataCandidate candidate,
  ) async {
    final bvid = candidate.externalId.replaceFirst('bili_', '');
    final view = await _fetchBilibiliView(bvid);
    if (view == null) return candidate;
    final title = (view['title'] as String?)?.trim();
    final pic = (view['pic'] as String?)?.trim() ?? '';
    final owner = _asMap(view['owner']);
    final pages = view['pages'];
    final epTitles = <String>[];
    var totalSec = (view['duration'] as num?)?.toInt() ?? 0;
    if (pages is List && pages.isNotEmpty) {
      var pageSum = 0;
      for (final rawPage in pages) {
        final pm = _asMap(rawPage);
        if (pm == null) continue;
        final part = (pm['part'] as String?)?.trim() ?? '';
        if (part.isNotEmpty) epTitles.add(part);
        pageSum += (pm['duration'] as num?)?.toInt() ?? 0;
      }
      if (pageSum > totalSec) totalSec = pageSum;
    }
    final totalMin = totalSec > 0 ? (totalSec / 60).round().clamp(1, 99999) : null;
    final epCount = epTitles.isNotEmpty ? epTitles.length : 1;
    final avgMin = totalMin != null && epCount > 0
        ? (totalMin / epCount).round().clamp(1, 9999)
        : totalMin;

    return MetadataCandidate(
      externalId: candidate.externalId,
      provider: MetadataProviderType.bilibili,
      title: title?.isNotEmpty == true ? title! : candidate.title,
      originalTitle: (owner?['name'] as String?) != null
          ? 'UP主：${owner!['name']}'
          : candidate.originalTitle,
      category: candidate.category,
      year: candidate.year,
      posterUrl: pic.isNotEmpty ? pic : candidate.posterUrl,
      totalEpisodes: epCount,
      overview: (view['desc'] as String?)?.trim() ?? candidate.overview,
      emblemId: candidate.emblemId,
      externalUrl: candidate.externalUrl,
      episodeTitles: epTitles,
      episodeDurationMin: avgMin,
      totalRuntimeMin: totalMin,
    );
  }

  /// 拉取豆瓣 / B 站热门短评；其余站点返回空列表
  Future<List<ExternalComment>> fetchExternalComments(
    MetadataCandidate candidate, {
    int limit = 8,
  }) async {
    if (candidate.provider == MetadataProviderType.douban) {
      final id = candidate.externalId.replaceFirst('douban_', '');
      final kinds = candidate.category == MediaCategories.movie
          ? const <String>['movie', 'tv']
          : const <String>['tv', 'movie'];
      for (final kind in kinds) {
        try {
          final response = await _dio.get<dynamic>(
            'https://m.douban.com/rexxar/api/v2/$kind/$id/interests',
            queryParameters: <String, Object>{
              'count': limit,
              'order_by': 'hot',
            },
            options: Options(
              headers: <String, Object>{
                'User-Agent': _mobileUa,
                'Referer': 'https://m.douban.com/',
              },
            ),
          );
          final data = _asMap(response.data);
          final rawList = data?['interests'];
          if (rawList is! List || rawList.isEmpty) continue;
          final comments = <ExternalComment>[];
          for (final raw in rawList) {
            final item = _asMap(raw);
            if (item == null) continue;
            final text = (item['comment'] as String?)?.trim() ?? '';
            if (text.isEmpty) continue;
            final user = _asMap(item['user']);
            final ratingMap = _asMap(item['rating']);
            final rawTime = (item['create_time'] as String?) ?? '';
            comments.add(
              ExternalComment(
                author: (user?['name'] as String?)?.trim() ?? '豆瓣用户',
                content: text,
                rating: ratingMap != null
                    ? _numToDouble(ratingMap['value'])
                    : null,
                timeLabel: rawTime.length >= 10
                    ? rawTime.substring(0, 10)
                    : rawTime,
              ),
            );
            if (comments.length >= limit) break;
          }
          if (comments.isNotEmpty) return comments;
        } catch (_) {
          // 尝试另一种条目类型
        }
      }
      return const <ExternalComment>[];
    }
    if (candidate.provider == MetadataProviderType.bilibili) {
      final bvid = candidate.externalId.replaceFirst('bili_', '');
      final view = await _fetchBilibiliView(bvid);
      final aid = (view?['aid'] as num?)?.toInt();
      if (aid == null) return const <ExternalComment>[];
      try {
        final response = await _dio.get<dynamic>(
          'https://api.bilibili.com/x/v2/reply',
          queryParameters: <String, Object>{
            'type': 1,
            'oid': aid,
            'sort': 2,
            'ps': limit,
            'pn': 1,
          },
          options: Options(
            headers: <String, Object>{
              'User-Agent': _desktopUa,
              'Referer': 'https://www.bilibili.com/video/$bvid',
              'Cookie': _biliCookie,
            },
          ),
        );
        final data = _asMap(response.data);
        final payload = _asMap(data?['data']);
        final rawList = payload?['replies'];
        if (rawList is! List) return const <ExternalComment>[];
        final comments = <ExternalComment>[];
        for (final raw in rawList) {
          final item = _asMap(raw);
          if (item == null) continue;
          final content = _asMap(item['content']);
          final text = (content?['message'] as String?)?.trim() ?? '';
          if (text.isEmpty) continue;
          final member = _asMap(item['member']);
          final ctime = (item['ctime'] as num?)?.toInt() ?? 0;
          final date = ctime > 0
              ? DateTime.fromMillisecondsSinceEpoch(ctime * 1000)
              : null;
          comments.add(
            ExternalComment(
              author: (member?['uname'] as String?)?.trim() ?? 'B站用户',
              content: text,
              likes: (item['like'] as num?)?.toInt() ?? 0,
              timeLabel: date == null
                  ? ''
                  : '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
            ),
          );
          if (comments.length >= limit) break;
        }
        return comments;
      } catch (_) {
        return const <ExternalComment>[];
      }
    }
    return const <ExternalComment>[];
  }

  /// 按设置中的站点优先级检索：前者有结果即返回，无结果才依次递补
  Future<List<MetadataCandidate>> searchOrdered(
    String query, {
    required List<MetadataSourceSite> order,
    int limit = 12,
    String? categoryFilter,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <MetadataCandidate>[];
    for (final site in order) {
      List<MetadataCandidate> batch;
      try {
        batch = switch (site) {
          MetadataSourceSite.douban => await searchDouban(
            trimmed,
            limit: limit,
          ),
          MetadataSourceSite.bilibili => await searchBilibili(
            trimmed,
            limit: limit,
          ),
          MetadataSourceSite.bangumi => await searchBangumi(
            trimmed,
            limit: limit,
          ),
          MetadataSourceSite.tmdb => await searchTmdb(trimmed, limit: limit),
        };
      } catch (_) {
        batch = const <MetadataCandidate>[];
      }
      if (categoryFilter != null &&
          categoryFilter.isNotEmpty &&
          categoryFilter != '全部') {
        batch = batch
            .where((e) => e.category == categoryFilter)
            .toList(growable: false);
      }
      if (batch.isNotEmpty) {
        return batch.take(limit).toList(growable: false);
      }
    }
    return const <MetadataCandidate>[];
  }

  /// 影库「发现好片」：豆瓣一周口碑榜 + Bangumi 高分动画（无需 Key）
  Future<List<MetadataCandidate>> discoverFilms({int limit = 40}) async {
    final results = <MetadataCandidate>[];
    const collections = <(String, String, int)>[
      ('movie_weekly_best', MediaCategories.movie, 10),
      ('tv_chinese_best_weekly', MediaCategories.dramaCn, 8),
      ('tv_global_best_weekly', MediaCategories.dramaCn, 8),
    ];
    for (final (collection, category, count) in collections) {
      try {
        final response = await _dio.get<dynamic>(
          'https://m.douban.com/rexxar/api/v2/subject_collection/'
          '$collection/items',
          queryParameters: <String, Object>{'count': count},
          options: Options(
            headers: <String, Object>{
              'User-Agent': _mobileUa,
              'Referer': 'https://m.douban.com/',
            },
          ),
        );
        final data = _asMap(response.data);
        final rawList = data?['subject_collection_items'];
        if (rawList is List) {
          for (final raw in rawList) {
            final item = _asMap(raw);
            if (item == null) continue;
            final id = item['id']?.toString() ?? '';
            final title = (item['title'] as String?)?.trim() ?? '';
            if (id.isEmpty || title.isEmpty) continue;
            final pic = _asMap(item['pic']);
            final ratingMap = _asMap(item['rating']);
            final cardSub = (item['card_subtitle'] as String?) ?? '';
            final isTv = (item['type'] as String?) == 'tv';
            final yearRaw = (item['year'] as String?)?.trim() ?? '';
            final year = yearRaw.isNotEmpty
                ? yearRaw
                : RegExp(r'^(\d{4})').firstMatch(cardSub)?.group(1) ?? '';
            results.add(
              MetadataCandidate(
                externalId: 'douban_$id',
                provider: MetadataProviderType.douban,
                title: title,
                category: category,
                year: year,
                posterUrl:
                    (pic?['large'] as String?) ?? (pic?['normal'] as String?),
                totalEpisodes: isTv ? 0 : 1,
                overview: cardSub,
                rating: ratingMap != null
                    ? _numToDouble(ratingMap['value'])
                    : null,
                emblemId: ReelEmblems.forSeed(title).id,
                externalUrl: 'https://movie.douban.com/subject/$id/',
              ),
            );
          }
        }
      } catch (_) {}
    }
    try {
      final response = await _dio.get<dynamic>(
        'https://api.bgm.tv/v0/subjects',
        queryParameters: <String, Object>{
          'type': 2,
          'limit': 8,
          'offset': 0,
          'sort': 'rank',
        },
        options: Options(
          headers: <String, Object>{
            'User-Agent':
                'ReelLog/1.0 (https://github.com/satakeaya63-source/Miro)',
          },
        ),
      );
      final data = response.data;
      final rawList = data is Map<String, dynamic> ? data['data'] : null;
      if (rawList is List) {
        for (final raw in rawList) {
          final item = _asMap(raw);
          if (item == null) continue;
          final id = item['id'];
          final name = (item['name_cn'] as String?)?.trim().isNotEmpty == true
              ? (item['name_cn'] as String).trim()
              : ((item['name'] as String?) ?? '').trim();
          if (id == null || name.isEmpty) continue;
          final images = _asMap(item['images']);
          final ratingMap = _asMap(item['rating']);
          final date = (item['date'] as String?) ?? '';
          results.add(
            MetadataCandidate(
              externalId: 'bgm_$id',
              provider: MetadataProviderType.bangumi,
              title: name,
              category: MediaCategories.animeJp,
              year: date.length >= 4 ? date.substring(0, 4) : '',
              posterUrl:
                  (images?['large'] as String?) ??
                  (images?['common'] as String?),
              totalEpisodes: (item['eps'] as num?)?.toInt() ?? 0,
              overview: (item['summary'] as String?)?.trim() ?? '',
              rating: ratingMap != null
                  ? _numToDouble(ratingMap['score'])
                  : null,
              emblemId: ReelEmblems.forSeed(name).id,
            ),
          );
        }
      }
    } catch (_) {}
    final seen = <String>{};
    final deduped = <MetadataCandidate>[];
    for (final item in results) {
      if (seen.add('${item.title}_${item.year}')) deduped.add(item);
      if (deduped.length >= limit) break;
    }
    return deduped;
  }

  /// 猜你喜欢：仅基于同类型 / 同标签推荐「想看」或在线高分同类型新片，绝不乱推已在看或完全不相关的影片
  Future<LibraryRecommendation?> computeRecommendation({
    required List<MediaItem> library,
    required Map<String, int> durationByMediaId,
    required Map<String, double> ratingByMediaId,
    bool allowRemote = false,
  }) async {
    final activeLibrary = library
        .where((m) => MediaStatus.fromDb(m.status) != MediaStatus.browsed)
        .toList(growable: false);
    if (activeLibrary.isEmpty) return null;

    // 1. 找出用户看完 / 高时长 / 高分作品作为口味种子
    MediaItem? anchor;
    double bestScore = -1;
    for (final item in activeLibrary) {
      final status = MediaStatus.fromDb(item.status);
      if (status == MediaStatus.wishlist || status == MediaStatus.dropped) {
        continue;
      }
      final dur = durationByMediaId[item.id] ?? 0;
      final rate = ratingByMediaId[item.id] ?? 0;
      final completedBonus = status == MediaStatus.completed ? 60.0 : 0.0;
      final score = dur / 60.0 + rate * 45.0 + completedBonus;
      if (score > bestScore) {
        bestScore = score;
        anchor = item;
      }
    }

    final anchorMeta = anchor != null
        ? MediaMeta.parse(anchor.metaJson)
        : const MediaMeta();
    final anchorTags = anchorMeta.tags.toSet();

    // 2. 优先匹配本地「想看」列表中与种子同分区或有共同标签的作品
    final wishlist = activeLibrary
        .where(
          (m) =>
              MediaStatus.fromDb(m.status) == MediaStatus.wishlist &&
              m.id != anchor?.id,
        )
        .toList(growable: false);

    if (anchor != null && wishlist.isNotEmpty) {
      MediaItem? bestWish;
      int bestMatchScore = 0;
      String matchReason = '';
      for (final w in wishlist) {
        final wTags = MediaMeta.parse(w.metaJson).tags.toSet();
        final sharedTags = anchorTags.intersection(wTags);
        final sameCat = w.category == anchor.category;
        final matchScore = (sameCat ? 3 : 0) + sharedTags.length * 2;
        if (matchScore > bestMatchScore) {
          bestMatchScore = matchScore;
          bestWish = w;
          matchReason = sharedTags.isNotEmpty
              ? '#${sharedTags.first}'
              : anchor.category;
        }
      }
      if (bestWish != null && bestMatchScore > 0) {
        final epHint = bestWish.currentEpTitle?.trim().isNotEmpty == true
            ? '${bestWish.title} · ${bestWish.currentEpTitle}'
            : bestWish.title;
        return LibraryRecommendation(
          title: epHint,
          subtitle: '${bestWish.category} · 想看片单',
          reasonLabel:
              '✦ FOR YOU · 与《${anchor.title}》同属「$matchReason」的想看推荐',
          localMedia: bestWish,
        );
      }
    }

    // 3. 联网模式下：优先 TMDB 关联推荐，其次按种子同分区拉取豆瓣 / Bangumi 高分未看新片
    if (allowRemote && anchor != null) {
      final existingIds = activeLibrary.map((e) => e.id).toSet();
      final existingTitles = activeLibrary
          .map((e) => e.title.trim().toLowerCase())
          .toSet();

      if (hasTmdbKey && anchor.id.startsWith('tmdb_')) {
        final parts = anchor.id.split('_');
        if (parts.length == 3 && int.tryParse(parts[2]) != null) {
          try {
            final remote = await _fetchTmdbRelated(
              mediaType: parts[1],
              tmdbId: parts[2],
              existingIds: existingIds,
            );
            if (remote != null) {
              return LibraryRecommendation(
                title:
                    '${remote.title}${remote.year.isNotEmpty ? ' · ${remote.year}' : ''}',
                subtitle: remote.overview.isNotEmpty
                    ? remote.overview
                    : '${remote.category} · TMDB 关联推荐',
                reasonLabel: '✦ FOR YOU · 基于《${anchor.title}》的关联推荐',
                remoteCandidate: remote,
              );
            }
          } catch (_) {}
        }
      }

      // 尝试拉取同类型高分佳作（排除库里已有片名）
      try {
        final discovered = await discoverFilms(limit: 30);
        final sameCatRemote = discovered
            .where(
              (c) =>
                  c.category == anchor!.category &&
                  !existingIds.contains(c.externalId) &&
                  !existingTitles.contains(c.title.trim().toLowerCase()),
            )
            .toList(growable: false);
        if (sameCatRemote.isNotEmpty) {
          final pick = sameCatRemote.first;
          return LibraryRecommendation(
            title:
                '${pick.title}${pick.year.isNotEmpty ? ' · ${pick.year}' : ''}',
            subtitle:
                '${pick.category}${pick.rating != null ? ' · ★ ${pick.rating!.toStringAsFixed(1)}' : ''}',
            reasonLabel:
                '✦ FOR YOU · 看了《${anchor.title}》· 同类型高分${anchor.category}',
            remoteCandidate: pick,
          );
        }
      } catch (_) {}
    }

    // 4. 若用户仍有其他分区的想看片单，诚实展示待看提醒，不强行编造跨类型关联
    if (wishlist.isNotEmpty) {
      final pick = wishlist.first;
      final epHint = pick.currentEpTitle?.trim().isNotEmpty == true
          ? '${pick.title} · ${pick.currentEpTitle}'
          : pick.title;
      return LibraryRecommendation(
        title: epHint,
        subtitle: '${pick.category} · 想看片单',
        reasonLabel: '✦ PLAYBILL · 待看片单提醒',
        localMedia: pick,
      );
    }

    // 没有想看片单且无匹配新片时，宁缺毋滥，不乱推正在看的无关作品
    return null;
  }

  Future<MetadataCandidate?> _fetchTmdbRelated({
    required String mediaType,
    required String tmdbId,
    required Set<String> existingIds,
  }) async {
    final key = tmdbApiKey.trim();
    final isBearer = key.length > 40 || key.contains('.');
    final response = await _dio.get<dynamic>(
      '$tmdbBaseUrl/$mediaType/$tmdbId/recommendations',
      queryParameters: <String, Object>{
        'language': 'zh-CN',
        if (!isBearer) 'api_key': key,
      },
      options: Options(
        headers: <String, Object>{if (isBearer) 'Authorization': 'Bearer $key'},
      ),
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) return null;
    final results = data['results'];
    if (results is! List) return null;
    for (final raw in results) {
      if (raw is! Map<String, dynamic>) continue;
      final id = raw['id'];
      if (id == null) continue;
      final extId = 'tmdb_${mediaType}_$id';
      if (existingIds.contains(extId)) continue;
      final title = ((raw['title'] ?? raw['name']) as String?)?.trim() ?? '';
      if (title.isEmpty) continue;
      final dateStr =
          ((raw['release_date'] ?? raw['first_air_date']) as String?) ?? '';
      final posterPath = raw['poster_path'] as String?;
      return MetadataCandidate(
        externalId: extId,
        provider: MetadataProviderType.tmdb,
        title: title,
        category: mediaType == 'movie'
            ? MediaCategories.movie
            : MediaCategories.animeJp,
        year: dateStr.length >= 4 ? dateStr.substring(0, 4) : '',
        posterUrl: posterPath != null ? '$tmdbImageBase$posterPath' : null,
        totalEpisodes: mediaType == 'movie' ? 1 : 0,
        overview: (raw['overview'] as String?)?.trim() ?? '',
        rating: (raw['vote_average'] as num?)?.toDouble(),
        emblemId: ReelEmblems.forSeed(title).id,
      );
    }
    return null;
  }

  static String _classifyTmdbCategory({
    required String mediaType,
    required Set<int> genreIds,
    required Set<String> originCountries,
    required String origLang,
  }) {
    if (mediaType == 'movie') return MediaCategories.movie;
    final isAnimation = genreIds.contains(16);
    if (isAnimation) {
      if (origLang == 'ja' || originCountries.contains('JP')) {
        return MediaCategories.animeJp;
      }
      return MediaCategories.animeUs;
    }
    if (origLang == 'zh' ||
        originCountries.contains('CN') ||
        originCountries.contains('TW') ||
        originCountries.contains('HK')) {
      return MediaCategories.dramaCn;
    }
    return MediaCategories.dramaCn;
  }
}
