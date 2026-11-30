// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';

final appNavigatorKey = GlobalKey<NavigatorState>();

const List<(List<String>, String)> _errorRules = [
  (
    ['unauthorized', 'http 401', 'status 401', 'statuscode: 401'],
    'You were signed out. Sign in again.',
  ),
  (
    [
      'access denied',
      'permission denied',
      'ubus code 6',
      'http 403',
      'status 403',
      'statuscode: 403',
      'forbidden',
    ],
    'The router didn\'t allow that for this account.',
  ),
  (
    [
      'socketexception',
      'clientexception',
      'failed to reach',
      'connection refused',
      'network is unreachable',
      'no route to host',
      'host lookup failed',
      'os error:',
    ],
    'Couldn\'t reach the router. Check you\'re on its Wi-Fi.',
  ),
  (
    ['http 404', 'status 404', 'statuscode: 404'],
    'The router is missing a part this needs.',
  ),
  (
    [
      'http 500',
      'http 502',
      'http 503',
      'status 500',
      'status 502',
      'status 503',
    ],
    'The router had a problem. Try again.',
  ),
  (
    ['timed out', 'timeout', 'ubus error 7', 'code 7'],
    'The router took too long. It may be busy.',
  ),
  (
    ['command not found', 'exit code 127', 'code: 127'],
    'The router is missing a program this needs.',
  ),
  (
    ['no space left', 'disk full', 'insufficient space'],
    'The router\'s storage is full.',
  ),
  (
    ['out of memory', 'cannot allocate memory'],
    'The router ran out of memory.',
  ),
];

String errorWords(Object? e) {
  final text = '$e'.toLowerCase();
  for (final (words, says) in _errorRules) {
    if (words.any(text.contains)) return says;
  }
  if (text.trim() == 'killed') return 'The router ran out of memory.';
  return 'Something went wrong. Try again.';
}

final Map<String, ({DateTime at, int held})> _lastTap = {};

bool tapTooSoon(
  String action, {
  Duration window = const Duration(milliseconds: 1500),
}) {
  final now = DateTime.now();
  final prev = _lastTap[action];
  if (prev != null && now.difference(prev.at) < window) {
    _lastTap[action] = (at: prev.at, held: prev.held + 1);
    return true;
  }
  _lastTap[action] = (at: now, held: 0);
  return false;
}

int tapsHeldBack(String action) => _lastTap[action]?.held ?? 0;

void forgetTaps([String? action]) {
  if (action == null) {
    _lastTap.clear();
  } else {
    _lastTap.remove(action);
  }
}
