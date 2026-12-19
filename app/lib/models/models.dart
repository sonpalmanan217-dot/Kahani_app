/// Content models. JSON field names match docs/CONTENT_CONTRACT.md exactly.
///
/// Text fields come in pairs: `title` is Hindi (the primary language of the
/// stories) and `title_en` is English. Use the `*For(lang)` getters to pick
/// the right one; they fall back to the other language when one is empty.
library;

String _s(Object? v) => v == null ? '' : v.toString();
int _i(Object? v, [int fallback = 0]) => v is num ? v.toInt() : int.tryParse(_s(v)) ?? fallback;
bool _b(Object? v) => v == true || v == 'true' || v == 1;
List<String> _list(Object? v) => v is List ? v.map((e) => e.toString()).toList() : const [];

String _pickLang(String lang, String hi, String en) {
  if (lang == 'hi') return hi.isNotEmpty ? hi : en;
  return en.isNotEmpty ? en : hi;
}

/// A content genre: mythology, suspense, romance, facts, news, horror...
/// Shown as a WORD label only, never as a colour.
class Genre {
  const Genre({required this.id, required this.title, required this.titleEn, this.art = '', this.sortOrder = 0});

  final String id;

  /// Hindi name, e.g. पौराणिक.
  final String title;

  /// English name, e.g. Mythology.
  final String titleEn;

  /// Tile image (`asset:assets/art/x.webp` or https URL); often empty.
  final String art;
  final int sortOrder;

  /// Ids that ship a tile image in the app (`assets/art/genre_<id>.webp`).
  static const bundledArtIds = [
    'mythology',
    'suspense',
    'romance',
    'facts',
    'news',
    'horror',
    'history',
    'motivation',
    'devotional',
  ];

  /// The bundled tile for [id] (the file may not exist for a new genre).
  static String bundledArt(String id) => 'asset:assets/art/genre_$id.webp';

  /// What to draw on the tile: [art] when the admin set one, else the
  /// bundled image (instant, no download). Empty (a clean placeholder, not a
  /// failing asset load) for a genre added later that the app ships no tile for.
  String get artOrAsset => art.isNotEmpty ? art : (bundledArtIds.contains(id) ? bundledArt(id) : '');

  String titleFor(String lang) => _pickLang(lang, title, titleEn);

  /// Upper-case English word for badges ("MYTHOLOGY"); Hindi stays as is.
  String labelFor(String lang) => lang == 'hi' ? titleFor(lang) : titleFor(lang).toUpperCase();

  factory Genre.fromJson(Map<String, dynamic> j) => Genre(
    id: _s(j['id']),
    title: _s(j['title']),
    titleEn: _s(j['title_en']),
    art: _s(j['art']),
    sortOrder: _i(j['sort_order']),
  );

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'title_en': titleEn, 'art': art, 'sort_order': sortOrder};
}

class Series {
  const Series({
    required this.id,
    required this.genre,
    required this.title,
    this.titleEn = '',
    this.description = '',
    this.descriptionEn = '',
    this.poster = '',
    this.trailerUrl = '',
    this.totalEpisodes = 0,
    this.appOnly = false,
    this.exclusive = false,
    this.newEpDaily = false,
    this.views = 0,
    this.tags = const [],
    this.sortOrder = 0,
  });

  final String id;

  /// Genre id (see [Genre.id]).
  final String genre;
  final String title;
  final String titleEn;
  final String description;
  final String descriptionEn;

  /// Vertical 9:16 poster (`asset:` path or https URL).
  final String poster;

  /// Optional short trailer video (mp4/HLS).
  final String trailerUrl;

  /// Planned number of episodes ("40 episodes"); may be larger than the
  /// episodes published so far. 0 = use the count of published episodes.
  final int totalEpisodes;

  /// "APP ONLY" badge: not posted in full on Instagram.
  final bool appOnly;

  /// Premium-only series ("EXCLUSIVE" badge): every episode needs Premium,
  /// a rewarded ad never unlocks it.
  final bool exclusive;

