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

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:shelf/shelf.dart';

/// Check if the [regexp] is non-capturing.
bool _isNoCapture(String regexp) {
  // Construct a new regular expression matching anything containing regexp,
  // then match with empty-string and count number of groups.
  return RegExp('^(?:$regexp)|.*\$').firstMatch('')!.groupCount == 0;
}

/// A single slash-free route segment containing only literal text and
/// non-regex parameters.
///
/// For example:
/// `'lib<name>.so'` => `_SegmentPattern(['lib', '.so'])` (`_minLength == 7`)
/// `'<name>.<ext>'` => `_SegmentPattern(['', '.', ''])` (`_minLength == 3`)
final class _SegmentPattern {
  final List<String> _literals;
  final int _minLength;

  int get _paramCount => _literals.length - 1;

  _SegmentPattern(this._literals)
    : _minLength = _literals.fold(
        _literals.length - 1,
        (sum, literal) => sum + literal.length,
      );

  /// Matches [segment] and returns captured parameter values in order (an empty
  /// list when [_paramCount] is 0), or `null` on mismatch.
  ///
  /// Each parameter matches at least one character. Scans separators from right
  /// to left, placing each at the rightmost valid index so earlier parameters
  /// capture as much of [segment] as possible (left-to-right greedy capture).
  ///
  /// For example, `'foo<name>.<ext>'` =>
  /// `_SegmentPattern(['foo', '.', '']).match('foobar.tar.gz')`:
  ///
  /// ```text
  /// index:  0  1  2  3  4  5  6  7  8  9 10 11 12
  /// char:   f  o  o  b  a  r  .  t  a  r  .  g  z  (length 13)
  ///
  /// 1. Setup:
  ///    _minLength = 6 (literals + 1 char for each parameter)
  ///    prefix = 'foo'
  ///    suffix = ''
  ///    minStart = 'foo'.length + 1 = 4 (reserves 1 character for <name>)
  ///    cursor = 13 - ''.length (suffix length) = 13
  ///    captures = ['', '']
  /// 2. Loop i = 1 (_paramCount is 2):
  ///    separator = _literals[1] ('.')
  ///    maxStart = cursor - 1 - '.'.length = 11
  ///       (reserves 1 character for <ext> and '.')
  ///    lastIndexOf('.', 11) = 10
  ///    captures[1] = segment.substring(10 + '.'.length = 11, 13) = 'gz'
  /// 3. Finish:
  ///    captures[0] = segment.substring('foo'.length = 3, 10) = 'bar.tar'
  /// ```
  List<String>? match(String segment) {
    if (segment.length < _minLength) return null;
    final prefix = _literals.first;
    if (_paramCount == 0) return segment == prefix ? const [] : null;
    if (!segment.startsWith(prefix)) return null;
    final suffix = _literals.last;
    if (!segment.endsWith(suffix)) return null;
    final minStart = prefix.length + 1;
    var cursor = segment.length - suffix.length;
    final captures = List<String>.filled(_paramCount, '');
    for (var i = _paramCount - 1; i >= 1; i--) {
      final separator = _literals[i];
      final maxStart = cursor - 1 - separator.length;
      if (maxStart < minStart) return null;
      final position = separator.isEmpty
          ? maxStart
          : segment.lastIndexOf(separator, maxStart);
      if (position < minStart) return null;
      captures[i] = segment.substring(position + separator.length, cursor);
      cursor = position;
    }
    captures[0] = segment.substring(prefix.length, cursor);
    return captures;
  }
}

/// Entry in the router.
///
/// This class implements the logic for matching the path pattern.
///
/// There are two independent code paths, one for routes with custom regular
/// expressions and one for routes without them.
///
/// For example:
///
/// ```text
/// '/hello' =>
///   _routePattern = null
///   _segments = []
///
/// '/files/<name>.<ext>' =>
///   _routePattern = null
///   _segments = [
///     _SegmentPattern(['files']),
///     _SegmentPattern(['', '.', '']),
///   ]
///
/// r'/users/<id|\d+>/<name>.<ext>' =>
///   _routePattern = RegExp(r'^/users/(\d+)/([^/]+)\.([^/]+)$')
///   _segments = []
/// ```
@internal
final class RouterEntry {
  /// Internal index used by Trie to maintain routing priority.
  final int trieIndex;

  /// Pattern for parsing the route pattern
  static final RegExp _parser = RegExp(r'([^<]*)(?:<([^>|]+)(?:\|([^>]*))?>)?');

