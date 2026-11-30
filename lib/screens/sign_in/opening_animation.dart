// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/keystone_mark.dart';

const Curve _ease = Cubic(0.25, 1, 0.5, 1);
const int _totalMs = 1500;

class OpeningAnimation extends StatefulWidget {
  const OpeningAnimation({super.key, required this.onHoldDone});

  final VoidCallback onHoldDone;

  @override
  State<OpeningAnimation> createState() => _OpeningAnimationState();
}

class _OpeningAnimationState extends State<OpeningAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: _totalMs),
  );
  bool _announced = false;

  @override
  void initState() {
    super.initState();
    _clock.addStatusListener((status) {
      if (status == AnimationStatus.completed) _announce();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _clock.value = 1;
      } else {
        _clock.forward();
      }
    });
  }

  void _announce() {
    if (_announced) return;
    _announced = true;
    widget.onHoldDone();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  Animation<double> _span(int from, int to) => CurvedAnimation(
    parent: _clock,
    curve: Interval(from / _totalMs, to / _totalMs, curve: _ease),
  );

  @override
  Widget build(BuildContext context) {
    const ks = KeystoneColors.dark;
    final settle = _span(0, 250);
    final drop = _span(250, 450);
    final shine = _span(600, 1000);
    final word = _span(350, 550);
    return Scaffold(
      backgroundColor: ks.bg,
      body: Stack(
        children: [
          Center(
            child: AnimatedBuilder(
              animation: _clock,
              builder: (context, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Hero(
                    tag: 'keystone-mark',
                    child: KeystoneMark(
                      width: 120,
                      stoneColor: const Color(0xFFA9AEB6),
                      settle: settle.value,
                      keyDrop: drop.value,
                      shine: _clock.value < 0.4 ? -1 : shine.value,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Opacity(
                    opacity: word.value,
                    child: Transform.translate(
                      offset: Offset(0, 6 * (1 - word.value)),
                      child: Text(
                        'Keystone',
                        style: KeystoneType.sheetTitle(
                          const Color(0xFFD3D6DB),
                        ).copyWith(fontSize: 24),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 44,
            child: SafeArea(
              child: AnimatedBuilder(
                animation: word,
                builder: (context, child) =>
                    Opacity(opacity: word.value, child: child),
                child: Text(
                  'by perz3us',
                  textAlign: TextAlign.center,
                  style: KeystoneType.secondary(ks.mu),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
