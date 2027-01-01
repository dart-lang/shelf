// Copyright (c) 2017, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf_static/shelf_static.dart';
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import 'test_util.dart';

void main() {
  setUp(() async {
    await d.file('file.txt', 'contents').create();
    await d.file('random.unknown', 'no clue').create();
  });

  test('serves the file contents', () async {
    final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
    final response = await makeRequest(handler, '/file.txt');
    expect(response.statusCode, equals(HttpStatus.ok));
    expect(response.contentLength, equals(8));
    expect(response.readAsString(), completion(equals('contents')));
  });

  test('serves a 404 for a non-matching URL', () async {
    final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
    final response = await makeRequest(handler, '/foo/file.txt');
    expect(response.statusCode, equals(HttpStatus.notFound));
  });

  test('serves the file contents under a custom URL', () async {
    final handler = createFileHandler(
      p.join(d.sandbox, 'file.txt'),
      url: 'foo/bar',
    );
    final response = await makeRequest(handler, '/foo/bar');
    expect(response.statusCode, equals(HttpStatus.ok));
    expect(response.contentLength, equals(8));
    expect(response.readAsString(), completion(equals('contents')));
  });

  test("serves a 404 if the custom URL isn't matched", () async {
    final handler = createFileHandler(
      p.join(d.sandbox, 'file.txt'),
      url: 'foo/bar',
    );
    final response = await makeRequest(handler, '/file.txt');
    expect(response.statusCode, equals(HttpStatus.notFound));
  });

  group('the content type header', () {
    test('is inferred from the file path', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(handler, '/file.txt');
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.mimeType, equals('text/plain'));
    });

    test("is omitted if it can't be inferred", () async {
      final handler = createFileHandler(p.join(d.sandbox, 'random.unknown'));
      final response = await makeRequest(handler, '/random.unknown');
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.mimeType, isNull);
    });

    test('comes from the contentType parameter', () async {
      final handler = createFileHandler(
        p.join(d.sandbox, 'file.txt'),
        contentType: 'something/weird',
      );
      final response = await makeRequest(handler, '/file.txt');
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.mimeType, equals('something/weird'));
    });
  });

  group('the content range header', () {
    test('is bytes from 0 to 4', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=0-4'},
      );
      expect(response.statusCode, equals(HttpStatus.partialContent));
      expect(
        response.headers,
        containsPair(HttpHeaders.acceptRangesHeader, 'bytes'),
      );
      expect(
        response.headers,
        containsPair(HttpHeaders.contentRangeHeader, 'bytes 0-4/8'),
      );
      expect(response.headers, containsPair('content-length', '5'));
    });

    test('at the end of has overflow from 0 to 9', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=0-9'},
      );
      expect(response.statusCode, equals(HttpStatus.partialContent));
      expect(
        response.headers,
        containsPair(HttpHeaders.acceptRangesHeader, 'bytes'),
      );
      expect(
        response.headers,
        containsPair(HttpHeaders.contentRangeHeader, 'bytes 0-7/8'),
      );
      expect(response.headers, containsPair('content-length', '8'));
    });

    test('at the start of has overflow from 8 to 9', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=8-9'},
      );
      expect(response.headers, containsPair('content-length', '0'));
      expect(
        response.headers,
        containsPair(HttpHeaders.acceptRangesHeader, 'bytes'),
      );
      expect(response.statusCode, HttpStatus.requestedRangeNotSatisfiable);
    });

    test('ignores invalid request with start > end', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=2-1'},
      );
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.contentLength, equals(8));
      expect(response.readAsString(), completion(equals('contents')));
    });

    test('ignores request with start > end', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=2-1'},
      );
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.contentLength, equals(8));
      expect(response.readAsString(), completion(equals('contents')));
    });

    test('ignores request with units other than bytes', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'not-bytes=0-1'},
      );
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.contentLength, equals(8));
      expect(response.readAsString(), completion(equals('contents')));
    });

    test('ignores request with no start or end', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=-'},
      );
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.contentLength, equals(8));
      expect(response.readAsString(), completion(equals('contents')));
    });
    test('rejects request with start overflow', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=99999999999999999999-'},
      );
      expect(
        response.statusCode,
        equals(HttpStatus.requestedRangeNotSatisfiable),
      );
    });

    test('rejects open-ended request with start past EOF', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=8-'},
      );
      expect(
        response.statusCode,
        equals(HttpStatus.requestedRangeNotSatisfiable),
      );
    });

    test('ignores request with end overflow', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=0-99999999999999999999'},
      );
      expect(response.statusCode, equals(HttpStatus.partialContent));
      expect(response.contentLength, equals(8));
    });

    test('ignores request with suffix overflow', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=-99999999999999999999'},
      );
      expect(response.statusCode, equals(HttpStatus.partialContent));
      expect(response.contentLength, equals(8));
    });

    test('ignores request with suffix length 0 (bytes=-0)', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=-0'},
      );
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.headers[HttpHeaders.contentRangeHeader], isNull);
      expect(response.contentLength, equals(8));
      expect(response.readAsString(), completion(equals('contents')));
    });

    test('ignores request with suffix range on empty file', () async {
      await d.file('empty.txt', '').create();
      final handler = createFileHandler(p.join(d.sandbox, 'empty.txt'));
      final response = await makeRequest(
        handler,
        '/empty.txt',
        headers: {'range': 'bytes=-5'},
      );
      expect(response.statusCode, equals(HttpStatus.ok));
      expect(response.headers[HttpHeaders.contentRangeHeader], isNull);
      expect(response.contentLength, equals(0));
      expect(response.readAsString(), completion(isEmpty));
    });

    test('serves last byte for suffix range bytes=-1', () async {
      final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
      final response = await makeRequest(
        handler,
        '/file.txt',
        headers: {'range': 'bytes=-1'},
      );
      expect(response.statusCode, equals(HttpStatus.partialContent));
      expect(
        response.headers[HttpHeaders.contentRangeHeader],
        equals('bytes 7-7/8'),
      );
      expect(response.contentLength, equals(1));
      expect(response.readAsString(), completion(equals('s')));
    });

    group('with an If-Range header', () {
      test('ignores the range if the date does not match', () async {
        final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
        final response = await makeRequest(
          handler,
          '/file.txt',
          headers: {
            'range': 'bytes=0-3',
            'if-range': 'Wed, 01 Jan 2020 00:00:00 GMT',
          },
        );
        expect(response.statusCode, equals(HttpStatus.ok));
        expect(response.headers[HttpHeaders.contentRangeHeader], isNull);
        expect(response.readAsString(), completion(equals('contents')));
      });

      test('serves the range if the date matches Last-Modified', () async {
        final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
        final first = await makeRequest(handler, '/file.txt');
        final response = await makeRequest(
          handler,
          '/file.txt',
          headers: {
            'range': 'bytes=0-3',
            'if-range': first.headers[HttpHeaders.lastModifiedHeader]!,
          },
        );
        expect(response.statusCode, equals(HttpStatus.partialContent));
        expect(
          response.headers[HttpHeaders.contentRangeHeader],
          equals('bytes 0-3/8'),
        );
        expect(response.readAsString(), completion(equals('cont')));
      });

      test('serves the range if a strong ETag matches', () async {
        final handler = createFileHandler(
          p.join(d.sandbox, 'file.txt'),
          generateETag: (file, stat) => '"strong-etag"',
        );
        final response = await makeRequest(
          handler,
          '/file.txt',
          headers: {'range': 'bytes=0-3', 'if-range': '"strong-etag"'},
        );
        expect(response.statusCode, equals(HttpStatus.partialContent));
        expect(response.readAsString(), completion(equals('cont')));
      });

      test('ignores the range if the ETag does not match', () async {
        final handler = createFileHandler(
          p.join(d.sandbox, 'file.txt'),
          generateETag: (file, stat) => '"strong-etag"',
        );
        final response = await makeRequest(
          handler,
          '/file.txt',
          headers: {'range': 'bytes=0-3', 'if-range': '"other-etag"'},
        );
        expect(response.statusCode, equals(HttpStatus.ok));
        expect(response.readAsString(), completion(equals('contents')));
      });

      test('ignores the range for a weak ETag', () async {
        final handler = createFileHandler(p.join(d.sandbox, 'file.txt'));
        final first = await makeRequest(handler, '/file.txt');
        final response = await makeRequest(
          handler,
          '/file.txt',
          headers: {
            'range': 'bytes=0-3',
            'if-range': first.headers[HttpHeaders.etagHeader]!,
          },
        );
        expect(response.statusCode, equals(HttpStatus.ok));
        expect(response.readAsString(), completion(equals('contents')));
      });
    });
  });

  group('throws an ArgumentError for', () {
    test("a file that doesn't exist", () {
      expect(
        () => createFileHandler(p.join(d.sandbox, 'nothing.txt')),
        throwsArgumentError,
      );
    });

    test('an absolute URL', () {
      expect(
        () => createFileHandler(
          p.join(d.sandbox, 'nothing.txt'),
          url: '/foo/bar',
        ),
        throwsArgumentError,
      );
    });
  });
}
