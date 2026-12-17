class NovelLatestRelease {
  final String title;
  final String thumbnailUrl;
  final String type;
  final String detailUrl;
  final String latestChapter;

  const NovelLatestRelease({
    required this.title,
    required this.thumbnailUrl,
    required this.type,
    required this.detailUrl,
    required this.latestChapter,
  });
}

class NovelChapterItem {
  final String chapter;
  final String chapterUrl;
  final String releaseDate;

  const NovelChapterItem({
    required this.chapter,
    required this.chapterUrl,
    required this.releaseDate,
  });
}

class NovelDetail {
  final String title;
  final String thumbnailUrl;
  final String synopsis;
  final String author;
  final List<String> genres;
  final String type;
  final List<String> tags;
  final List<NovelChapterItem> chapters;
  final Map<String, String> additionalInfo;

  const NovelDetail({
    required this.title,
    required this.thumbnailUrl,
    required this.synopsis,
    required this.author,
    required this.genres,
    required this.type,
    required this.tags,
    required this.chapters,
    this.additionalInfo = const {},
  });
}

class NovelReading {
  final String title;
  final String chapter;
  final String htmlReading;
  final String thumbnailUrl;
  final String? prev;
  final String? next;

  const NovelReading({
    required this.title,
    required this.chapter,
    required this.htmlReading,
    required this.thumbnailUrl,
    this.prev,
    this.next,
  });
}

class NovelSearchItem {
  final String title;
  final String thumbnailUrl;
  final String detailUrl;
  final String latestChapter;
  final String authors;
  final List<String> genres;
  final String status;
  final String releaseYear;

  const NovelSearchItem({
    required this.title,
    required this.thumbnailUrl,
    required this.detailUrl,
    required this.latestChapter,
    required this.authors,
    required this.genres,
    required this.status,
    required this.releaseYear,
  });
}
