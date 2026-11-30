import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/reviewer.dart';

class FixedReviewer extends ReviewerNotifier {
  FixedReviewer(this.on) {
    noticeShown = true;
  }

  final bool on;

  @override
  bool build() => on;
}

Override reviewerAs(bool on) =>
    reviewerProvider.overrideWith(() => FixedReviewer(on));
