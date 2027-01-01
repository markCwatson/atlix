import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'land_http_client.dart';

const Duration _connectionTimeout = Duration(seconds: 10);
const Duration _defaultRequestTimeout = Duration(seconds: 20);
const int _defaultMaxResponseBytes = 16 * 1024 * 1024;

bool _isNlEndpoint(Uri url) =>
    url.scheme == 'https' && url.host == 'www.gov.nl.ca' && url.port == 443;

http.Client createPlatformLandHttpClient() {
  final normal = http.Client();
  // Respect mocked clients used by tests.
  if (normal is! IOClient || HttpOverrides.current != null) return normal;
  return _LandHttpClient(normal, allowed: _isNlEndpoint);
}

/// Creates a TLS-verified client that tolerates whitespace before the colon
/// in response header names. Used directly by socket-level tests.
@visibleForTesting
http.Client createCompatibleLandHttpClient({
  Uri? testEndpoint,
  Duration requestTimeout = _defaultRequestTimeout,
  int maxResponseBytes = _defaultMaxResponseBytes,
}) {
  if (testEndpoint == null) {
    return IOClient(_compatibleIo(allowed: _isNlEndpoint));
  }
  return _LandHttpClient(
    http.Client(),
    allowed: (url) =>
        url.scheme == testEndpoint.scheme &&
        url.host == testEndpoint.host &&
        url.port == testEndpoint.port,
    requestTimeout: requestTimeout,
    maxResponseBytes: maxResponseBytes,
  );
}

HttpClient _compatibleIo({
  required bool Function(Uri) allowed,
  void Function(Socket)? onSocket,
}) {
  final client = HttpClient()
    ..connectionTimeout = _connectionTimeout
    ..idleTimeout = const Duration(seconds: 5);
  client.connectionFactory = (Uri url, String? proxyHost, int? proxyPort) async {
    if (proxyHost != null || proxyPort != null) {
      throw const HttpException('Proxy connections are not supported');
    }
    final Future<Socket> socket;
    final void Function() cancel;
    if (url.scheme == 'https') {
      // Default certificate and hostname verification remains enabled.
      final task = await SecureSocket.startConnect(url.host, url.port);
      socket = task.socket;
      cancel = task.cancel;
    } else if (url.scheme == 'http') {
      final task = await Socket.startConnect(url.host, url.port);
      socket = task.socket;
      cancel = task.cancel;
    } else {
      throw const HttpException('Unsupported URL scheme');
    }
    return ConnectionTask.fromSocket<Socket>(
      socket.then<Socket>((s) {
        onSocket?.call(s);
        // A redirect to any other destination keeps Dart's strict parser.
        return allowed(url) ? _HeaderFixingSocket(s) : s;
      }),
      cancel,
    );
  };
  return client;
}

class _LandHttpClient extends http.BaseClient {
  _LandHttpClient(
    this._normal, {
    required this.allowed,
    this.requestTimeout = _defaultRequestTimeout,
    this.maxResponseBytes = _defaultMaxResponseBytes,
  });

  final http.Client _normal;
  final bool Function(Uri) allowed;
  final Duration requestTimeout;
  final int maxResponseBytes;
  final Set<HttpClient> _active = {};
  bool _closed = false;

  Future<http.StreamedResponse> _sendCompatible(http.BaseRequest request) async {
    if (_closed) {
      throw http.ClientException('Client is already closed.', request.url);
    }
    request.finalize();

    // Each compatible response closes its connection. A separate client lets
    // one failed request be aborted without interrupting other requests.
    final sockets = <Socket>{};
    var finished = false;
    final io = _compatibleIo(
      allowed: allowed,
      onSocket: (socket) {
        if (finished) {
          socket.destroy();
        } else {
          sockets.add(socket);
        }
      },
    );
    _active.add(io);
    final client = IOClient(io);
    final result = Completer<http.StreamedResponse>();
    StreamSubscription<List<int>>? subscription;

    void fail(Object error, [StackTrace? stack]) {
      if (!result.isCompleted) result.completeError(error, stack);
    }

    final timer = Timer(requestTimeout, () {
      fail(
        http.ClientException(
          'Land service request timed out.',
          request.url,
        ),
      );
    });

    Future<void> run() async {
      try {
        final copy = http.Request('GET', request.url)
          ..headers.addAll(request.headers)
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..persistentConnection = false;
        final response = await client.send(copy);
        if (result.isCompleted || finished) {
          unawaited(response.stream.listen(null).cancel());
          return;
        }
        http.ClientException tooLarge() => http.ClientException(
          'Land service response exceeds $maxResponseBytes bytes.',
          request.url,
        );
        if ((response.contentLength ?? 0) > maxResponseBytes) {
          unawaited(response.stream.listen(null).cancel());
          fail(tooLarge());
          return;
        }
        final bytes = BytesBuilder(copy: false);
        subscription = response.stream.listen(
          (chunk) {
            if (result.isCompleted) return;
            if (bytes.length + chunk.length > maxResponseBytes) {
              fail(tooLarge());
              return;
            }
            bytes.add(chunk);
          },
          onError: (Object error, StackTrace stack) => fail(error, stack),
          onDone: () {
            if (result.isCompleted) return;
            final data = bytes.takeBytes();
            result.complete(
              http.StreamedResponse(
                Stream<List<int>>.value(data),
                response.statusCode,
                contentLength: data.length,
                request: request,
                headers: response.headers,
                isRedirect: response.isRedirect,
                persistentConnection: false,
                reasonPhrase: response.reasonPhrase,
              ),
            );
          },
        );
      } catch (error, stack) {
        fail(error, stack);
      }
    }

    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(
        abortTrigger.then((_) {
          fail(http.RequestAbortedException(request.url));
        }),
      );
    }

