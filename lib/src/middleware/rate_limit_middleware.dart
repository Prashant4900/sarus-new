import 'dart:async';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:relic/relic.dart';
import 'package:sarus/src/exceptions/http_exception.dart';

/// Outcome returned by a [RateLimitStore] for a single rate-limit check.
@immutable
final class RateLimitDecision {
  /// Creates a [RateLimitDecision].
  const new({
    required this.allowed,
    required this.remaining,
    required this.resetAt,
    this.retryAfter,
  });

  /// Whether the request is permitted under the current quota.
  final bool allowed;

  /// Remaining requests allowed in the current window.
  final int remaining;

  /// Timestamp when the current rate-limit window resets.
  final DateTime resetAt;

  /// Duration to wait before retrying when [allowed] is `false`.
  final Duration? retryAfter;
}

/// Storage backend interface for [RateLimitMiddleware].
///
/// Implement this interface to share rate-limit state across multiple server
/// instances (for example, using Redis or a database).
abstract class RateLimitStore {
  /// Records one request for [key] and returns whether it fits within
  /// [maxRequests] per [window].
  FutureOr<RateLimitDecision> consume(
    String key, {
    required int maxRequests,
    required Duration window,
  });
}

final class _RateLimitBucket {
  new({required this.count, required this.resetAt});

  int count;
  DateTime resetAt;
}

/// Default single-process fixed-window [RateLimitStore] backed by an in-memory
/// map.
class InMemoryRateLimitStore implements RateLimitStore {
  /// Creates an empty [InMemoryRateLimitStore]. Supply `now` to control time
  /// in tests.
  new({this._now = DateTime.now});

  final DateTime Function() _now;
  final Map<String, _RateLimitBucket> _buckets = {};
  DateTime? _nextCleanup;

  @override
  RateLimitDecision consume(
    String key, {
    required int maxRequests,
    required Duration window,
  }) {
    final now = _now();
    final nextCleanup = _nextCleanup;
    if (nextCleanup == null || !now.isBefore(nextCleanup)) {
      _buckets.removeWhere((_, bucket) => !now.isBefore(bucket.resetAt));
      _nextCleanup = now.add(window);
    }

    final existing = _buckets[key];
    if (existing == null || !now.isBefore(existing.resetAt)) {
      final resetAt = now.add(window);
      _buckets[key] = _RateLimitBucket(count: 1, resetAt: resetAt);
      return RateLimitDecision(
        allowed: true,
        remaining: max(0, maxRequests - 1),
        resetAt: resetAt,
      );
    }

    if (existing.count < maxRequests) {
      existing.count++;
      return RateLimitDecision(
        allowed: true,
        remaining: maxRequests - existing.count,
        resetAt: existing.resetAt,
      );
    }

    final retryAfter = existing.resetAt.difference(now);
    return RateLimitDecision(
      allowed: false,
      remaining: 0,
      resetAt: existing.resetAt,
      retryAfter: retryAfter.isNegative ? Duration.zero : retryAfter,
    );
  }
}

/// Middleware that limits requests per key within a [window], emitting
/// `X-RateLimit-*` headers on allowed responses and throwing
/// [TooManyRequestsException] (`429`) with `Retry-After` when exceeded.
class RateLimitMiddleware extends MiddlewareObject {
  /// Creates a [RateLimitMiddleware] allowing up to [maxRequests] per
  /// [window] for each key extracted by [keyExtractor].
  new({
    required this.maxRequests,
    required this.window,
    String Function(Request request)? keyExtractor,
    RateLimitStore? store,
    this.message = 'Too Many Requests',
  }) : keyExtractor = keyExtractor ?? _defaultKeyExtractor,
       store = store ?? InMemoryRateLimitStore() {
    if (maxRequests <= 0) {
      throw ArgumentError.value(maxRequests, 'maxRequests', 'Must be > 0.');
    }
    if (window <= Duration.zero) {
      throw ArgumentError.value(window, 'window', 'Must be > Duration.zero.');
    }
  }

  /// Maximum requests allowed per [window] for a single key.
  final int maxRequests;

  /// Length of the rate-limit window.
  final Duration window;

  /// Extracts the bucket key for an incoming [Request] (defaults to client IP
  /// address or `'unknown'`).
  final String Function(Request request) keyExtractor;

  /// Store tracking request counts across calls (defaults to
  /// [InMemoryRateLimitStore]).
  final RateLimitStore store;

  /// Error message returned in `429 Too Many Requests` responses.
  final String message;

  static String _defaultKeyExtractor(Request request) =>
      identical(request.connectionInfo, ConnectionInfo.empty)
      ? 'unknown'
      : request.connectionInfo.remote.address.toString();

  @override
  Handler call(Handler next) => (request) async {
    final key = keyExtractor(request);
    final decision = await store.consume(
      key,
      maxRequests: maxRequests,
      window: window,
    );
    if (!decision.allowed) {
      throw TooManyRequestsException(message, null, decision.retryAfter);
    }

    final resetEpochSeconds =
        (decision.resetAt.toUtc().millisecondsSinceEpoch / 1000).ceil();
    final response = await next(request);
    if (response is! Response) return response;
    return response.copyWith(
      headers: response.headers.transform((headers) {
        headers['X-RateLimit-Limit'] = ['$maxRequests'];
        headers['X-RateLimit-Remaining'] = ['${decision.remaining}'];
        headers['X-RateLimit-Reset'] = ['$resetEpochSeconds'];
      }),
    );
  };
}