  final String verb, route;
  final Function _handler;
  final Middleware _middleware;

  /// Expression that the request path must match, or `null` if no parameter in
  /// the route has a custom `<name|REGEXP>` expression.
  ///
  /// This also captures any parameters in the route pattern.
  final RegExp? _routePattern;

  /// The slash-separated segments of the route after its leading slash.
  ///
  /// Empty unless the route has parameters and [_routePattern] is `null`.
  final List<_SegmentPattern> _segments;

  /// Names for the parameters in the route pattern.
  final List<String> _params;

  /// List of parameter names in the route pattern.
  List<String> get params => _params.toList(); // exposed for using generator.

  RouterEntry._(
    this.verb,
    this.route,
    this._handler,
    this._middleware,
    this._routePattern,
    this._segments,
    this._params,
    this.trieIndex,
  );

  factory RouterEntry(
    String verb,
    String route,
    Function handler, {
    Middleware? middleware,
    int trieIndex = 0,
  }) {
    middleware = middleware ?? ((Handler fn) => fn);

    if (!route.startsWith('/')) {
      throw ArgumentError.value(
        route,
        'route',
        'expected route to start with a slash',
      );
    }

    final params = <String>[];
    var pattern = '';
    // The literal pieces of each slash-separated segment, as taken by
    // [_SegmentPattern]. The first is the empty text before the leading slash.
    final segmentLiterals = <List<String>>[
      [''],
    ];
    var hasCustomExpression = false;
    for (final match in _parser.allMatches(route)) {
      final literal = match[1]!;
      pattern += RegExp.escape(literal);
      final literalParts = literal.split('/');
      segmentLiterals.last.last += literalParts.first;
      for (final part in literalParts.skip(1)) {
        segmentLiterals.add([part]);
      }

      final name = match[2];
      if (name == null) continue;
      params.add(name);
      final expression = match[3];
      if (expression == null) {
        pattern += r'([^/]+)';
        segmentLiterals.last.add('');
      } else {
        if (!_isNoCapture(expression)) {
          throw ArgumentError.value(
            route,
            'route',
            'expression for "$name" is capturing',
          );
        }
        pattern += '($expression)';
        hasCustomExpression = true;
      }
    }

    return RouterEntry._(
      verb,
      route,
      handler,
      middleware,
      hasCustomExpression ? RegExp('^$pattern\$') : null,
      [
        if (!hasCustomExpression && params.isNotEmpty)
          for (final literals in segmentLiterals.skip(1))
            _SegmentPattern(literals),
      ],
      params,
      trieIndex,
    );
  }

  /// Returns a map from parameter name to value, if the path matches the
  /// route pattern. Otherwise returns null.
  Map<String, String>? match(String path) {
    // A route with no parameters matches exactly one string: the route itself.
    // Comparing directly skips matching on every request to a static route.
    if (_params.isEmpty) {
      return path == route ? const <String, String>{} : null;
    }

    final routePattern = _routePattern;
    if (routePattern != null) {
      final routeMatch = routePattern.firstMatch(path);
      if (routeMatch == null) return null;
      final params = <String, String>{};
      for (var i = 0; i < _params.length; i++) {
        // first group is always the full match, we ignore this group.
        params[_params[i]] = routeMatch[i + 1]!;
      }
      return params;
    }

    if (!path.startsWith('/')) return null;
    final params = <String, String>{};
    var paramIndex = 0;
    var start = 1;
    for (var i = 0; i < _segments.length; i++) {
      // Every segment but the last is followed by a slash; the last runs to
      // the end of the path.
      final isLast = i == _segments.length - 1;
      final slash = path.indexOf('/', start);
      if (isLast ? slash != -1 : slash == -1) return null;
      final end = isLast ? path.length : slash;
      final captures = _segments[i].match(path.substring(start, end));
      if (captures == null) return null;
      for (final capture in captures) {
        params[_params[paramIndex++]] = capture;
      }
      start = end + 1;
    }
    return params;
  }

  // invoke handler with given request and params
  Future<Response> invoke(Request request, Map<String, String> params) async {
    request = request.change(context: {'shelf_router/params': params});

    return await _middleware((request) async {
      if (_handler is Handler || _params.isEmpty) {
        // ignore: avoid_dynamic_calls
        return await _handler(request) as Response;
      }
      return await Function.apply(_handler, [
            request,
            ..._params.map((n) => params[n]),
          ])
          as Response;
    })(request);
  }
}
