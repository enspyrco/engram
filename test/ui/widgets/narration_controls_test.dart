import 'package:engram/src/models/narration_session.dart';
import 'package:engram/src/providers/narration_provider.dart';
import 'package:engram/src/services/narration_service.dart';
import 'package:engram/src/ui/widgets/narration_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NarrationControls', () {
    Widget buildApp({
      NarrationSession session = const NarrationSession(),
      _FakeNarrationNotifier? notifier,
    }) {
      return ProviderScope(
        overrides: [
          narrationProvider.overrideWith(
            () => notifier ?? _FakeNarrationNotifier(session),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: NarrationControls())),
      );
    }

    testWidgets('shows idle state when no narration active', (tester) async {
      await tester.pumpWidget(buildApp());
      await tester.pump();

      expect(find.text('No narration active'), findsOneWidget);
    });

    testWidgets('shows generating indicator during script generation', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildApp(
          session: const NarrationSession(
            phase: NarrationPhase.generatingScript,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Generating script...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('shows synthesizing indicator during audio synthesis', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildApp(
          session: const NarrationSession(
            phase: NarrationPhase.synthesizingAudio,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Synthesizing audio...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('shows play button when ready', (tester) async {
      await tester.pumpWidget(
        buildApp(session: const NarrationSession(phase: NarrationPhase.ready)),
      );
      await tester.pump();

      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    });

    testWidgets('shows pause button when playing', (tester) async {
      await tester.pumpWidget(
        buildApp(
          session: const NarrationSession(
            phase: NarrationPhase.playing,
            durationSeconds: 30.0,
            positionSeconds: 10.0,
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.pause), findsOneWidget);
    });

    testWidgets('shows play button when paused', (tester) async {
      await tester.pumpWidget(
        buildApp(
          session: const NarrationSession(
            phase: NarrationPhase.paused,
            durationSeconds: 30.0,
            positionSeconds: 15.0,
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    });

    testWidgets('shows error message on error', (tester) async {
      await tester.pumpWidget(
        buildApp(
          session: const NarrationSession(
            phase: NarrationPhase.error,
            errorMessage: 'API key missing',
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('API key missing'), findsOneWidget);
    });

    testWidgets('shows stop button during playback phases', (tester) async {
      await tester.pumpWidget(
        buildApp(
          session: const NarrationSession(
            phase: NarrationPhase.playing,
            durationSeconds: 30.0,
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.stop), findsOneWidget);
    });

    testWidgets('shows progress bar during playback', (tester) async {
      await tester.pumpWidget(
        buildApp(
          session: const NarrationSession(
            phase: NarrationPhase.playing,
            durationSeconds: 60.0,
            positionSeconds: 30.0,
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(Slider), findsOneWidget);
    });

    group('at the opening', () {
      final opening =
          readOpening(
            'A story. ${openingTag}The [CONCEPT:delay]delay[/CONCEPT].',
            {
              'concept_id': 'delay',
              'text': 'Mira bakes more each day. What happens?',
              'rubric': ['names the lag', 'says she overshoots'],
            },
            openingConceptId: 'delay',
          ).opening!;
      final session = NarrationSession(
        phase: NarrationPhase.awaitingReply,
        opening: opening,
      );

      testWidgets('shows the opening with a reply field', (tester) async {
        await tester.pumpWidget(buildApp(session: session));
        await tester.pump();

        expect(find.text(opening.text), findsOneWidget);
        expect(find.byKey(const Key('opening-reply')), findsOneWidget);
        expect(find.byType(Slider), findsNothing);
      });

      testWidgets('replying sends the text as written', (tester) async {
        final notifier = _FakeNarrationNotifier(session);
        await tester.pumpWidget(buildApp(session: session, notifier: notifier));
        await tester.pump();

        final reply = find.widgetWithText(FilledButton, 'Reply');
        expect(tester.widget<FilledButton>(reply).onPressed, isNull);

        await tester.enterText(
          find.byKey(const Key('opening-reply')),
          ' It overshoots ',
        );
        await tester.pump();
        await tester.tap(reply);

        expect(notifier.replies, [' It overshoots ']);
      });

      testWidgets('skip sends nothing as the reply', (tester) async {
        final notifier = _FakeNarrationNotifier(session);
        await tester.pumpWidget(buildApp(session: session, notifier: notifier));
        await tester.pump();

        await tester.tap(find.widgetWithText(TextButton, 'Skip'));

        expect(notifier.skips, 1);
        expect(notifier.replies, isEmpty);
      });
    });
  });
}

class _FakeNarrationNotifier extends NarrationNotifier {
  _FakeNarrationNotifier(this._initialSession);

  final NarrationSession _initialSession;
  final replies = <String>[];
  var skips = 0;

  @override
  NarrationSession build() => _initialSession;

  @override
  void replyToOpening(String reply) => replies.add(reply);

  @override
  void skipOpening() => skips++;
}
