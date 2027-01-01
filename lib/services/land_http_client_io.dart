import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'land_http_client.dart';

http.Client createPlatformLandHttpClient() {
  final normal = http.Client();
  // Respect mocked clients used by tests.
  if (normal is! IOClient || HttpOverrides.current != null) return normal;
  return _LandHttpClient(normal);
}

/// Creates a TLS-verified client that tolerates whitespace before the colon
/// in response header names. Used directly by socket-level tests.
@visibleForTesting
http.Client createCompatibleLandHttpClient() => IOClient(_compatibleIo());

HttpClient _compatibleIo() {
  final client = HttpClient();
  client.connectionFactory = (Uri url, String? proxyHost, int? proxyPort) async {
    if (proxyHost != null || proxyPort != null) {
      throw const HttpException('Proxy connections are not supported');
    }
    final Future<Socket> socket;
    final void Function() cancel;
    if (url.scheme == 'https') {
      final task = await SecureSocket.startConnect(url.host, url.port);
      socket = task.socket;
      cancel = task.cancel;
    } else {
      final task = await Socket.startConnect(url.host, url.port);
      socket = task.socket;
      cancel = task.cancel;
    }
    return ConnectionTask.fromSocket<Socket>(
      socket.then<Socket>((s) => _HeaderFixingSocket(s)),
      cancel,
    );
  };
  return client;
}

class _LandHttpClient extends http.BaseClient {
  _LandHttpClient(this._normal);

  final http.Client _normal;
  final Set<String> _compatibleHosts = {'www.gov.nl.ca'};
  http.Client? _compatible;
  bool _closed = false;

  Future<http.StreamedResponse> _sendCompatible(http.BaseRequest request) {
    if (_closed) {
      throw http.ClientException('Client is already closed.', request.url);
    }
    final compatible = _compatible ??= IOClient(_compatibleIo());
    request.persistentConnection = false;
    return compatible.send(request);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    for (final name in request.headers.keys) {
      if (!isValidHttpHeaderName(name)) {
        throw http.ClientException(
          'Invalid request header name: $name',
          request.url,
        );
      }
    }
    if (_compatibleHosts.contains(request.url.host)) {
      return _sendCompatible(request);
    }
    try {
      return await _normal.send(request);
    } on http.ClientException catch (e) {
      final badHeader =
          e.message.contains('Invalid header field name, with 32') ||
          e.message.contains('Invalid header field name, with 9');
      if (!badHeader || request.method != 'GET' || _closed) rethrow;
      final retry = http.Request('GET', request.url)
        ..headers.addAll(request.headers)
        ..followRedirects = request.followRedirects
        ..maxRedirects = request.maxRedirects;
      final response = await _sendCompatible(retry);
      _compatibleHosts.add(request.url.host);
      return response;
    }
  }

  @override
  void close() {
    _closed = true;
    _normal.close();
    _compatible?.close();
    super.close();
  }
}

/// Rewrites only response headers. Each compatible connection carries one
/// response, marked Connection: close, so body bytes pass through unchanged.
class _HeaderNormalizer {
  final List<int> _pending = [];
  bool _inHeaders = true;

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
    if (!isValidHttpHeaderName(trimmed)) return line;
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
        if (_pending.length > 128 * 1024) {
          out.addAll(_pending);
          _pending.clear();
          _inHeaders = false;
        }
        break;
      }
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
      out.addAll(latin1.encode(fixed.join('\r\n') + '\r\n\r\n'));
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
          final out = normalizer.add(data);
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
