import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/util/mentions.dart';

import '../support/editor_state.dart';

void main() {
  group('typing a mention', () {
    MentionQuery? query(List<Object> content, {String type = 'paragraph'}) =>
        mentionQueryAt(stateOf(content, type: type));

    test('starts at an @ at the beginning or after a space', () {
      expect(query(['@']), (from: 1, to: 2, text: ''));
      expect(query(['Hello @an']), (from: 7, to: 10, text: 'an'));
      expect(query(['(@an'])?.text, 'an');
      expect(query(['@bob@x.org'])?.text, 'bob@x.org');
      expect(query(['one\n@jö'])?.text, 'jö');
    });

    test('ends with a space, and never starts inside a word', () {
      expect(query(['@an ']), isNull);
      expect(query(['me@example.org']), isNull);
      expect(query(['no at sign']), isNull);
      expect(query(['@a@b@c']), isNull);
    });

    test('is not offered for a finished mention or in code', () {
      expect(query([mention('@anna')]), isNull);
      expect(query([mention('@anna'), ' and @l'])?.text, 'l');
      expect(query(['@an'], type: 'codeBlock'), isNull);
    });

    test('only looks at what is before the cursor', () {
      expect(mentionQueryAt(stateOf(['@anna'], cursor: 3))?.text, 'a');
    });
  });

  group('mentions as units', () {
    // "Hi " is 1-4, the mention 4-9, " there" 9-15.
    final content = ['Hi ', mention('@anna'), ' there'];

    test('the cursor moves out of them', () {
      final doc = stateOf(content).doc;
      expect(outsideMention(doc, 6), 9);
      expect(outsideMention(doc, 6, before: true), 4);
      expect(outsideMention(doc, 4), 4);
      expect(outsideMention(doc, 9), 9);
      expect(outsideMention(doc, 2), 2);
    });

    test('deleting any part deletes all', () {
      MentionRange? deletion(int cursor, int count) =>
          deletionWithMention(stateOf(content, cursor: cursor), count);
      expect(deletion(9, 1), (from: 4, to: 9));
      expect(deletion(11, 4), (from: 4, to: 11));
      expect(deletion(9, 7), (from: 2, to: 9));
      expect(deletion(11, 2), isNull);
      expect(deletion(3, 1), isNull);
    });

    test('partly formatted ones are still one', () {
      final state = stateOf([
        mention('@an'),
        mention('na', marks: ['bold']),
      ]);
      expect(deletionWithMention(state, 1), (from: 1, to: 6));
    });

    test('typing extends them at the end, or in front if nothing precedes', () {
      bool extended(List<Object> content, int cursor) =>
          typingExtendsMention(stateOf(content, cursor: cursor));
      expect(extended(content, 9), isTrue);
      expect(extended(content, 4), isFalse);
      expect(extended(content, 10), isFalse);
      expect(extended([mention('@anna')], 1), isTrue);
    });
  });

  group('html', () {
    // Both are what the bundled engine returns.
    const engineLink =
        '<a target="_blank" rel="noopener noreferrer nofollow" class="mention" href="/profile/@anna">';
    const link = '<a class="mention" href="/profile/@anna">';

    test('mentions lose what the engine adds to links', () {
      expect(
        normalizeMentionHtml('<p>Hi $engineLink@anna</a> !</p>'),
        '<p>Hi $link@anna</a> !</p>',
      );
    });

    test(
      'formatting moves around the link, so the server finds the handle',
      () {
        expect(
          normalizeMentionHtml(
            '$engineLink<strong><em>@anna</em></strong></a>',
          ),
          '<strong><em>$link@anna</a></em></strong>',
        );
        expect(
          normalizeMentionHtml('$engineLink@an<strong>na</strong></a>'),
          '$link@anna</a>',
        );
      },
    );

    test('ordinary links are left alone', () {
      const html =
          '<a target="_blank" href="https://x.org/mention"><strong>x</strong></a>';
      expect(normalizeMentionHtml(html), html);
    });

    test('the domain is only written for people on other servers', () {
      const anna = ActorSearchResult(
        preferredUsername: 'anna',
        domain: 'own.org',
        isLocal: true,
      );
      const bob = ActorSearchResult(preferredUsername: 'b"b', domain: 'x.org');
      expect(
        mentionHtml(anna),
        '<a href="/profile/@anna" class="mention">@anna</a>',
      );
      expect(mentionHtml(bob), contains('>@b&quot;b@x.org</a>'));
      expect(mentionHtml(bob), isNot(contains('b"b')));
    });
  });

  group('links to profiles', () {
    test('open the handle they name', () {
      expect(profileHandleFromLink('/profile/@anna'), '@anna');
      expect(profileHandleFromLink('/profile/@bob@x.org'), '@bob@x.org');
    });

    test('without a domain mean someone on the server of the text', () {
      expect(
        profileHandleFromLink('/profile/@anna', contentDomain: 'x.org'),
        '@anna@x.org',
      );
      expect(
        profileHandleFromLink('/profile/@bob@y.org', contentDomain: 'x.org'),
        '@bob@y.org',
      );
    });

    test('work for mentions from other software', () {
      expect(
        profileHandleFromLink(
          'https://mastodon.social/@bob',
          cssClass: 'u-url mention',
        ),
        '@bob@mastodon.social',
      );
    });

    test('are told apart from ordinary links', () {
      for (final href in [
        'https://mastodon.social/@bob',
        'https://x.org/profile/@bob',
        '/trails',
        'mailto:bob@x.org',
        '',
      ]) {
        expect(profileHandleFromLink(href), isNull, reason: href);
      }
    });
  });
}