    unawaited(run());
    try {
      return await result.future;
    } finally {
      finished = true;
      timer.cancel();
      final sub = subscription;
      if (sub != null) {
        try {
          await sub.cancel();
        } catch (_) {}
      }
      _active.remove(io);
      client.close();
      for (final socket in sockets) {
        socket.destroy();
      }
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) {
      throw http.ClientException('Client is already closed.', request.url);
    }
    for (final name in request.headers.keys) {
      if (!isValidHttpHeaderName(name)) {
        throw http.ClientException(
          'Invalid request header name: $name',
          request.url,
        );
      }
    }
    if (request.method == 'GET' && allowed(request.url)) {
      return _sendCompatible(request);
    }
    return _normal.send(request);
  }

  @override
  void close() {
    _closed = true;
    _normal.close();
    for (final client in _active) {
      client.close(force: true);
    }
    _active.clear();
    super.close();
  }
}

/// Rewrites only response headers. Each compatible connection carries one
/// response, marked Connection: close, so body bytes pass through unchanged.
class _HeaderNormalizer {
  final List<int> _pending = [];
  bool _inHeaders = true;
  int _headerBytes = 0;
  static const int maxHeaderBytes = 64 * 1024;

  Never _tooLarge() =>
      throw const HttpException('Land service response headers are too large.');

  static final RegExp _end = RegExp(r'\r?\n\r?\n');

  static String _normalizeLine(String line) {
    final colon = line.indexOf(':');
    if (colon <= 0) return line;
    final name = line.substring(0, colon);
    var end = name.length;
    while (end > 0 &&
        (name.codeUnitAt(end - 1) == 32 || name.codeUnitAt(end - 1) == 9)) {
      end--;
    }
    if (end == name.length) return line;
    final trimmed = name.substring(0, end);
    // Only the field observed from the NL server is repaired. In particular,
    // malformed framing headers remain subject to Dart's strict parser.
    if (trimmed.toLowerCase() != 'cache-control') return line;
    return trimmed + line.substring(colon);
  }

  List<int> add(Uint8List chunk) {
    if (!_inHeaders) return chunk;
    _pending.addAll(chunk);
    final out = <int>[];
    while (_inHeaders) {
      final s = latin1.decode(_pending);
      final match = _end.firstMatch(s);
      if (match == null) {
        if (_headerBytes + _pending.length > maxHeaderBytes) _tooLarge();
        break;
      }
      _headerBytes += match.end;
      if (_headerBytes > maxHeaderBytes) _tooLarge();
      final lines = s
          .substring(0, match.start)
          .split('\n')
          .map((l) => l.endsWith('\r') ? l.substring(0, l.length - 1) : l)
          .toList();
      final rest = _pending.sublist(match.end);
      final status = RegExp(
        r'^HTTP/[0-9]+\.[0-9]+ ([0-9]{3})',
      ).firstMatch(lines.first);
      final code = status == null ? null : int.parse(status.group(1)!);
      final interim = code != null && code >= 100 && code < 200 && code != 101;
      final fixed = <String>[lines.first];
      for (final line in lines.skip(1)) {
        final normalized = _normalizeLine(line);
        if (!interim && normalized.toLowerCase().startsWith('connection:')) {
          continue;
        }
        fixed.add(normalized);
      }
      if (!interim) {
        fixed.add('Connection: close');
        _inHeaders = false;
      }
      out.addAll(latin1.encode([...fixed, '', ''].join('\r\n')));
      _pending
        ..clear()
        ..addAll(rest);
      if (!_inHeaders) {
        out.addAll(_pending);
        _pending.clear();
      }
    }
    return out;
  }

  List<int> drain() {
    final rest = List<int>.of(_pending);
    _pending.clear();
    return rest;
  }
}

class _HeaderFixingSocket extends Stream<Uint8List> implements Socket {
  _HeaderFixingSocket(this._socket) {
    final normalizer = _HeaderNormalizer();
    _incoming = _socket.transform(
      StreamTransformer<Uint8List, Uint8List>.fromHandlers(
        handleData: (data, sink) {
          if (_headerFailed) return;
          final List<int> out;
          try {
            out = normalizer.add(data);
          } on HttpException catch (e, stack) {
            _headerFailed = true;
            sink.addError(e, stack);
            sink.close();
            _socket.destroy();
            return;
          }
          if (out.isNotEmpty) {
            sink.add(out is Uint8List ? out : Uint8List.fromList(out));
          }
        },
        handleError: (Object error, StackTrace stack, sink) {
          sink.addError(error, stack);
        },
        handleDone: (sink) {
          final rest = normalizer.drain();
          if (rest.isNotEmpty) sink.add(Uint8List.fromList(rest));
          sink.close();
        },
      ),
    );
  }

  final Socket _socket;
  late final Stream<Uint8List> _incoming;
  bool _headerFailed = false;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _incoming.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Encoding get encoding => _socket.encoding;
  @override
  set encoding(Encoding value) => _socket.encoding = value;
  @override
  void write(Object? obj) => _socket.write(obj);
  @override
  void writeln([Object? obj = '']) => _socket.writeln(obj);
  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);
  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);
  @override
  void add(List<int> bytes) => _socket.add(bytes);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _socket.addStream(stream);
  @override
  void destroy() => _socket.destroy();
  @override
  Future<void> flush() => _socket.flush();
  @override
  Future<void> close() => _socket.close();
  @override
  Future<void> get done => _socket.done;
  @override
  int get port => _socket.port;
  @override
  InternetAddress get address => _socket.address;
  @override
  int get remotePort => _socket.remotePort;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
}
