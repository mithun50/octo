import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';

/// The Dio used for InnerTube and stream probes in production.
///
/// On Android requests go through Cronet ([NativeAdapter]), falling back to
/// `dart:io` when the device has no enabled Cronet provider. Everywhere else
/// (tests, desktop) the default `dart:io` adapter is used.
Dio createMusicDio({
  Duration connectTimeout = const Duration(seconds: 30),
  Duration receiveTimeout = const Duration(seconds: 60),
}) {
  final dio = Dio(
    BaseOptions(connectTimeout: connectTimeout, receiveTimeout: receiveTimeout),
  );
  if (Platform.isAndroid) {
    dio.httpClientAdapter = NativeAdapter(
      createFallbackAdapter: (_, _) => IOHttpClientAdapter(),
    );
  }
  return dio;
}
