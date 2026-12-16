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
/// `'lib<name>.so'` => `_SegmentPattern(['lib', '.so'])` (`minLength == 7`)
/// `'<name>.<ext>'` => `_SegmentPattern(['', '.', ''])` (`minLength == 3`)
final class _SegmentPattern {
  /// Literal pieces separating parameters; length is `paramCount + 1`.
  final List<String> literals;
  final int minLength;

  _SegmentPattern(this.literals)
    : minLength = literals.fold(
        literals.length - 1,
        (sum, literal) => sum + literal.length,
      );

  int get paramCount => literals.length - 1;

  /// Matches [segment] and returns captured parameter values in order (an empty
  /// list when [paramCount] is 0), or `null` on mismatch.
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
  ///    minLength = 6 (literals + 1 char for each parameter)
  ///    prefix = 'foo'
  ///    suffix = '',
  ///    minStart = 'foo'.length + 1 = 4 (reserves 1 character for <name>)
  ///    cursor = 13 - ''.length (suffix length) = 13
  ///    captures = ['', '']
  /// 2. Loop i = 1 (paramCount is 2):
  ///    separator = literals[1] ('.')
  ///    maxStart = cursor - 1 - '.'.length = 11
  ///       (reserves 1 character for <ext> and '.')
  ///    lastIndexOf('.', 11) = 10
  ///    captures[1] = segment.substring(10 + '.'.length = 11, 13) = 'gz'
  /// 3. Finish:
  ///    captures[0] = segment.substring('foo'.length = 3, 10) = 'bar.tar';
  /// ```
  List<String>? match(String segment) {
    if (segment.length < minLength) return null;
    final prefix = literals.first;
    if (paramCount == 0) return segment == prefix ? const [] : null;
    if (!segment.startsWith(prefix)) return null;
    final suffix = literals.last;
    if (!segment.endsWith(suffix)) return null;
    final minStart = prefix.length + 1;
    var cursor = segment.length - suffix.length;
    final captures = List<String>.filled(paramCount, '');
    for (var i = paramCount - 1; i >= 1; i--) {
      final separator = literals[i];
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
/// For example:
///
/// ```text
/// '/hello' =>
///   _leadingSegments = []
///   _middlePattern = null
///   _trailingSegments = []
///
/// '/files/<name>.<ext>' =>
///   _leadingSegments = [
///     _SegmentPattern(['files']),
///     _SegmentPattern(['', '.', '']),
///   ]
///   _middlePattern = null
///   _trailingSegments = []
///
/// r'/users/<id|\d+>/<name>.<ext>' =>
///   _leadingSegments = [_SegmentPattern(['users'])]
///   _middlePattern = RegExp(r'^(\d+)$')
///   _trailingSegments = [_SegmentPattern(['', '.', ''])]
///
/// r'/users/<id|\d+>/posts/<postId|\d+>' =>
///   _leadingSegments = [_SegmentPattern(['users'])]
///   _middlePattern = RegExp(r'^(\d+)/posts/(\d+)$')
///   _trailingSegments = []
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

  /// Slash-separated segments containing only literals and default parameters.
  ///
  /// When [_middlePattern] is `null`, these cover the entire route after its
  /// leading slash. Otherwise these cover only the segments before the first
  /// segment containing a custom `<name|REGEXP>` parameter.
  final List<_SegmentPattern> _leadingSegments;

  /// Pattern covering the first through last segment containing a custom
  /// `<name|REGEXP>` parameter, or `null` when all parameters use the default
  /// `[^/]+` expression.
  final RegExp? _middlePattern;

  /// Slash-separated default-only segments after the last segment containing a
  /// custom `<name|REGEXP>` parameter.
  final List<_SegmentPattern> _trailingSegments;

  /// Names for the parameters in the route pattern.
  final List<String> _params;

  /// List of parameter names in the route pattern.
  List<String> get params => _params.toList(); // exposed for using generator.

  RouterEntry._(
    this.verb,
    this.route,
    this._handler,
    this._middleware,
    this._leadingSegments,
    this._middlePattern,
    this._trailingSegments,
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
    final segmentLiterals = <List<String>>[];
    final segmentPatterns = <String>[];
    final segmentHasCustomRegex = <bool>[];

    var currentLiterals = <String>[''];
    final currentPattern = StringBuffer();
    var currentHasCustomRegex = false;

    void finishSegment() {
      segmentLiterals.add(currentLiterals);
      segmentPatterns.add(currentPattern.toString());
      segmentHasCustomRegex.add(currentHasCustomRegex);
      currentLiterals = <String>[''];
      currentPattern.clear();
      currentHasCustomRegex = false;
    }

    for (final match in _parser.allMatches(route)) {
      final literalParts = match[1]!.split('/');
      currentLiterals[currentLiterals.length - 1] += literalParts.first;
      currentPattern.write(RegExp.escape(literalParts.first));
      for (var i = 1; i < literalParts.length; i++) {
        finishSegment();
        currentLiterals[0] = literalParts[i];
        currentPattern.write(RegExp.escape(literalParts[i]));
      }

      final name = match[2];
      if (name == null) continue;
      params.add(name);
      final expression = match[3];
      if (expression == null) {
        currentLiterals.add('');
        currentPattern.write(r'([^/]+)');
      } else {
        if (!_isNoCapture(expression)) {
          throw ArgumentError.value(
            route,
            'route',
            'expression for "$name" is capturing',
          );
        }
        currentHasCustomRegex = true;
        currentPattern.write('($expression)');
      }
    }
    finishSegment();

    if (params.isEmpty) {
      return RouterEntry._(
        verb,
        route,
        handler,
        middleware,
        const [],
        null,
        const [],
        const [],
        trieIndex,
      );
    }

    // Index 0 is the empty piece before the leading slash.
    final firstCustom = segmentHasCustomRegex.indexOf(true, 1);
    if (firstCustom == -1) {
      return RouterEntry._(
        verb,
        route,
        handler,
        middleware,
        [
          for (var i = 1; i < segmentLiterals.length; i++)
            _SegmentPattern(segmentLiterals[i]),
        ],
        null,
        const [],
        params,
        trieIndex,
      );
    }

    final lastCustom = segmentHasCustomRegex.lastIndexOf(true);
    final middlePattern = RegExp(
      '^${segmentPatterns.sublist(firstCustom, lastCustom + 1).join('/')}\$',
    );
    return RouterEntry._(
      verb,
      route,
      handler,
      middleware,
      [
        for (var i = 1; i < firstCustom; i++)
          _SegmentPattern(segmentLiterals[i]),
      ],
      middlePattern,
      [
        for (var i = lastCustom + 1; i < segmentLiterals.length; i++)
          _SegmentPattern(segmentLiterals[i]),
      ],
      params,
      trieIndex,
    );
  }

  /// Returns a map from parameter name to value, if the path matches the
  /// route pattern. Otherwise returns null.
  Map<String, String>? match(String path) {
    // A route with no parameters compiles to `^` + escaped literal + `$`, which
    // matches exactly one string: the route itself. Comparing directly skips
    // segment matching on every request to a static route.
    if (_params.isEmpty) {
      return path == route ? const <String, String>{} : null;
    }
    if (!path.startsWith('/')) return null;

    final values = <String>[];
    final middlePattern = _middlePattern;
    if (middlePattern == null) {
      var start = 1;
      for (var i = 0; i < _leadingSegments.length; i++) {
        final slash = path.indexOf('/', start);
        final isLast = i == _leadingSegments.length - 1;
        if (isLast ? slash != -1 : slash == -1) return null;
        final end = isLast ? path.length : slash;
        final captures = _leadingSegments[i].match(path.substring(start, end));
        if (captures == null) return null;
        values.addAll(captures);
        start = end + 1;
      }
    } else {
      var middleStart = 1;
      for (final segment in _leadingSegments) {
        final slash = path.indexOf('/', middleStart);
        if (slash == -1) return null;
        final captures = segment.match(path.substring(middleStart, slash));
        if (captures == null) return null;
        values.addAll(captures);
        middleStart = slash + 1;
      }
      var middleEnd = path.length;
      final trailingCaptures = <List<String>>[];
      for (var i = _trailingSegments.length - 1; i >= 0; i--) {
        final slash = path.lastIndexOf('/', middleEnd - 1);
        if (slash < middleStart) return null;
        final captures = _trailingSegments[i].match(
          path.substring(slash + 1, middleEnd),
        );
        if (captures == null) return null;
        trailingCaptures.add(captures);
        middleEnd = slash;
      }
      final middleMatch = middlePattern.firstMatch(
        path.substring(middleStart, middleEnd),
      );
      if (middleMatch == null) return null;
      for (var i = 1; i <= middleMatch.groupCount; i++) {
        values.add(middleMatch[i]!);
      }
      for (final captures in trailingCaptures.reversed) {
        values.addAll(captures);
      }
    }

    final params = <String, String>{};
    for (var i = 0; i < _params.length; i++) {
      params[_params[i]] = values[i];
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
