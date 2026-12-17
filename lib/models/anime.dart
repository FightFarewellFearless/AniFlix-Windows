class NewAnimeList {
  final String title;
  final String episode;
  final String thumbnailUrl;
  final String streamingLink;
  final String releaseDate;
  final String releaseDay;

  const NewAnimeList({
    required this.title,
    required this.episode,
    required this.thumbnailUrl,
    required this.streamingLink,
    required this.releaseDate,
    required this.releaseDay,
  });
}

class AnimeScheduleItem {
  final String title;
  final String link;

  const AnimeScheduleItem({
    required this.title,
    required this.link,
  });
}

class SearchAnimeList {
  final String title;
  final List<String> genres;
  final String status;
  final String animeUrl;
  final String thumbnailUrl;
  final String rating;

  const SearchAnimeList({
    required this.title,
    required this.genres,
    required this.status,
    required this.animeUrl,
    required this.thumbnailUrl,
    required this.rating,
  });
}

class AniDetailEpsItem {
  final String title;
  final String link;
  final String releaseDate;

  const AniDetailEpsItem({
    required this.title,
    required this.link,
    required this.releaseDate,
  });
}

sealed class AnimeFromUrlResult {
  const AnimeFromUrlResult();
}

class AniDetail extends AnimeFromUrlResult {
  final String title;
  final List<String> genres;
  final String synopsis;
  final bool detailOnly;
  final List<AniDetailEpsItem> episodeList;
  final String epsTotal;
  final String minutesPerEp;
  final String thumbnailUrl;
  final String alternativeTitle;
  final String rating;
  final String releaseYear;
  final String status;
  final String studio;
  final String animeType;
  final String producer;

  const AniDetail({
    required this.title,
    required this.genres,
    required this.synopsis,
    required this.detailOnly,
    required this.episodeList,
    required this.epsTotal,
    required this.minutesPerEp,
    required this.thumbnailUrl,
    required this.alternativeTitle,
    required this.rating,
    required this.releaseYear,
    required this.status,
    required this.studio,
    required this.animeType,
    this.producer = '',
  });
}

class ResolutionRaw {
  final String resolution;
  final String dataContent;

  const ResolutionRaw({
    required this.resolution,
    required this.dataContent,
  });
}

class EpisodeNavigationData {
  final String? previous;
  final String animeDetail;
  final String? next;

  const EpisodeNavigationData({
    this.previous,
    required this.animeDetail,
    this.next,
  });
}

class AniStreaming extends AnimeFromUrlResult {
  final String title;
  final String streamingLink;
  final String streamingType; // 'raw' | 'embed'
  final String downloadLink;
  final String? resolution;
  final List<ResolutionRaw> resolutionRaw;
  final String thumbnailUrl;
  final EpisodeNavigationData episodeData;
  final String reqNonceAction;
  final String reqResolutionWithNonceAction;

  const AniStreaming({
    required this.title,
    required this.streamingLink,
    required this.streamingType,
    required this.downloadLink,
    this.resolution,
    required this.resolutionRaw,
    required this.thumbnailUrl,
    required this.episodeData,
    required this.reqNonceAction,
    required this.reqResolutionWithNonceAction,
  });

  AniStreaming copyWith({
    String? streamingLink,
    String? streamingType,
    String? resolution,
  }) {
    return AniStreaming(
      title: title,
      streamingLink: streamingLink ?? this.streamingLink,
      streamingType: streamingType ?? this.streamingType,
      downloadLink: downloadLink,
      resolution: resolution ?? this.resolution,
      resolutionRaw: resolutionRaw,
      thumbnailUrl: thumbnailUrl,
      episodeData: episodeData,
      reqNonceAction: reqNonceAction,
      reqResolutionWithNonceAction: reqResolutionWithNonceAction,
    );
  }
}

class EpisodeBaruHome {
  final List<NewAnimeList> newAnime;
  final Map<String, List<AnimeScheduleItem>> jadwalAnime;

  const EpisodeBaruHome({
    required this.newAnime,
    required this.jadwalAnime,
  });
}

class ListAnimeTypeItem {
  final String title;
  final String streamingLink;

  const ListAnimeTypeItem({
    required this.title,
    required this.streamingLink,
  });
}
