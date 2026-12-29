import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/api/dio_client.dart';
import 'package:soundcheck_flutter/src/features/profile/data/profile_repository.dart';

void main() {
  test('sends the photo under the name and type the API accepts', () async {
    final dir = await Directory.systemTemp.createTemp('profile_image');
    addTearDown(() => dir.delete(recursive: true));
    final photo = await File('${dir.path}/me.PNG').writeAsBytes([1, 2, 3]);
    final client = _UploadClient();

    final result = await ProfileRepository(
      dioClient: client,
    ).uploadProfileImage(photo.path);

    expect(result.getOrElse(() => ''), 'https://cdn.example.com/me.png');
    final part = client.sent!.files.single;
    expect(part.key, 'profileImage');
    expect(part.value.contentType.toString(), 'image/png');
  });
}

class _UploadClient extends DioClient {
  _UploadClient() : super(secureStorage: const FlutterSecureStorage());

  FormData? sent;

  @override
  Future<Response> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    sent = data as FormData;
    return Response(
      requestOptions: RequestOptions(path: path),
      data: {
        'data': {'imageUrl': 'https://cdn.example.com/me.png'},
      },
    );
  }
}
