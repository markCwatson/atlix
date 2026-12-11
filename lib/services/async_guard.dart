import 'dart:async';

/// Awaits [future] for at most [timeout].
///
/// Returns the value, or `null` if the future throws or does not complete in
/// time. [onError] receives the error (a [TimeoutException] on timeout) so the
/// caller can log it. Used to keep platform-channel calls (e.g. Mapbox camera
/// queries on Android) from silently stalling a user action forever.
Future<T?> awaitOrNull<T>(
  Future<T> future,
  Duration timeout, {
  void Function(Object error)? onError,
}) async {
  try {
    return await future.timeout(timeout);
  } catch (e) {
    onError?.call(e);
    return null;
  }
}