  /// "NEW EP DAILY" badge.
  final bool newEpDaily;
  final int views;
  final List<String> tags;
  final int sortOrder;

  String titleFor(String lang) => _pickLang(lang, title, titleEn);
  String descriptionFor(String lang) => _pickLang(lang, description, descriptionEn);
  bool get hasTrailer => trailerUrl.isNotEmpty;

  /// The same series with another [poster] (the catalog fills an empty one
  /// from the series' first part).
  Series copyWith({String? poster}) => Series(
    id: id,
    genre: genre,
    title: title,
    titleEn: titleEn,
    description: description,
    descriptionEn: descriptionEn,
    poster: poster ?? this.poster,
    trailerUrl: trailerUrl,
    totalEpisodes: totalEpisodes,
    appOnly: appOnly,
    exclusive: exclusive,
    newEpDaily: newEpDaily,
    views: views,
    tags: tags,
    sortOrder: sortOrder,
  );

  factory Series.fromJson(Map<String, dynamic> j) => Series(
    id: _s(j['id']),
    genre: _s(j['genre']),
    title: _s(j['title']),
    titleEn: _s(j['title_en']),
    description: _s(j['description']),
    descriptionEn: _s(j['description_en']),
    poster: _s(j['poster_url'] ?? j['poster']),
    trailerUrl: _s(j['trailer_url']),
    totalEpisodes: _i(j['total_episodes']),
    appOnly: _b(j['app_only']),
    exclusive: _b(j['exclusive']),
    newEpDaily: _b(j['new_ep_daily']),
    views: _i(j['views']),
    tags: _list(j['tags']),
    sortOrder: _i(j['sort_order']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'genre': genre,
    'title': title,
    'title_en': titleEn,
    'description': description,
    'description_en': descriptionEn,
    'poster_url': poster,
    'trailer_url': trailerUrl,
    'total_episodes': totalEpisodes,
    'app_only': appOnly,
    'exclusive': exclusive,
    'new_ep_daily': newEpDaily,
    'views': views,
    'tags': tags,
    'sort_order': sortOrder,
  };
}

/// How an episode can be watched, as set by the publisher.
enum EpisodeAccess {
  /// Free for everyone.
  free,

  /// Locked: unlock with one rewarded ad, or Premium.
  ad,

  /// Premium only.
  premium;

  // Never reclassify a future access type or an incomplete cache row as free.
  static EpisodeAccess parse(Object? v) => switch (v) {
    'free' => EpisodeAccess.free,
    'ad' => EpisodeAccess.ad,
    'premium' => EpisodeAccess.premium,
    _ => throw const FormatException('Missing or unknown episode access'),
  };
}

/// One episode (1–2 minute vertical video).
class Episode {
  const Episode({
    required this.id,
    required this.seriesId,
    required this.episodeNumber,
    required this.title,
    required this.videoUrl,
    required this.durationSec,
    required this.publishAt,
    this.titleEn = '',
    this.summary = '',
    this.summaryEn = '',
    this.cliffhanger = '',
    this.cliffhangerEn = '',
    this.appCode = '',
    this.partLabel = '',
    this.partLabelEn = '',
    this.access = EpisodeAccess.free,
    this.likes = 0,
    this.poster = '',
    this.clipUrl = '',
    this.aspectRatio = 9 / 16,
    this.tags = const [],
    this.featured = false,
    this.todaysPickDate = '',
    this.instagramPart2 = false,
  });

  final String id;
  final String seriesId;
  final int episodeNumber;
  final String title;
  final String titleEn;
  final String summary;
  final String summaryEn;

  /// Teaser shown on the episode-end screen ("Who was the beggar at Karna's side?").
  final String cliffhanger;
  final String cliffhangerEn;

  /// Short code shown on Instagram reels, e.g. `K482`. Upper-case. May be empty.
  final String appCode;

