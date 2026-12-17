class HistoryAdditionalData {
  final String? resolution;
  final double? lastDuration;

  const HistoryAdditionalData({
    this.resolution,
    this.lastDuration,
  });
}

class HistoryItem {
  final String title;
  final String? episode;
  final String link;
  final String thumbnailUrl;
  final int date;
  final bool? isMovie;
  final bool? isComics;
  final bool? isNovel;
  final String? resolution;
  final double? lastDuration;

  const HistoryItem({
    required this.title,
    this.episode,
    required this.link,
    required this.thumbnailUrl,
    required this.date,
    this.isMovie,
    this.isComics,
    this.isNovel,
    this.resolution,
    this.lastDuration,
  });

  factory HistoryItem.fromJson(Map<String, dynamic> json) {
    return HistoryItem(
      title: (json['title'] as String?) ?? '',
      episode: json['episode'] as String?,
      link: (json['link'] as String?) ?? '',
      thumbnailUrl: (json['thumbnailUrl'] as String?) ?? '',
      date: (json['date'] as num?)?.toInt() ?? 0,
      isMovie: json['isMovie'] as bool?,
      isComics: json['isComics'] as bool?,
      isNovel: json['isNovel'] as bool?,
      resolution: json['resolution'] as String?,
      lastDuration: (json['lastDuration'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (resolution != null) 'resolution': resolution,
      if (lastDuration != null) 'lastDuration': lastDuration,
      'title': title,
      'episode': episode,
      'link': link,
      'thumbnailUrl': thumbnailUrl,
      'date': date,
      if (isMovie != null) 'isMovie': isMovie,
      if (isComics != null) 'isComics': isComics,
      if (isNovel != null) 'isNovel': isNovel,
    };
  }
}
