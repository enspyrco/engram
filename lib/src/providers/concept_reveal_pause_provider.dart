import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Waits between batches of newly ingested concepts appearing on the live
/// ingest graph, so the force-directed layout animates their arrival.
///
/// Override in tests to skip or observe the pauses:
/// ```dart
/// conceptRevealPauseProvider.overrideWithValue(() async {}),
/// ```
final conceptRevealPauseProvider = Provider<Future<void> Function()>(
  (ref) => () => Future<void>.delayed(const Duration(milliseconds: 250)),
);
