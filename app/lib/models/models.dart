/// Content models. Field names match docs/CONTENT_CONTRACT.md exactly.
library;

/// One Instagram page = one shelf in the app.
class PageInfo {
  const PageInfo({
    required this.id,
    required this.title,
    required this.titleLatin,
    required this.instagram,
    required this.tagline,
    required this.colorValue,
  });

  final String id;
  final String title;
  final String titleLatin;
  final String instagram;
  final String tagline;
  final int colorValue;

  static const kathaUntold = PageInfo(
    id: 'katha_untold',
    title: 'कथा अनटोल्ड',
    titleLatin: 'Katha Untold',
    instagram: 'katha.untold',
    tagline: 'पुराणों की वो कथाएँ जो पूरी सुनाई नहीं गईं',
    colorValue: 0xFFFF8A1F,
  );

  static const ansuniKathayein = PageInfo(
    id: 'ansuni_kathayein',
    title: 'अनसुनी कथाएँ',
    titleLatin: 'Ansuni Kathayein',
    instagram: 'ansuni.kathayein',
    tagline: 'देवी-देवताओं की अनसुनी कहानियाँ',
    colorValue: 0xFFC77DFF,
  );

  static const all = [kathaUntold, ansuniKathayein];

  static PageInfo byId(String id) => all.firstWhere((p) => p.id == id, orElse: () => kathaUntold);
}

class Series {
  const Series({
    required this.id,
    required this.page,
    required this.title,
    this.titleLatin = '',
    this.description = '',
    this.posterUrl = '',
    this.sortOrder = 0,
  });

  final String id;
  final String page;
  final String title;
  final String titleLatin;
  final String description;
  final String posterUrl;
  final int sortOrder;

  factory Series.fromJson(Map<String, dynamic> j) => Series(
    id: j['id'] as String,
    page: j['page'] as String,
    title: j['title'] as String,
    titleLatin: (j['title_latin'] ?? '') as String,
    description: (j['description'] ?? '') as String,
    posterUrl: (j['poster_url'] ?? '') as String,
    sortOrder: (j['sort_order'] ?? 0) as int,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'page': page,
    'title': title,
    'title_latin': titleLatin,
    'description': description,
    'poster_url': posterUrl,
    'sort_order': sortOrder,
  };
}

/// One complete story video.
class Episode {
  const Episode({
    required this.id,
    required this.page,
    required this.title,
    required this.videoUrl,
    required this.durationSec,
    required this.publishAt,
    this.seriesId,
    this.episodeNumber,
    this.titleLatin = '',
    this.summary = '',
    this.posterUrl = '',
    this.aspectRatio = 9 / 16,
    this.tags = const [],
    this.premiumOnly = false,
  });

  final String id;
  final String page;
  final String? seriesId;
  final int? episodeNumber;
  final String title;
  final String titleLatin;
  final String summary;

  /// Full story video (mp4, or HLS .m3u8 from a video CDN).
  final String videoUrl;
  final int durationSec;

  /// Thumbnail shown in lists and before the video starts.
  final String posterUrl;

  /// Width / height: 9/16 = vertical like reels, 16/9 = landscape.
  final double aspectRatio;
  final List<String> tags;
  final bool premiumOnly;
  final DateTime publishAt;

  Duration get duration => Duration(seconds: durationSec);
  bool get isLandscape => aspectRatio > 1;

  factory Episode.fromJson(Map<String, dynamic> j) => Episode(
    id: j['id'] as String,
    page: j['page'] as String,
    seriesId: j['series_id'] as String?,
    episodeNumber: j['episode_number'] as int?,
    title: j['title'] as String,
    titleLatin: (j['title_latin'] ?? '') as String,
    summary: (j['summary'] ?? '') as String,
    videoUrl: j['video_url'] as String,
    durationSec: (j['duration_sec'] ?? 0) as int,
    posterUrl: (j['poster_url'] ?? '') as String,
    aspectRatio: ((j['aspect_ratio'] ?? 9 / 16) as num).toDouble(),
    tags: ((j['tags'] ?? const []) as List).map((e) => e.toString()).toList(),
    premiumOnly: (j['premium_only'] ?? false) as bool,
    publishAt: DateTime.parse(j['publish_at'] as String).toUtc(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'page': page,
    'series_id': seriesId,
    'episode_number': episodeNumber,
    'title': title,
    'title_latin': titleLatin,
    'summary': summary,
    'video_url': videoUrl,
    'duration_sec': durationSec,
    'poster_url': posterUrl,
    'aspect_ratio': aspectRatio,
    'tags': tags,
    'premium_only': premiumOnly,
    'publish_at': publishAt.toIso8601String(),
  };

  Episode copyWith({DateTime? publishAt}) => Episode(
    id: id,
    page: page,
    seriesId: seriesId,
    episodeNumber: episodeNumber,
    title: title,
    titleLatin: titleLatin,
    summary: summary,
    videoUrl: videoUrl,
    durationSec: durationSec,
    posterUrl: posterUrl,
    aspectRatio: aspectRatio,
    tags: tags,
    premiumOnly: premiumOnly,
    publishAt: publishAt ?? this.publishAt,
  );
}

/// Everything the app shows, as one snapshot.
class Catalog {
  const Catalog({required this.series, required this.episodes});

  final List<Series> series;
  final List<Episode> episodes;

  static const empty = Catalog(series: [], episodes: []);

  factory Catalog.fromJson(Map<String, dynamic> j) => Catalog(
    series: ((j['series'] ?? const []) as List)
        .map((e) => Series.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
    episodes: ((j['episodes'] ?? const []) as List)
        .map((e) => Episode.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
  );

  Map<String, dynamic> toJson() => {
    'series': series.map((s) => s.toJson()).toList(),
    'episodes': episodes.map((e) => e.toJson()).toList(),
  };
}
