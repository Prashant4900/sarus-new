import 'package:sarus/sarus.dart';
import 'package:test/test.dart';

void main() {
  group('PathTrie', () {
    test('orders literal > :param > * > **/*name and backtracks', () {
      final trie = PathTrie<String>()
        ..upsert(['a', 'b'], () => 'literal')
        ..upsert(['a', ':id'], () => 'param')
        ..upsert(['a', ':id', 'tail'], () => 'param-tail')
        ..upsert(['a', '*'], () => 'wildcard')
        ..upsert(['a', '*rest'], () => 'catchall');

      final exact = trie.lookupAll(['a', 'b']);
      expect(exact.map((m) => m.value), [
        'literal',
        'param',
        'wildcard',
        'catchall',
      ]);
      expect(exact[1].params, {'id': 'b'});
      expect(exact[3].params, {'rest': 'b'});

      final nested = trie.lookupAll(['a', 'b', 'tail']);
      expect(nested.map((m) => m.value), ['param-tail', 'catchall']);
      expect(nested.first.params, {'id': 'b'});

      final rootTail = trie.lookupAll(['a']);
      expect(rootTail.map((m) => m.value), ['catchall']);
      expect(rootTail.first.params, {'rest': ''});
    });

    test('rejects conflicting params, empty params, and non-final tails', () {
      expect(
        () => PathTrie<String>()..upsert(['users', ':'], () => 'bad'),
        throwsStateError,
      );

      final trie = PathTrie<String>()..upsert(['users', ':id'], () => 'first');
      expect(
        () => trie.upsert(['users', ':userId'], () => 'second'),
        throwsStateError,
      );

      expect(
        () =>
            PathTrie<String>()
              ..upsert(['files', '*path', 'extra'], () => 'bad'),
        throwsStateError,
      );
      expect(
        () => PathTrie<String>()
          ..upsert(['files', '*a'], () => 'a')
          ..upsert(['files', '*b'], () => 'b'),
        throwsStateError,
      );
    });
  });
}
