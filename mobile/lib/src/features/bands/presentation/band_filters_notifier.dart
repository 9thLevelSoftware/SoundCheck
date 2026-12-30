import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'band_filters_state.dart';

part 'band_filters_notifier.g.dart';

@riverpod
class BandFilters extends _$BandFilters {
  @override
  BandFiltersState build() => const BandFiltersState();

  void toggleGenre(String genre) {
    final genres = List<String>.from(state.genres);
    if (genres.contains(genre)) {
      genres.remove(genre);
    } else {
      genres.add(genre);
    }
    state = state.copyWith(genres: genres);
  }

  void setGenres(List<String> genres) {
    state = state.copyWith(genres: genres);
  }

  void setMinRating(double? rating) {
    state = state.copyWith(minRating: rating);
  }

  void setSortBy(BandSortBy sortBy) {
    state = state.copyWith(sortBy: sortBy);
  }

  void clearAll() {
    state = const BandFiltersState();
  }
}
