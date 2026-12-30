import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';

import '../../../core/api/dio_client.dart';
import '../../../core/error/failures.dart';
import '../domain/band.dart';

/// Wishlist API — mirrors `GET/POST/DELETE /api/wishlist`.
class WishlistRepository {
  WishlistRepository({required DioClient dioClient}) : _dioClient = dioClient;

  final DioClient _dioClient;

  Failure _mapError(Object e) {
    if (e is Failure) return e;
    if (e is DioException) return DioClient.handleDioError(e);
    return unexpectedFailure(e);
  }

  Future<Either<Failure, bool>> isWishlisted(String bandId) async {
    try {
      final response = await _dioClient.get(
        '/wishlist/status',
        queryParameters: {'bandId': bandId},
      );
      final data = response.data['data'] as Map<String, dynamic>?;
      return Right(data?['isWishlisted'] as bool? ?? false);
    } catch (e) {
      return Left(_mapError(e));
    }
  }

  Future<Either<Failure, void>> add(String bandId) async {
    try {
      await _dioClient.post('/wishlist', data: {'bandId': bandId});
      return const Right(null);
    } catch (e) {
      return Left(_mapError(e));
    }
  }

  Future<Either<Failure, void>> removeByBandId(String bandId) async {
    try {
      await _dioClient.delete('/wishlist', queryParameters: {'bandId': bandId});
      return const Right(null);
    } catch (e) {
      return Left(_mapError(e));
    }
  }

  /// The saved bands, most recently added first.
  Future<Either<Failure, List<WishlistItem>>> getPage(
    int page, {
    required int limit,
  }) async {
    try {
      final response = await _dioClient.get(
        '/wishlist',
        queryParameters: {'page': page, 'limit': limit},
      );
      final items = response.data['data']['items'] as List<dynamic>;
      return Right([
        for (final item in items)
          WishlistItem.fromJson(item as Map<String, dynamic>),
      ]);
    } catch (e) {
      return Left(_mapError(e));
    }
  }

  /// Turn alerts about nearby shows of a saved band on or off.
  Future<Either<Failure, void>> setAlerts(
    String bandId, {
    required bool enabled,
  }) async {
    try {
      await _dioClient.patch(
        '/wishlist/$bandId/notify',
        data: {'notifyWhenNearby': enabled},
      );
      return const Right(null);
    } catch (e) {
      return Left(_mapError(e));
    }
  }
}

class WishlistItem {
  const WishlistItem({required this.band, required this.alertsEnabled});

  factory WishlistItem.fromJson(Map<String, dynamic> json) => WishlistItem(
    band: Band.fromJson(json['band'] as Map<String, dynamic>),
    alertsEnabled: json['notifyWhenNearby'] as bool,
  );

  final Band band;
  final bool alertsEnabled;
}
