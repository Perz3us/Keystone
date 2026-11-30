// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show DisplayFeatureType;
import 'package:flutter/widgets.dart';

class KsBreakpoints {
  static bool _spanned(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return MediaQuery.displayFeaturesOf(context).any(
      (f) =>
          (f.type == DisplayFeatureType.hinge ||
              f.type == DisplayFeatureType.fold) &&
          f.bounds.width > 0 &&
          f.bounds.height >= height * 0.7,
    );
  }

  static bool isTablet(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return (size.shortestSide >= 600 && size.height >= 400) ||
        _spanned(context);
  }

  static bool isExpanded(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 840;
}
