import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Widget gap(double height) => SizedBox(height: height);

class Busy extends StatelessWidget {
  const Busy({super.key});

  @override
  Widget build(final BuildContext context) => const SizedBox.square(
    dimension: 22,
    child: CircularProgressIndicator(strokeWidth: 2.4),
  );
}

IconData eye(bool shown) => shown ? LucideIcons.eyeOff : LucideIcons.eye;

const alwaysScroll = AlwaysScrollableScrollPhysics();

void say(ScaffoldMessengerState messenger, String text) =>
    messenger.showSnackBar(SnackBar(content: Text(text)));
