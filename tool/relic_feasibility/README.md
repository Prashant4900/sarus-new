# Relic migration feasibility results

**Original M1 result — feasible for the main HTTP engine.** The independent package imports `package:relic/relic.dart` at version 2.1.1 and the local Sarus package for comparison. The existing Sarus runtime and dependency manifest remain unchanged.

The findings and measurements below record the original M1 baseline. Following the native M2 redesign, the bridge test now exercises the actual Sarus handler directly and the benchmark compares current Sarus against bare Relic. The original implementation and historical comparison are available in Git history.

## Reproduce

From the project root:

```sh
cd tool/relic_feasibility
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test --reporter expanded
dart run bin/benchmark.dart
```

HTTP and WebSocket tests and the benchmark need permission to bind loopback sockets. All bind an operating-system-assigned port, and clients bypass configured proxies. The package has its own analysis options. Root analysis excludes this directory so normal Sarus checks also succeed before the optional experiment's dependencies are resolved.

## Integration findings

Verified 2026-12-21 on Dart 3.14.3 with the published Relic 2.1.1 packages resolved from pub.dev. All 17 tests passed.

| Area | Measured outcome | Consequence |
| --- | --- | --- |
| Application compatibility | Existing class-based Sarus controller and middleware served a JSON POST through a Relic HTTP exchange using a temporary buffered test bridge. | Ordinary application handlers can be adapted. Final implementation should use shared Relic-backed requests and results. The bridge is limited to the tested buffered response path. |
| Routing | Nested route parameters, query data, middleware order, HEAD and 405 with Allow work. Relic reports 405 on a more-specific path with a method miss where Sarus currently falls through to a parameter route; Relic rejects a wildcard beside a parameter at that level. Trailing `**` supplies remaining segments. | Adopt and document Relic matching rules and decide endpoint verb registration and named-tail compatibility. |
| Middleware and errors | An outer response decorator and inner error boundary preserved request ID, CORS and multiple Set-Cookie fields on application errors. | Sarus can keep policy middleware and centralize error mapping using Relic results. |
| Request bodies | Client sent a first chunk, server consumed it, then client sent the rest. Size limit mapped to JSON 413. Single consumption was confirmed after a buffered read, and shared reads from the same buffer worked. | A thin shared cache can preserve convenient repeatable reads. True streaming needs a separate consumption contract. |
| Response bodies | Client received the initial response line while the producer was still waiting to produce the second. | Streaming responses and SSE-style delivery are feasible on the standard I/O adapter. |
| Forms and uploads | URL-encoded forms, multipart filename/content, maximum file size, and disk-backed upload cleanup after successful and oversized requests passed. | Delegate form processing, define storage and cleanup ownership and translate form exceptions. |
| Static files | Full content, ETag/304, single and multi-range, If-Range, HEAD, out-of-root symlink and encoded traversal checks passed. | Delegate file protocol behavior. Design default-document and SPA fallback around the public handler. |
| WebSocket | Upgrade, foreign-origin rejection, ping interval assignment, text delivery and shutdown close code 1001 passed. A client offering `chat.v1` received no negotiated subprotocol. | The normal WebSocket lifecycle can move to Relic, with explicit decisions needed for existing subprotocol, upgrade headers and custom origin policy. |
| Hijack | Sent a raw HTTP response through Relic's hijacked byte channel. | Basic hijacking is feasible. Unread request-body and custom upgrade constraints still require migration tests. |
| Lifecycle | Graceful close waited for a live request. A 50 ms grace deadline closed a connection held by a stuck handler. | Delegate network shutdown. Sarus remains responsible for its application setup and disposal. |
| Server configuration | A pre-bound `HttpServer` could be passed to `IOAdapter`. Relic stripped its preconfigured `X-Powered-By` header; adding that header on the Relic response worked. | Apply configured default response headers through a Sarus response policy. Compression, idle timeout and TLS behavior need separate verification during server migration. |
| Testing | A minimal public in-process adapter constructed requests through Relic and routed a POST to the intended handler without sockets. | A Relic-backed `SarusTestClient` is feasible; a synchronous `Request.test` equivalent still requires a design decision. |

The incompatibility tests intentionally assert the observed differences. They are evidence for API policy decisions rather than assertions that the old and target engines are behaviorally identical.

## Initial benchmark

Same process, macOS, Dart JIT 3.14.3, loopback HTTP, direct connections, 3,000 warmup requests per engine, five measured rounds of 5,000 requests per engine, concurrency eight. Both applications serve the same small dynamic JSON payload under `/users/:id`. Sarus request logging is disabled. Each measured response's status and body is validated. Order alternates each round.

| Round | Sarus req/s | Bare Relic req/s | Sarus p95 (µs) | Relic p95 (µs) |
| --- | ---: | ---: | ---: | ---: |
| 1 | 16,700 | 17,917 | 621 | 547 |
| 2 | 20,129 | 20,369 | 470 | 453 |
| 3 | 20,887 | 20,190 | 437 | 505 |
| 4 | 21,274 | 18,617 | 431 | 498 |
| 5 | 20,909 | 21,115 | 439 | 437 |
| Median of round measurements | **20,887** | **20,190** | **439** | **498** |

These measurements establish a preliminary baseline for one small workload. Throughput is in a similar range and varies by round. The median throughput of bare Relic was about 3.3% lower in this run. The experiment does not measure the final Sarus facade, multiple isolates, saturation, large payloads, TLS, memory use or sustained production workloads. Performance needs to be measured again after the facade is implemented.

## Existing workspace verification

- `make check` passed (64 core tests, 20 CLI tests, 1 lint test, format and fatal-info analysis).
- Example format, analysis and all 4 tests passed.
- The isolated package formatted and analyzed without issues and all 17 feasibility tests passed.
- Confirmed root analysis succeeds without a resolved package configuration for the experiment.

## Next migration milestone

Proceed with M2 once the public request/result contract is defined. Design a thin Relic-backed request cache and response facade, with a distinct true-streaming path. Establish transport-neutral headers and connection metadata. Agree on how to handle route matching changes, explicit endpoint methods, advanced raw I/O usage, WebSocket subprotocol negotiation and upgrade headers as their respective migration phases approach.

Full architecture and remaining migration phases are in [RELIC_MIGRATION_PLAN.md](../../RELIC_MIGRATION_PLAN.md).

## Final M7 benchmark (2026-12-22)

Same workload, Dart 3.14.3 JIT on macOS. Both engines use Relic 2.1.1, with request logging disabled for Sarus. Five alternating rounds of 5,000 validated requests per engine, concurrency eight, after 3,000 warmup requests per engine.

| Round | Sarus req/s | Bare Relic req/s | Sarus p95 (µs) | Relic p95 (µs) |
| --- | ---: | ---: | ---: | ---: |
| 1 | 17,415 | 19,860 | 602 | 486 |
| 2 | 21,428 | 21,085 | 435 | 457 |
| 3 | 21,435 | 21,861 | 442 | 424 |
| 4 | 21,391 | 21,637 | 439 | 437 |
| 5 | 21,130 | 21,780 | 446 | 443 |
| Median | **21,391** | **21,637** | **442** | **443** |

Sarus median throughput was approximately 1.1% lower than bare Relic, with nearly equal median round p95 latency. These are local measurements of one small JSON route. Production workloads and Linux container performance require their own measurements.
