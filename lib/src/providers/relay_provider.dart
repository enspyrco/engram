import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/concept_schedule.dart';
import '../models/nudge.dart';
import '../models/relay_challenge.dart';
import 'auth_provider.dart';
import 'clock_provider.dart';
import 'guardian_provider.dart';
import 'nudge_provider.dart';
import 'user_profile_provider.dart';

const _uuid = Uuid();

/// Manages relay challenges — streams active relays from Firestore and
/// provides claim/complete/create operations.
final relayProvider =
    AsyncNotifierProvider<RelayNotifier, List<RelayChallenge>>(
      RelayNotifier.new,
    );

class RelayNotifier extends AsyncNotifier<List<RelayChallenge>> {
  @override
  Future<List<RelayChallenge>> build() async {
    final teamRepo = ref.watch(teamRepositoryProvider);
    if (teamRepo == null) return [];

    final subscription = teamRepo.watchActiveRelays().listen((relays) {
      state = AsyncData(relays);
      _checkForStalls(relays);
    });
    ref.onDispose(subscription.cancel);

    return await teamRepo.watchActiveRelays().first;
  }

  /// Create a new relay challenge with a chain of concepts.
  Future<void> createRelay({
    required String title,
    required List<RelayLeg> legs,
  }) async {
    final teamRepo = ref.read(teamRepositoryProvider);
    final user = ref.read(authStateProvider).value;
    if (teamRepo == null || user == null) return;

    final now = ref.read(clockProvider)();
    final relay = RelayChallenge(
      id: 'relay_${_uuid.v4()}',
      title: title,
      legs: legs,
      createdAt: now,
      createdByUid: user.uid,
    );

    await teamRepo.writeRelay(relay);
  }

  /// Claim a leg in a relay challenge.
  Future<void> claimLeg(String relayId, int legIndex) async {
    final teamRepo = ref.read(teamRepositoryProvider);
    final user = ref.read(authStateProvider).value;
    final profile = ref.read(userProfileProvider).value;
    if (teamRepo == null || user == null) return;

    final relays = state.value ?? [];
    final relay = relays.where((r) => r.id == relayId).firstOrNull;
    if (relay == null) return;

    // Validate: leg must be unclaimed
    final now = ref.read(clockProvider)();
    if (relay.legs[legIndex].statusAt(now) != RelayLegStatus.unclaimed) return;

    // Validate: prior leg must be completed (or this is the first leg)
    if (legIndex > 0 && relay.legs[legIndex - 1].completedAt == null) {
      return;
    }

    final updated = relay.withLegClaimed(
      legIndex,
      uid: user.uid,
      displayName: profile?.displayName ?? 'Someone',
      timestamp: now,
    );

    await teamRepo.updateRelay(updated);
  }

  /// Completes each uncompleted leg the current user claimed for
  /// [schedule]'s concept, once that concept is mastered for unlock.
  ///
  /// Called after a review writes [schedule].
  Future<void> completeLegsMasteredBy(ConceptSchedule schedule) async {
    if (!schedule.isMasteredForUnlock) return;
    final uid = ref.read(authStateProvider).value?.uid;
    if (uid == null) return;

    for (final relay in state.value ?? const <RelayChallenge>[]) {
      for (var i = 0; i < relay.legs.length; i++) {
        final leg = relay.legs[i];
        if (leg.conceptId == schedule.conceptId &&
            leg.claimedByUid == uid &&
            leg.completedAt == null) {
          await completeLeg(relay.id, i);
        }
      }
    }
  }

  /// Complete a leg in a relay challenge. Awards glory points.
  Future<void> completeLeg(String relayId, int legIndex) async {
    final teamRepo = ref.read(teamRepositoryProvider);
    final user = ref.read(authStateProvider).value;
    if (teamRepo == null || user == null) return;

    final relays = state.value ?? [];
    final relay = relays.where((r) => r.id == relayId).firstOrNull;
    if (relay == null) return;

    final leg = relay.legs[legIndex];
    if (leg.completedAt != null) return; // already completed

    final now = ref.read(clockProvider)();
    var updated = relay.withLegCompleted(legIndex, now);

    // Determine glory points
    var points = 3; // base per leg

    // Rescue bonus: completing a stalled leg
    if (leg.statusAt(now) == RelayLegStatus.stalled) {
      points = 4;
    }

    // Check if this was the final leg
    final isLastLeg = updated.completedLegs == updated.legs.length;
    if (isLastLeg) {
      updated = updated.withCompleted(now);
      points += 5; // bonus for completing the relay
    }

    await teamRepo.updateRelay(updated);
    unawaited(teamRepo.addGloryPoints(user.uid, relayPoints: points));
  }

  /// Check for stalled legs and auto-send nudges with 6h debounce.
  void _checkForStalls(List<RelayChallenge> relays) {
    final now = ref.read(clockProvider)();

    for (final relay in relays) {
      for (var i = 0; i < relay.legs.length; i++) {
        final leg = relay.legs[i];
        if (!leg.isOverdueAt(now)) continue;
        if (leg.claimedByUid == null) continue;

        // Debounce: only nudge if >6h since last nudge
        if (leg.lastStallNudgeAt != null) {
          if (now.difference(leg.lastStallNudgeAt!).inHours < 6) continue;
        }

        _sendStallNudge(relay, i, now);
      }
    }
  }

  void _sendStallNudge(RelayChallenge relay, int legIndex, DateTime now) {
    final leg = relay.legs[legIndex];
    final user = ref.read(authStateProvider).value;
    final teamRepo = ref.read(teamRepositoryProvider);
    if (user == null || teamRepo == null) return;

    // Send nudge to the person who claimed the stalled leg.
    // Use recipient UID in the nudge ID for idempotency — if multiple clients
    // trigger the stall check, they produce the same document ID.
    final nudge = Nudge(
      id: 'stall_${relay.id}_$legIndex',
      fromUid: 'system',
      fromName: 'Relay System',
      toUid: leg.claimedByUid!,
      conceptName: leg.conceptName,
      message:
          'Your relay leg "${leg.conceptName}" in "${relay.title}" '
          'is overdue! Master it or let someone else take over.',
      createdAt: now,
    );

    unawaited(ref.read(nudgeProvider.notifier).sendNudge(nudge));

    // Update the leg's lastStallNudgeAt
    final updated = relay.withLegStallNudge(legIndex, now);
    unawaited(teamRepo.updateRelay(updated));
  }
}
