import 'package:flutter_test/flutter_test.dart';

import '../../tool/landing_page.dart';

const _readme = '''
# Engram

**Name Line**

*A subtitle & more.*

---

Reads an [Outline](https://example.com) wiki and links [docs](docs/A.md).
Second line of the same paragraph.

## What It Does
''';

Talk _talk(String slug) => (
  slug: slug,
  title: 'Title $slug',
  description: 'About $slug.',
);

void main() {
  group('parsePitch', () {
    test('reads the name line, subtitle and first paragraph', () {
      final pitch = parsePitch(_readme);

      expect(pitch.tagline, 'Name Line');
      expect(pitch.subtitle, 'A subtitle &amp; more.');
      expect(
        pitch.paragraphHtml,
        'Reads an <a href="https://example.com">Outline</a> wiki and links '
        '<a href="https://github.com/enspyrco/engram/blob/main/docs/A.md">'
        'docs</a>. Second line of the same paragraph.',
      );
    });

    test('fails loudly when the README loses its shape', () {
      expect(
        () => parsePitch(_readme.replaceFirst('---', '')),
        throwsA(isA<LandingPageSourceException>()),
      );
      expect(
        () => parsePitch(_readme.replaceFirst('**Name Line**', '')),
        throwsA(isA<LandingPageSourceException>()),
      );
    });
  });

  group('parseTalk', () {
    test('reads the title and description', () {
      final talk = parseTalk(
        'intro',
        '<title>Intro</title>\n'
            '<meta name="description" content="A talk.">',
      );

      expect(talk, (slug: 'intro', title: 'Intro', description: 'A talk.'));
    });

    test('rejects a talk with no description', () {
      expect(
        () => parseTalk('intro', '<title>Intro</title>'),
        throwsA(isA<LandingPageSourceException>()),
      );
    });
  });

  group('buildLandingPage', () {
    test('leads with the first talk and lists the rest', () {
      final page = buildLandingPage(parsePitch(_readme), [
        _talk('a'),
        _talk('b'),
      ]);

      expect(page, contains('class="lead" href="talks/a/"'));
      expect(page, contains('<li><a href="talks/b/">Title b</a>: About b.'));
      expect(page, isNot(contains('href="talks/a/">Title a')));
    });

    test('has no "More talks" section with a single talk', () {
      final page = buildLandingPage(parsePitch(_readme), [_talk('a')]);

      expect(page, isNot(contains('More talks')));
    });

    test('refuses to build with no talks', () {
      expect(
        () => buildLandingPage(parsePitch(_readme), []),
        throwsA(isA<LandingPageSourceException>()),
      );
    });
  });
}
