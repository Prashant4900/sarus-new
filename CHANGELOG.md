## 1.0.0

- Core `SarusServer` and `SarusApplication` lifecycle with HTTPS (`SecurityContext`), `shared` binding, `backlog`, `idleTimeout`, `autoCompress`, `poweredByHeader`, guarded-zone error isolation, `PORT` validation, and graceful shutdown (`grace` timeout + `1001 Going Away`).
- `PathTrie`-backed `SarusRouter`, `SarusController`, and `SarusEndpoint` with RFC 9110 `HEAD` fallback, `405` `Allow` headers, and HTTP method validation.
- Rich `Request`/`Response` primitives, multipart/urlencoded `FormData`, `CorsConfig`, `SarusEnv`, and built-in middlewares (`LoggingMiddleware`, `CorsMiddleware`, `RequestIdMiddleware`, `SecurityHeadersMiddleware`, `BodyLimitMiddleware`, `TimeoutMiddleware`).
- Static file serving (`createStaticHandler`), WebSockets (`webSocketHandler` / `WebSocketChannel`), and raw socket hijacking (`Response.hijack` / `StreamChannel`).
- In-memory testing utilities (`Request.test`, `SarusApplication.handle`, `SarusTestClient`).
- Companion `sarus` CLI (`create`, `module`, `gen-env`, `dev`, `build`) and `sarus_lint` ruleset.
