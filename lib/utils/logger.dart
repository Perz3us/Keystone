// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

class Logger {
  static void _log(
    int level,
    String message, [
    Object? error,
    StackTrace? stack,
  ]) {
    if (!kDebugMode) return;
    developer.log(
      message,
      name: 'Keystone',
      level: level,
      error: error,
      stackTrace: stack,
    );
  }

  static void debug(String message) => _log(300, message);

  static void info(String message) => _log(800, message);

  static void warning(String message) => _log(900, message);

  static void error(String message, [Object? error, StackTrace? stackTrace]) =>
      _log(1000, message, error, stackTrace);

  static void exception(String context, Object error, StackTrace stackTrace) =>
      _log(1000, '$context: $error', error, stackTrace);
}