  /// "भाग 2" / "Part 2": this episode continues an Instagram reel (or is a
  /// later part of that story). Episodes with BOTH a part label and an
  /// [appCode] show in the "From Instagram · Part 2s" row.
  final String partLabel;
  final String partLabelEn;
  final EpisodeAccess access;
  final int likes;

  /// mp4 (H.264/AAC, faststart) or HLS `.m3u8`.
  final String videoUrl;

  /// Optional 15-second clip used for sharing to Status/Story.
  final String clipUrl;
  final int durationSec;
  final String poster;
  final double aspectRatio;
  final List<String> tags;
  final DateTime publishAt;

  /// Admin-picked highlight (schema v4 `featured`).
  final bool featured;

  /// Admin-chosen "Today's pick" date (IST, `YYYY-MM-DD`), or '' (schema v4 `todays_pick_date`).
  final String todaysPickDate;

  /// Admin flag for the "From Instagram · Part 2s" row (schema v4 `instagram_part2`).
  final bool instagramPart2;

  Duration get duration => Duration(seconds: durationSec);
  bool get isHls => videoUrl.contains('.m3u8');
  bool get fromInstagram => instagramPart2 || (hasCode && (partLabel.isNotEmpty || partLabelEn.isNotEmpty));
  bool get hasCode => appCode.isNotEmpty;

  String titleFor(String lang) => _pickLang(lang, title, titleEn);
  String summaryFor(String lang) => _pickLang(lang, summary, summaryEn);
  String cliffhangerFor(String lang) => _pickLang(lang, cliffhanger, cliffhangerEn);
  String partLabelFor(String lang) => _pickLang(lang, partLabel, partLabelEn);

  factory Episode.fromJson(Map<String, dynamic> j) => Episode(
    id: _s(j['id']),
    seriesId: _s(j['series_id']),
    episodeNumber: _i(j['episode_number'], 1),
    title: _s(j['title']),
    titleEn: _s(j['title_en']),
    summary: _s(j['summary']),
    summaryEn: _s(j['summary_en']),
    cliffhanger: _s(j['cliffhanger']),
    cliffhangerEn: _s(j['cliffhanger_en']),
    appCode: _s(j['app_code']).toUpperCase(),
    partLabel: _s(j['part_label']),
    partLabelEn: _s(j['part_label_en']),
    access: EpisodeAccess.parse(j['access']),
    likes: _i(j['likes']),
    videoUrl: _s(j['video_url']),
    clipUrl: _s(j['clip_url']),
    durationSec: _i(j['duration_sec']),
    poster: _s(j['poster_url'] ?? j['poster']),
    aspectRatio: j['aspect_ratio'] is num ? (j['aspect_ratio'] as num).toDouble() : 9 / 16,
    tags: _list(j['tags']),
    publishAt: DateTime.tryParse(_s(j['publish_at']))?.toUtc() ?? DateTime.utc(2000),
    featured: _b(j['featured']),
    todaysPickDate: _s(j['todays_pick_date']),
    instagramPart2: _b(j['instagram_part2']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'series_id': seriesId,
    'episode_number': episodeNumber,
    'title': title,
    'title_en': titleEn,
    'summary': summary,
    'summary_en': summaryEn,
    'cliffhanger': cliffhanger,
    'cliffhanger_en': cliffhangerEn,
    'app_code': appCode,
    'part_label': partLabel,
    'part_label_en': partLabelEn,
    'access': access.name,
    'likes': likes,
    'video_url': videoUrl,
    'clip_url': clipUrl,
    'duration_sec': durationSec,
    'poster_url': poster,
    'aspect_ratio': aspectRatio,
    'tags': tags,
    'publish_at': publishAt.toIso8601String(),
    'featured': featured,
    'todays_pick_date': todaysPickDate.isEmpty ? null : todaysPickDate,
    'instagram_part2': instagramPart2,
  };

  Episode copyWith({DateTime? publishAt, String? poster}) => Episode.fromJson({
    ...toJson(),
    'publish_at': (publishAt ?? this.publishAt).toIso8601String(),
    'poster_url': poster ?? this.poster,
  });
}

/// One clip in the Shorts feed. Tapping "Watch full story" opens [seriesId] at episode 1.
class Short {
  const Short({
    required this.id,
    required this.seriesId,
    required this.title,
    required this.videoUrl,
    this.titleEn = '',
    this.caption = '',
    this.captionEn = '',
    this.poster = '',
    this.likes = 0,
    this.durationSec = 0,
    this.episodeId = '',
  });

