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
    final bool novel = isNovel == true;
    final bool comics = !novel && isComics == true;
    final bool movie = !novel && !comics && isMovie == true;

    num? serializedDuration;
    if (lastDuration != null) {
      if (novel || comics || lastDuration == lastDuration!.roundToDouble()) {
        serializedDuration = lastDuration!.round();
      } else {
        serializedDuration = lastDuration;
      }
    }

    return {
      'resolution': ?resolution,
      'lastDuration': ?serializedDuration,
      'title': title,
      'episode': episode,
      'link': link,
      'thumbnailUrl': thumbnailUrl,
      'date': date,
      // Match Android (d:\projects\aniflix) HistoryJSON boolean presence exactly
      // so Android's strict `===` merge check never sees `false !== undefined`.
      if (novel) ...{
        'isMovie': false,
        'isComics': false,
        'isNovel': true,
      } else if (comics) ...{
        'isMovie': false,
        'isComics': true,
      } else if (movie) ...{
        'isMovie': true,
      },
    };
  }

  String get storageKey =>
      'historyItem:${title.trim()}:${isComics == true}:${isMovie == true}:${isNovel == true}';
}
