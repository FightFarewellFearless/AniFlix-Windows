class WatchLaterItem {
  final String link;
  final String title;
  final String rating;
  final String releaseYear;
  final String thumbnailUrl;
  final int date;
  final List<String> genre;
  final bool? isMovie;
  final bool? isComics;
  final bool? isNovel;

  const WatchLaterItem({
    required this.link,
    required this.title,
    required this.rating,
    required this.releaseYear,
    required this.thumbnailUrl,
    required this.date,
    required this.genre,
    this.isMovie,
    this.isComics,
    this.isNovel,
  });

  factory WatchLaterItem.fromJson(Map<String, dynamic> json) {
    return WatchLaterItem(
      link: (json['link'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      rating: (json['rating'] as String?) ?? '',
      releaseYear: (json['releaseYear'] as String?) ?? '',
      thumbnailUrl: (json['thumbnailUrl'] as String?) ?? '',
      date: (json['date'] as num?)?.toInt() ?? 0,
      genre: (json['genre'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      isMovie: json['isMovie'] as bool?,
      isComics: json['isComics'] as bool?,
      isNovel: json['isNovel'] as bool?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'link': link,
      'title': title,
      'rating': rating,
      'releaseYear': releaseYear,
      'thumbnailUrl': thumbnailUrl,
      'date': date,
      'genre': genre,
      // Android watchLaterJSON only sets `true` flags and omits `false`/`undefined`.
      if (isMovie == true) 'isMovie': true,
      if (isComics == true) 'isComics': true,
      if (isNovel == true) 'isNovel': true,
    };
  }
}
