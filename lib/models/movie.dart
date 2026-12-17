import 'anime.dart';

class MovieSummary {
  final String title;
  final String url;
  final String thumbnailUrl;

  const MovieSummary({
    required this.title,
    required this.url,
    required this.thumbnailUrl,
  });
}

class MovieEpisode {
  final String title;
  final String url;

  const MovieEpisode({
    required this.title,
    required this.url,
  });
}

class MovieDetail {
  final String title;
  final String synopsis;
  final String streamingUrl;
  final List<MovieEpisode> episodeList;
  final String thumbnailUrl;
  final List<String> genres;
  final String rating;
  final String studio;
  final String releaseDate;
  final String updateDate;
  final Map<String, String> additionalInfo;

  const MovieDetail({
    required this.title,
    required this.synopsis,
    required this.streamingUrl,
    required this.episodeList,
    required this.thumbnailUrl,
    required this.genres,
    required this.rating,
    required this.studio,
    required this.releaseDate,
    required this.updateDate,
    this.additionalInfo = const {},
  });
}

class MovieStreamingDetail {
  final String title;
  final String thumbnailUrl;
  final EpisodeNavigationData episodeData;
  final String streamingType; // 'raw' | 'embed'
  final String streamingLink;
  final String resolution;
  final List<ResolutionRaw> resolutionRaw;

  const MovieStreamingDetail({
    required this.title,
    required this.thumbnailUrl,
    required this.episodeData,
    required this.streamingType,
    required this.streamingLink,
    required this.resolution,
    required this.resolutionRaw,
  });

  MovieStreamingDetail copyWith({
    String? streamingType,
    String? streamingLink,
    String? resolution,
  }) {
    return MovieStreamingDetail(
      title: title,
      thumbnailUrl: thumbnailUrl,
      episodeData: episodeData,
      streamingType: streamingType ?? this.streamingType,
      streamingLink: streamingLink ?? this.streamingLink,
      resolution: resolution ?? this.resolution,
      resolutionRaw: resolutionRaw,
    );
  }
}
