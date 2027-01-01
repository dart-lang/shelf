// Copyright (c) 2014, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';

/// A handler that proxies requests to [url].
///
/// To generate the proxy request, this concatenates [url] and [Request.url].
/// This means that if the handler mounted under `/documentation` and [url] is
/// `http://example.com/docs`, a request to `/documentation/tutorials`
/// will be proxied to `http://example.com/docs/tutorials`.
///
/// [url] must be a [String] or [Uri].
///
/// [client] is used internally to make HTTP requests. It defaults to a
/// `dart:io`-based client.
///
/// [proxyName] is used in headers to identify this proxy. It should be a valid
/// HTTP token or a hostname. It defaults to `shelf_proxy`.
Handler proxyHandler(Object url, {http.Client? client, String? proxyName}) {
  Uri uri;
  if (url is String) {
    uri = Uri.parse(url);
  } else if (url is Uri) {
    uri = url;
  } else {
    throw ArgumentError.value(url, 'url', 'url must be a String or Uri.');
  }
  final nonNullClient = client ?? http.Client();
  proxyName ??= 'shelf_proxy';

  return (serverRequest) async {
    // TODO(nweiz): Support WebSocket requests.

    // TODO(nweiz): Handle TRACE requests correctly. See
    // http://www.w3.org/Protocols/rfc2616/rfc2616-sec9.html#sec9.8
    final requestUrl = uri.resolve(serverRequest.url.toString());
    final clientRequest = http.StreamedRequest(serverRequest.method, requestUrl)
      ..followRedirects = false;

    serverRequest.headersAll.forEach((name, values) {
      // The Cookie header is special: multiple cookies are joined with a
      // semicolon and a space, while other headers use a comma.
      // See https://datatracker.ietf.org/doc/html/rfc6265#section-5.4
      clientRequest.headers[name] = values.join(
        name.toLowerCase() == 'cookie' ? '; ' : ', ',
      );
    });
    clientRequest.headers['Host'] = uri.authority;

    // Add a Via header. See
    // http://www.w3.org/Protocols/rfc2616/rfc2616-sec14.html#sec14.45
    _addHeader(
      clientRequest.headers,
      'via',
      '${serverRequest.protocolVersion} $proxyName',
    );

    serverRequest
        .read()
        .forEach(clientRequest.sink.add)
        .catchError(clientRequest.sink.addError)
        .whenComplete(clientRequest.sink.close)
        .ignore();
    final clientResponse = await nonNullClient.send(clientRequest);
    final headers = clientResponse.headers;

    // The Set-Cookie header is special: each cookie must be sent as a separate
    // header, while other headers are forwarded as a single value, since some
    // of them, such as Date, contain commas.
    // See https://datatracker.ietf.org/doc/html/rfc6265#section-3
    final headersAll = <String, List<String>>{
      for (final MapEntry(:key, :value) in headers.entries) key: [value],
    };
    if (clientResponse.headersSplitValues['set-cookie'] case final cookies?) {
      headersAll['set-cookie'] = cookies;
    }

    // Add a Via header. See
    // http://www.w3.org/Protocols/rfc2616/rfc2616-sec14.html#sec14.45
    headersAll.update(
      'via',
      (values) => [...values, '1.1 $proxyName'],
      ifAbsent: () => ['1.1 $proxyName'],
    );

    // Remove the transfer-encoding since the body has already been decoded by
    // [client].
    headersAll.remove('transfer-encoding');

    // If the original response was gzipped, it will be decoded by [client]
    // and we'll have no way of knowing its actual content-length.
    if (headersAll['content-encoding']?.contains('gzip') ?? false) {
      headersAll.remove('content-encoding');
      headersAll.remove('content-length');

      // Add a Warning header. See
      // http://www.w3.org/Protocols/rfc2616/rfc2616-sec13.html#sec13.5.2
      headersAll.update(
        'warning',
        (values) => [...values, '214 $proxyName "GZIP decoded"'],
        ifAbsent: () => ['214 $proxyName "GZIP decoded"'],
      );
    }

    // Make sure the Location header is pointing to the proxy server rather
    // than the destination server, if possible.
    if (clientResponse.isRedirect && headers.containsKey('location')) {
      final location = requestUrl.resolve(headers['location']!).toString();
      if (p.url.isWithin(uri.toString(), location)) {
        headersAll['location'] = [
          '/${p.url.relative(location, from: uri.toString())}',
        ];
      } else {
        headersAll['location'] = [location];
      }
    }

    return Response(
      clientResponse.statusCode,
      body: clientResponse.stream,
      headers: headersAll,
    );
  };
}

// TODO(nweiz): use built-in methods for this when http and shelf support them.
/// Add a header with [name] and [value] to [headers], handling existing headers
/// gracefully.
void _addHeader(Map<String, String> headers, String name, String value) {
  final existing = headers[name];
  headers[name] = existing == null ? value : '$existing, $value';
}