  final String id;
  final String seriesId;

  /// Episode this clip is cut from (optional).
  final String episodeId;
  final String title;
  final String titleEn;
  final String caption;
  final String captionEn;
  final String videoUrl;
  final String poster;
  final int likes;
  final int durationSec;

  String titleFor(String lang) => _pickLang(lang, title, titleEn);
  String captionFor(String lang) => _pickLang(lang, caption, captionEn);

  /// The same clip with another [poster] (the catalog fills an empty one).
  Short copyWith({String? poster}) => Short(
    id: id,
    seriesId: seriesId,
    episodeId: episodeId,
    title: title,
    titleEn: titleEn,
    caption: caption,
    captionEn: captionEn,
    videoUrl: videoUrl,
    poster: poster ?? this.poster,
    likes: likes,
    durationSec: durationSec,
  );

  factory Short.fromJson(Map<String, dynamic> j) => Short(
    id: _s(j['id']),
    seriesId: _s(j['series_id']),
    episodeId: _s(j['episode_id']),
    title: _s(j['title']),
    titleEn: _s(j['title_en']),
    caption: _s(j['caption']),
    captionEn: _s(j['caption_en']),
    videoUrl: _s(j['video_url']),
    poster: _s(j['poster_url'] ?? j['poster']),
    likes: _i(j['likes']),
    durationSec: _i(j['duration_sec']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'series_id': seriesId,
    'episode_id': episodeId,
    'title': title,
    'title_en': titleEn,
    'caption': caption,
    'caption_en': captionEn,
    'video_url': videoUrl,
    'poster_url': poster,
    'likes': likes,
    'duration_sec': durationSec,
  };
}

/// Everything the app shows, as one snapshot.
class CatalogData {
  const CatalogData({
    required this.genres,
    required this.series,
    required this.episodes,
    required this.shorts,
    this.fromDemo = false,
  });

  final List<Genre> genres;
  final List<Series> series;
  final List<Episode> episodes;
  final List<Short> shorts;

  /// Bundled sample feed (debug / ALLOW_DEMO_FEED fallback), not the real
  /// catalog: never a reason to drop a viewer's real downloads.
  final bool fromDemo;

  static const empty = CatalogData(genres: [], series: [], episodes: [], shorts: []);

  bool get isEmpty => series.isEmpty && episodes.isEmpty;

  static List<T> _parse<T>(Object? v, T Function(Map<String, dynamic>) f) {
    final rows = <T>[];
    if (v is! List) return rows;
    for (final row in v.whereType<Map>()) {
      try {
        rows.add(f(Map<String, dynamic>.from(row)));
      } on FormatException {
        // Drop only the unsupported row. Other released stories still work.
        continue;
      }
    }
    return rows;
  }

  factory CatalogData.fromJson(Map<String, dynamic> j) => CatalogData(
    genres: _parse(j['genres'], Genre.fromJson),
    series: _parse(j['series'], Series.fromJson),
    episodes: _parse(j['episodes'], Episode.fromJson),
    shorts: _parse(j['shorts'], Short.fromJson),
  );

  Map<String, dynamic> toJson() => {
    'genres': genres.map((e) => e.toJson()).toList(),
    'series': series.map((e) => e.toJson()).toList(),
    'episodes': episodes.map((e) => e.toJson()).toList(),
    'shorts': shorts.map((e) => e.toJson()).toList(),
  };
}
