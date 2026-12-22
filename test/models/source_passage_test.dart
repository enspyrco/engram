import 'package:engram/src/models/source_passage.dart';
import 'package:test/test.dart';

void main() {
  SourcePassage? locate(String text, String quote) => SourcePassage.locate(
    documentId: 'doc-1',
    documentText: text,
    quote: quote,
  );

  group('SourcePassage.locate', () {
    test('keeps the document text, its context and its markdown offset', () {
      const text =
          'Stocks change slowly. A delay in a balancing loop '
          'causes oscillation. Flows change fast.';
      final passage =
          locate(text, 'A delay in a balancing loop causes oscillation.')!;

      expect(passage.documentId, 'doc-1');
      expect(passage.exact, 'A delay in a balancing loop causes oscillation.');
      expect(passage.prefix, 'Stocks change slowly. ');
      expect(passage.suffix, ' Flows change fast.');
      expect(passage.outlineMarkdownOffset, text.indexOf('A delay'));
    });

    test('context is capped at contextLength code units', () {
      final text = '${'x' * 50} target words ${'y' * 50}';
      final passage = locate(text, 'target words')!;

      expect(passage.prefix, hasLength(SourcePassage.contextLength));
      expect(passage.suffix, hasLength(SourcePassage.contextLength));
    });

    test('a quote rewrapped by the model still matches, and exact is the '
        "document's own spacing", () {
      const text = 'A delay in a\nbalancing   loop causes oscillation.';
      final passage = locate(text, 'delay in a balancing loop')!;

      expect(passage.exact, 'delay in a\nbalancing   loop');
    });

    test('a quote that is not in the document is rejected', () {
      expect(locate('Stocks change slowly.', 'Flows change fast.'), isNull);
    });

    test('a quote that differs by one character is rejected', () {
      expect(locate('Stocks change slowly.', 'Stocks changes slowly.'), isNull);
    });

    test('a quote that occurs twice is rejected', () {
      const text = 'feedback loop here, and a feedback loop there';
      expect(locate(text, 'feedback loop'), isNull);
    });

    test('a quote whose second occurrence overlaps the first is rejected', () {
      expect(locate('a a a', 'a a'), isNull);
    });

    test('a blank quote is rejected', () {
      expect(locate('Stocks change slowly.', '  \n '), isNull);
    });

    test('regex characters in the quote are matched literally', () {
      const text = 'The rate is (in - out) * dt. The rate is in - out.';
      final passage = locate(text, '(in - out) * dt.')!;

      expect(passage.exact, '(in - out) * dt.');
    });

    test('context never splits a surrogate pair', () {
      // 😀 is two UTF-16 code units; the cut at 32 units back falls between
      // them, so the prefix starts after the pair rather than inside it.
      final text = '😀${'x' * 31}target';
      final passage = locate(text, 'target')!;

      expect(passage.prefix, 'x' * 31);
      expect(passage.outlineMarkdownOffset, 33);
    });
  });

  group('SourcePassage.parse', () {
    final passage =
        locate(
          'Stocks change slowly. Flows change fast.',
          'Flows change fast.',
        )!;

    test('round-trips toJson', () {
      expect(SourcePassage.parse(passage.toJson()), passage);
    });

    test('rejects a missing field', () {
      final json = passage.toJson()..remove('exact');
      expect(SourcePassage.parse(json), isNull);
    });

    test('rejects context longer than contextLength', () {
      final json = passage.toJson()..['prefix'] = 'x' * 33;
      expect(SourcePassage.parse(json), isNull);
    });

    test('rejects a negative offset and a blank exact', () {
      expect(
        SourcePassage.parse(passage.toJson()..['outlineMarkdownOffset'] = -1),
        isNull,
      );
      expect(SourcePassage.parse(passage.toJson()..['exact'] = ' '), isNull);
    });

    test('rejects a value that is not a map', () {
      expect(SourcePassage.parse('Flows change fast.'), isNull);
    });
  });
}
