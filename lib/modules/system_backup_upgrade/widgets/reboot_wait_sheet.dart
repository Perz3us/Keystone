// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

typedef RouterProbe = Future<bool> Function(Uri address);

Future<bool> probeRouter(Uri address) async {
  final dio =
      Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(seconds: 2),
            validateStatus: (_) => true,
          ),
        )
        ..httpClientAdapter = (IOHttpClientAdapter()
          ..createHttpClient = () =>
              HttpClient()..badCertificateCallback = (_, _, _) => true);
  try {
    final reply = await dio.postUri<Object?>(
      address.resolve('/ubus'),
      data: {'jsonrpc': '2.0', 'id': 1, 'method': 'list', 'params': []},
      options: Options(contentType: Headers.jsonContentType),
    );
    return const {200, 400, 403}.contains(reply.statusCode);
  } catch (_) {
    return false;
  } finally {
    dio.close(force: true);
  }
}

class RebootWaitSheet extends StatefulWidget {
  const RebootWaitSheet({
    super.key,
    required this.reset,
    required this.own,
    this.probe = probeRouter,
  });

  final bool reset;
  final Uri own;
  final RouterProbe probe;

  static Future<void> show(
    BuildContext context, {
    required bool reset,
    required Uri own,
    RouterProbe probe = probeRouter,
  }) {
    final ks = context.ks;
    return showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: false,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: ks.sheet,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => SafeArea(
        top: false,
        child: RebootWaitSheet(reset: reset, own: own, probe: probe),
      ),
    );
  }

  @override
  State<RebootWaitSheet> createState() => _RebootWaitSheetState();
}

class _RebootWaitSheetState extends State<RebootWaitSheet> {
  static final Uri _default = Uri.parse('http://192.168.1.1');

  late int _left = widget.reset ? 75 : 120;
  late Uri _shown = widget.reset ? _default : widget.own;
  bool _back = false;
  bool _probing = false;
  int _ticks = 0;
  Timer? _tick;

  List<Uri> get _targets => widget.reset
      ? [
          _default,
          Uri.parse('https://192.168.1.1'),
          Uri.parse('http://openwrt.lan'),
          widget.own,
        ]
      : [widget.own, _default];

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void _onTick() {
    if (_back) return;
    setState(() {
      if (_left > 0) _left--;
    });
    if (_left > (widget.reset ? 60 : 95)) return;
    if (_ticks++ % 3 == 0) _probe();
  }

  Future<void> _probe() async {
    if (_probing) return;
    _probing = true;
    try {
      for (final target in _targets) {
        if (await widget.probe(target)) {
          if (!mounted) return;
          _tick?.cancel();
          setState(() {
            _back = true;
            _shown = target;
          });
          return;
        }
        if (!mounted || _back) return;
      }
    } finally {
      _probing = false;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final reset = widget.reset;
    final title = _back
        ? (reset ? 'Reset, and back online' : 'The router is back')
        : (reset ? 'Resetting the router…' : 'The router is restarting…');
    final text = !_back
        ? 'Keep it plugged in. About ${_left}s left.'
        : reset
        ? 'It answers at ${_shown.scheme}://${_shown.host} with its factory '
              'settings. Sign in with its default password.'
        : 'It started on the new firmware.';
    final action = !_back
        ? 'Close and wait at home'
        : (reset ? 'Sign in again' : 'Done');
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_back)
            KsDot(ks.ok, size: 14)
          else
            const CircularProgressIndicator(),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: KeystoneType.sheetTitle(ks.tx),
          ),
          const SizedBox(height: 8),
          Text(
            text,
            textAlign: TextAlign.center,
            style: KeystoneType.body(ks.mu),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () {
                _tick?.cancel();
                Navigator.of(context).pop();
              },
              child: Text(action),
            ),
          ),
        ],
      ),
    );
  }
}
