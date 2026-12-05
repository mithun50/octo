/// What kind of failure an InnerTube or stream request ended in, shared by
/// the retry policy, the stream resolver and the pages' offline state.
library;

import 'dart:async' show TimeoutException;
import 'dart:io' show HttpException, IOException, SocketException;

import 'package:dio/dio.dart';

/// Whether [error] means the request got no HTTP answer: no connection, a
/// timeout, or the connection dropping mid-request.
///
/// On Android requests go through Cronet, whose failures reach Dio as
/// `DioExceptionType.unknown` wrapping a `package:http` `ClientException`
/// (`NetworkException`), not an [IOException]. So an unknown Dio failure
/// with no response counts as a transport failure unless its cause is a
/// decoding error ([FormatException]), which means an answer did arrive.
bool isTransportFailure(Object error) {
  if (error is SocketException || error is HttpException) return true;
  if (error is TimeoutException) return true;
  if (error is! DioException) return false;
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.connectionError:
      return true;
    case DioExceptionType.unknown:
      if (error.response != null) return false;
      final cause = error.error;
      if (cause is IOException || cause is TimeoutException) return true;
      return cause is Exception && cause is! FormatException;
    default:
      // HTTP error answers, bad certificates, cancellations, and anything a
      // newer Dio adds: an answer arrived, or retrying would not help.
      return false;
  }
}

/// Whether [error] is a timeout (as opposed to no connection at all).
bool isTimeoutFailure(Object error) {
  if (error is TimeoutException) return true;
  if (error is! DioException) return false;
  return switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout => true,
    DioExceptionType.unknown => error.error is TimeoutException,
    _ => false,
  };
}

/// The HTTP status [error] carries, if it is an HTTP error answer.
int? httpStatusOf(Object error) =>
    error is DioException ? error.response?.statusCode : null;

/// HTTP statuses worth asking again after a pause: request timeout, rate
/// limit and server errors (except 501, which will not change).
bool isTransientStatus(int status) =>
    status == 408 || status == 429 || (status >= 500 && status <= 599 && status != 501);

/// The `Retry-After` delay of a 429 or 503 answer, when it gives one in
/// seconds.
Duration? retryAfterOf(Object error) {
  if (error is! DioException) return null;
  final value = error.response?.headers.value('retry-after');
  final seconds = value == null ? null : int.tryParse(value.trim());
  return seconds == null || seconds < 0 ? null : Duration(seconds: seconds);
}
