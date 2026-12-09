// From Prism UI cae9a43572bddb9b20b9350ef7fde3f434a758c7.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/scheduler.dart';

const _stillnessLimit = Duration(milliseconds: 500);

/// Waits for other animations, allowing the caller's own [besides] tickers.
/// A continuing animation is allowed through after the upstream 500 ms limit.
Future<void> whenNothingAnimates({int besides = 0}) async {
  final scheduler = SchedulerBinding.instance;
  final waited = Stopwatch()..start();
  while (scheduler.transientCallbackCount > besides &&
      waited.elapsed < _stillnessLimit) {
    await scheduler.endOfFrame;
  }
}
