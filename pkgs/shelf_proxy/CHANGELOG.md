## 1.0.6-wip

* Forward response headers whose values contain a comma, such as `Date` and
  `Expires`, unchanged instead of splitting them.
* Require Dart `^3.9.0`.

## 1.0.5

* Correctly handle multiple `Cookie` headers in requests and `Set-Cookie`
  headers in responses.
* Require `package:http` `^1.2.0`.
* Require Dart `^3.3.0`.

## 1.0.4

* Require Dart `2.19`.
* Allow `package:http` v1.0.0

## 1.0.3

* Added package topics to the pubspec file.
* Require Dart `2.17`.

## 1.0.2

* Update the pubspec `repository` field.

## 1.0.1

* Drop dependency on `package:pedantic`.
* Require Dart `2.14`.

## 1.0.0

* Require Dart `2.12`.
* Enable null safety.
* Removed deprecated `createProxyHandler`.

## 0.1.0+7

* Added example.
* Fixed links in README.

## 0.1.0+6

* Support the latest version of `package:http`.

## 0.1.0+5

* Support Dart 2.

## 0.1.0+4

* Internal changes only.

## 0.1.0+3

* Support version `0.7.0` of `shelf`.

## 0.1.0+2

* Support version `0.6.0` of `shelf`.

## 0.1.0+1

* Added `drone.io` badge to `README.md`.

## 0.1.0

* `createProxyHandler` (new deprecated) is replaced with `proxyHandler`.

* Updated to be compatible with RFC 2616 Proxy specification.

## 0.0.2

* Updated `README.md` and doc comments on `createProxyHandler`.

* Added an example.

## 0.0.1

* First release.
