class FilmHomePageItem {
  final String title;
  final String url;
  final String contentType;
  final String thumbnailUrl;
  final String year;
  final String rating;

  const FilmHomePageItem({
    required this.title,
    required this.url,
    required this.contentType,
    required this.thumbnailUrl,
    required this.year,
    required this.rating,
  });
}

class FilmHomepageData {
  final List<FilmHomePageItem> featured;
  final List<FilmHomePageItem> trending;

  const FilmHomepageData({
    required this.featured,
    required this.trending,
  });
}

class FilmSearchItem {
  final String title;
  final String url;
  final String thumbnailUrl;
  final String year;
  final String rating;
  final int? numberOfSeasons;
  final String? quality;
  final String synopsis;
  final String type; // 'Movie' | 'Series'

  const FilmSearchItem({
    required this.title,
    required this.url,
    required this.thumbnailUrl,
    required this.year,
    required this.rating,
    this.numberOfSeasons,
    this.quality,
    required this.synopsis,
    required this.type,
  });
}

class HlsVariant {
  final int bw;
  final String resolution;
  final String name;
  final String url;

  const HlsVariant({
    required this.bw,
    required this.resolution,
    required this.name,
    required this.url,
  });
}

class FilmInfo {
  final String title;
  final List<String> genres;
  final String releaseDate;
  final String coverImage;
  final String backgroundImage;
  final String synopsis;
  final Map<String, String> additionalInfo;

  const FilmInfo({
    required this.title,
    required this.genres,
    required this.releaseDate,
    required this.coverImage,
    required this.backgroundImage,
    required this.synopsis,
    required this.additionalInfo,
  });
}

class FilmEpisode {
  final String episodeImage;
  final String episodeNumber;
  final String episodeId;
  final String episodeTitle;
  final String episodeUrl;
  final String releaseDate;

  const FilmEpisode({
    required this.episodeImage,
    required this.episodeNumber,
    required this.episodeId,
    required this.episodeTitle,
    required this.episodeUrl,
    required this.releaseDate,
  });
}

class FilmSeason {
  final String season;
  final int seasonNumber;
  final List<FilmEpisode> episodes;

  const FilmSeason({
    required this.season,
    required this.seasonNumber,
    required this.episodes,
  });
}

sealed class FilmDetails {
  const FilmDetails();
}

class FilmDetailsDetail extends FilmDetails {
  final FilmInfo info;
  final FilmSeason defaultSeason;
  final List<int> seasons;

  const FilmDetailsDetail({
    required this.info,
    required this.defaultSeason,
    required this.seasons,
  });
}

class FilmSubtitleTrack {
  final String lang;
  final String label;
  final String path;

  const FilmSubtitleTrack({
    required this.lang,
    required this.label,
    required this.path,
  });
}

class FilmDetailStream extends FilmDetails {
  final String streamingLink;
  final String? subtitleLink;
  final List<FilmSubtitleTrack> subtitleTracks;
  final String title;
  final String originalLanguage;
  final String? quality;
  final String country;
  final String? director;
  final String releaseDate;
  final String backgroundImage;
  final String rating;
  final List<String> genres;
  final String synopsis;
  final String thumbnailUrl;
  final String? season;
  final String? episode;
  final String? next;
  final String? prev;
  final List<HlsVariant> variants;
  final String? claim;
  final String? redeemUrl;
  final String renewalToken;
  final String? progressToken;
  final int claimExpiresAt;
  final int expiresTokenAt;
  final String? didCookie;
  final String? authCookie;

  const FilmDetailStream({
    required this.streamingLink,
    this.subtitleLink,
    this.subtitleTracks = const [],
    required this.title,
    required this.originalLanguage,
    this.quality,
    required this.country,
    this.director,
    required this.releaseDate,
    required this.backgroundImage,
    required this.rating,
    required this.genres,
    required this.synopsis,
    required this.thumbnailUrl,
    this.season,
    this.episode,
    this.next,
    this.prev,
    this.variants = const [],
    this.claim,
    this.redeemUrl,
    required this.renewalToken,
    this.progressToken,
    required this.claimExpiresAt,
    required this.expiresTokenAt,
    this.didCookie,
    this.authCookie,
  });
}
