class LatestComicsRelease {
  final String title;
  final String thumbnailUrl;
  final String detailUrl;
  final String type; // 'Manga' | 'Manhwa' | 'Manhua'
  final String latestChapter;
  final String updatedAt;
  final String? concept;
  final String? shortDescription;
  final String? additionalInfo;

  const LatestComicsRelease({
    required this.title,
    required this.thumbnailUrl,
    required this.detailUrl,
    required this.type,
    required this.latestChapter,
    required this.updatedAt,
    this.concept,
    this.shortDescription,
    this.additionalInfo,
  });
}

class ComicsChapterItem {
  final String chapter;
  final String chapterUrl;
  final String? releaseDate;
  final String? views;

  const ComicsChapterItem({
    required this.chapter,
    required this.chapterUrl,
    this.releaseDate,
    this.views,
  });
}

class ComicsDetail {
  final String title;
  final String altTitle;
  final String? indonesianTitle; // present for Komiku
  final String? releaseYear;
  final String type;
  final String? author;
  final String status;
  final String thumbnailUrl;
  final List<String> genres;
  final String synopsis;
  final List<ComicsChapterItem> chapters;
  final String? minAge;
  final String? readingDirection;
  final String? concept;

  const ComicsDetail({
    required this.title,
    required this.altTitle,
    this.indonesianTitle,
    this.releaseYear,
    required this.type,
    this.author,
    required this.status,
    required this.thumbnailUrl,
    required this.genres,
    required this.synopsis,
    required this.chapters,
    this.minAge,
    this.readingDirection,
    this.concept,
  });

  bool get isKomiku => indonesianTitle != null;
}

class ComicsReading {
  final String title;
  final String chapter;
  final String thumbnailUrl;
  final List<String> comicImages;
  final String? nextChapter;
  final String? prevChapter;
  final String? releaseDate;

  const ComicsReading({
    required this.title,
    required this.chapter,
    required this.thumbnailUrl,
    required this.comicImages,
    this.nextChapter,
    this.prevChapter,
    this.releaseDate,
  });
}

class ComicsSearchItem {
  final String title;
  final String thumbnailUrl;
  final String detailUrl;
  final String type;
  final String latestChapter;
  final String? status;
  final String? concept;
  final String additionalInfo;
  final String source;

  const ComicsSearchItem({
    required this.title,
    required this.thumbnailUrl,
    required this.detailUrl,
    required this.type,
    required this.latestChapter,
    this.status,
    this.concept,
    required this.additionalInfo,
    required this.source,
  });
}
