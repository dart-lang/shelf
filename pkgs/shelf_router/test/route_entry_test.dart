// Copyright 2019 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'package:shelf_router/src/router_entry.dart' show RouterEntry;
import 'package:test/test.dart';

void main() {
  void testPattern(
    String pattern, {
    String? description,
    Map<String, Map<String, String>> match = const {},
    List<String> notMatch = const [],
  }) {
    group(description ?? 'RouterEntry: "$pattern"', () {
      final r = RouterEntry('GET', pattern, () => null);
      for (final e in match.entries) {
        test('Matches "${e.key}"', () {
          expect(r.match(e.key), equals(e.value));
        });
      }
      for (final v in notMatch) {
        test('NotMatch "$v"', () {
          expect(r.match(v), isNull);
        });
      }
    });
  }

  testPattern('/hello', match: {'/hello': {}}, notMatch: ['/not-hello', '/']);

  // A route with no parameters is matched by string equality rather than by
  // executing its pattern, so regex metacharacters in the route must still be
  // treated as literal text: `.` may not act as a wildcard, `+` may not repeat,
  // and `(...)` may not capture.
  testPattern(
    '/files/report.v1+final(draft)',
    match: {'/files/report.v1+final(draft)': {}},
    notMatch: [
      '/files/reportXv1+final(draft)',
      '/files/report.v11+final(draft)',
      '/files/report.v1+finaldraft',
      '/files/report.v1+final(draft)/',
      '/files/report.v1+final(draft)x',
      'files/report.v1+final(draft)',
    ],
  );

  testPattern(
    r'/user/<user>/groups/<group|\d+>',
    match: {
      '/user/jonasfj/groups/42': {'user': 'jonasfj', 'group': '42'},
      '/user/jonasfj/groups/0': {'user': 'jonasfj', 'group': '0'},
      '/user/123/groups/101': {'user': '123', 'group': '101'},
    },
    notMatch: [
      '/user/',
      '/user/jonasfj/groups/5-3',
      '/user/jonasfj/test/groups/5',
      '/user/jonasfjtest/groups/4/',
      '/user/jonasfj/groups/',
      '/not-hello',
      '/',
    ],
  );

  testPattern(
    '/<name>',
    match: {
      '/alice': {'name': 'alice'},
      '/a.b': {'name': 'a.b'},
      '/a\nb': {'name': 'a\nb'},
    },
    notMatch: ['', '/', 'alice', '/alice/', '//alice'],
  );

  testPattern(
    '/files/image_<id>.png',
    match: {
      '/files/image_42.png': {'id': '42'},
      '/files/image_image_1.png.png': {'id': 'image_1.png'},
    },
    notMatch: [
      '/files/image_.png',
      '/files/other_42.png',
      '/files/image_42.jpg',
      '/files/image_1/2.png',
    ],
  );

  testPattern(
    '/users/<id>/',
    match: {
      '/users/42/': {'id': '42'},
    },
    notMatch: ['/users/42', '/users//', '/users/42//'],
  );

  testPattern(
    '//<a>//<b>',
    match: {
      '//x//y': {'a': 'x', 'b': 'y'},
    },
    notMatch: ['/x/y', '///y', '//x///'],
  );

  testPattern(
    '/files/<name>.<ext>',
    match: {
      '/files/a.b': {'name': 'a', 'ext': 'b'},
      '/files/archive.tar.gz': {'name': 'archive.tar', 'ext': 'gz'},
      '/files/...a': {'name': '..', 'ext': 'a'},
    },
    notMatch: [
      '/files/.gz',
      '/files/a.',
      '/files/ab.',
      '/files/ab',
      '/files/abc',
      '/files/a.b/',
      '/files/a.b/c',
      '/other/a.b',
    ],
  );

  testPattern(
    '/d/<a>-<b>-<c>',
    match: {
      '/d/1-2-3': {'a': '1', 'b': '2', 'c': '3'},
      '/d/1-2-3-4': {'a': '1-2', 'b': '3', 'c': '4'},
    },
    notMatch: [
      '/d/1-2',
      '/d/1--2',
      '/d/1--23',
      '/d/-1-2',
      '/d/-1-23',
      '/d/1-2-',
      '/d/1-23-',
      '/d/1-2-3/',
    ],
  );

  testPattern(
    '/lib/lib<name>-<major>.<minor>.so',
    match: {
      '/lib/liba-1.2.so': {'name': 'a', 'major': '1', 'minor': '2'},
      '/lib/libfoo-bar-1.2.3.so': {
        'name': 'foo-bar',
        'major': '1.2',
        'minor': '3',
      },
    },
    notMatch: [
      '/lib/othera-1.2.so',
      '/lib/lib-1.2.so',
      '/lib/lib-11.2.so',
      '/lib/liba-.2.so',
      '/lib/liba-.22.so',
      '/lib/liba-1..so',
      '/lib/liba-11..so',
    ],
  );

  testPattern(
    '/test/<a>--<b>',
    match: {
      '/test/a--b': {'a': 'a', 'b': 'b'},
      '/test/a----b': {'a': 'a--', 'b': 'b'},
      '/test/---b': {'a': '-', 'b': 'b'},
      '/test/a---': {'a': 'a', 'b': '-'},
    },
    notMatch: [
      '/test/a-b',
      '/test/a-bc',
      '/test/--b',
      '/test/--bc',
      '/test/a--',
      '/test/ab--',
    ],
  );

  testPattern(
    '/test/<a>aba<b>',
    match: {
      '/test/xabababy': {'a': 'xab', 'b': 'by'},
    },
    notMatch: ['/test/xaby', '/test/ababy', '/test/xaba', '/test/xxaba'],
  );

  testPattern(
    '/test/<a><b><c><d>Z',
    match: {
      '/test/abcdZ': {'a': 'a', 'b': 'b', 'c': 'c', 'd': 'd'},
      '/test/abcdefZ': {'a': 'abc', 'b': 'd', 'c': 'e', 'd': 'f'},
    },
    notMatch: ['/test/abcZ', '/test/abcdZ!', '/test/abcd'],
  );

  testPattern(
    '/files/<name>.(v1)+<ext>',
    match: {
      '/files/a.(v1)+txt': {'name': 'a', 'ext': 'txt'},
    },
    notMatch: ['/files/aX(v1)+txt', '/files/av1txt'],
  );

  testPattern(
    '/<a>-<b>-<a>',
    description: 'duplicate parameter names keep last value',
    match: {
      '/1-2-3': {'a': '3', 'b': '2'},
    },
  );

  testPattern(
    '/<first><second>',
    description: 'adjacent parameters split UTF-16 code units like RegExp',
    match: {
      '/😀': {'first': '\uD83D', 'second': '\uDE00'},
    },
  );

  testPattern(
    r'/users/<id|\d+>/files/<name>.<ext>',
    match: {
      '/users/42/files/archive.tar.gz': {
        'id': '42',
        'name': 'archive.tar',
        'ext': 'gz',
      },
    },
    notMatch: [
      '/users/abc/files/a.b',
      '/users/42/files/ab',
      '/users/42/files/a.b/',
      '/users/42/other/a.b',
    ],
  );

  // A route with a custom expression is matched as a whole by a single RegExp,
  // so a lookaround in the expression can see the rest of the path.
  testPattern(
    '/<lang|(?!api/)[a-z]+>/<page>',
    description: 'lookahead sees the following segment',
    match: {
      '/apis/x': {'lang': 'apis', 'page': 'x'},
    },
    notMatch: ['/api/x'],
  );

  testPattern(
    r'/<section>/<id|(?<=v1/)\d+>',
    description: 'lookbehind sees the preceding segment',
    match: {
      '/v1/42': {'section': 'v1', 'id': '42'},
    },
    notMatch: ['/v2/42'],
  );

  test('matches long adjacent default parameters', () {
    final entry = RouterEntry('GET', '/test/<a><b><c><d>Z', () {});
    expect(entry.match('/test/${'a' * 2000}Z'), {
      'a': 'a' * 1997,
      'b': 'a',
      'c': 'a',
      'd': 'a',
    });
  });

  // Input lengths below would exceed the test timeout under polynomial
  // backtracking, verifying linear-time matching without flaky timing checks.
  test('rejects long adjacent default parameters without backtracking', () {
    final entry = RouterEntry('GET', '/test/<a><b><c><d>Z', () {});
    expect(entry.match('/test/${'a' * 2000}Z!'), isNull);
  });

  test('rejects long hyphen-separated parameters without backtracking', () {
    final entry = RouterEntry('GET', '/test/<a>-<b>-<c>-<d>Z', () {});
    expect(entry.match('/test/${'a-' * 2000}aZ!'), isNull);
  });

  test('rejects long path with misordered delimiter without backtracking', () {
    final entry = RouterEntry('GET', '/test/<a>-<b>-<c>.<d>', () {});
    expect(entry.match('/test/a.${'a-' * 2000}a'), isNull);
  });

  test('rejects long 3-parameter path with trailing slash', () {
    final entry = RouterEntry('GET', '/d/<year>-<month>-<day>', () {});
    expect(entry.match('/d/${'a-' * 3000}/'), isNull);
  });

  test('non-capture regex only', () {
    expect(
      () => RouterEntry('GET', '/users/<user|([^]*)>/info', () {}),
      throwsA(
        isArgumentError.having(
          (e) => e.message,
          'message',
          'expression for "user" is capturing',
        ),
      ),
    );
  });

  test('invalid custom regex throws FormatException', () {
    expect(
      () => RouterEntry('GET', '/users/<id|[>', () {}),
      throwsFormatException,
    );
  });
}
