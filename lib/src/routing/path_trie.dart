/// Result returned by [PathTrie.lookupAll] for each matching route pattern.
final class PathTrieMatch<T extends Object> {
  /// Creates a [PathTrieMatch] containing the matched [value], extracted
  /// [params], and unconsumed [remaining] segments for tail routes.
  const new({
    required this.value,
    required this.params,
    this.remaining = const [],
  });

  /// Value stored at the matched trie node.
  final T value;

  /// Extracted path parameters (for example, `{'id': '42'}` or `{'rest': 'a/b'}`).
  final Map<String, String> params;

  /// Unconsumed trailing segments captured by `**` or `*name`.
  final List<String> remaining;
}

/// Prefix tree (trie) for fast `O(depth)` HTTP path matching.
///
/// Supports:
/// - Literal segments (e.g. `users`, `me`)
/// - Named parameter segments (e.g. `:id`)
/// - Single-segment wildcards (`*`)
/// - Catch-all tail segments (`**` or `*rest`, must be the final segment)
///
/// Deterministic lookup precedence: literal > `:param` > `*` > `**`/`*rest`.
final class PathTrie<T extends Object> {
  final _TrieNode<T> _root = _TrieNode<T>();

  /// Inserts or retrieves the node for [segments] using [createValue] when no
  /// value is present at the destination node.
  ///
  /// Throws a [StateError] on empty parameter names, conflicting parameter
  /// names at the same depth (for example, `/users/:id` vs `/users/:userId`),
  /// or tail segments (`**` / `*name`) that are not last.
  T upsert(List<String> segments, T Function() createValue) {
    var node = _root;
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (segment.startsWith(':')) {
        final name = segment.substring(1);
        if (name.isEmpty) {
          throw StateError('Empty parameter name in route pattern.');
        }
        final existing = node.paramChild;
        if (existing != null) {
          if (existing.name != name) {
            throw StateError(
              'Conflicting route parameter names ":${existing.name}" and '
              '":$name" at segment index $i.',
            );
          }
          node = existing.node;
        } else {
          final created = _ParamChild<T>(name);
          node.paramChild = created;
          node = created.node;
        }
      } else if (segment == '*') {
        node = node.wildcardChild ??= _TrieNode<T>();
      } else if (segment == '**' ||
          (segment.startsWith('*') && segment.length > 1)) {
        if (i != segments.length - 1) {
          throw StateError(
            'Catch-all segment "$segment" must be the last segment in a route.',
          );
        }
        final tailName = segment == '**' ? null : segment.substring(1);
        final existing = node.tailChild;
        if (existing != null) {
          if (existing.name != tailName) {
            throw StateError(
              'Conflicting catch-all parameter names '
              '"${existing.name ?? '**'}" and "${tailName ?? '**'}" '
              'at segment index $i.',
            );
          }
          node = existing.node;
        } else {
          final created = _TailChild<T>(tailName);
          node.tailChild = created;
          node = created.node;
        }
      } else {
        node = node.literalChildren.putIfAbsent(segment, _TrieNode<T>.new);
      }
    }

    return node.value ??= createValue();
  }

  /// Returns all matching entries for [segments], ordered from highest to
  /// lowest specificity (`literal` > `:param` > `*` > `**`/`*rest`).
  List<PathTrieMatch<T>> lookupAll(List<String> segments) {
    final matches = <PathTrieMatch<T>>[];
    final params = <String, String>{};
    _search(_root, segments, 0, params, matches);
    return matches;
  }

  void _search(
    _TrieNode<T> node,
    List<String> segments,
    int index,
    Map<String, String> params,
    List<PathTrieMatch<T>> matches,
  ) {
    if (index == segments.length) {
      final value = node.value;
      if (value != null) {
        matches.add(PathTrieMatch(value: value, params: Map.of(params)));
      }
      final tail = node.tailChild;
      if (tail != null && tail.node.value != null) {
        final tailParams = Map<String, String>.of(params);
        if (tail.name != null) {
          tailParams[tail.name!] = '';
        }
        matches.add(PathTrieMatch(value: tail.node.value!, params: tailParams));
      }
      return;
    }

    final segment = segments[index];

    final literal = node.literalChildren[segment];
    if (literal != null) {
      _search(literal, segments, index + 1, params, matches);
    }

    final param = node.paramChild;
    if (param != null) {
      final previous = params[param.name];
      params[param.name] = segment;
      _search(param.node, segments, index + 1, params, matches);
      if (previous == null) {
        params.remove(param.name);
      } else {
        params[param.name] = previous;
      }
    }

    final wildcard = node.wildcardChild;
    if (wildcard != null) {
      _search(wildcard, segments, index + 1, params, matches);
    }

    final tail = node.tailChild;
    if (tail != null && tail.node.value != null) {
      final remaining = segments.sublist(index);
      final tailParams = Map<String, String>.of(params);
      if (tail.name != null) {
        tailParams[tail.name!] = remaining.join('/');
      }
      matches.add(
        PathTrieMatch(
          value: tail.node.value!,
          params: tailParams,
          remaining: List.unmodifiable(remaining),
        ),
      );
    }
  }
}

final class _TrieNode<T extends Object> {
  final Map<String, _TrieNode<T>> literalChildren = {};
  _ParamChild<T>? paramChild;
  _TrieNode<T>? wildcardChild;
  _TailChild<T>? tailChild;
  T? value;
}

final class _ParamChild<T extends Object> {
  new(this.name);

  final String name;
  final _TrieNode<T> node = _TrieNode<T>();
}

final class _TailChild<T extends Object> {
  new(this.name);

  final String? name;
  final _TrieNode<T> node = _TrieNode<T>();
}
