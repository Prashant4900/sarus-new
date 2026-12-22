import 'package:relic/relic.dart';

/// Middleware that attaches common HTTP security headers to responses without
/// overwriting headers explicitly set by downstream handlers.
class SecurityHeadersMiddleware extends MiddlewareObject {
  /// Creates a [SecurityHeadersMiddleware] with OWASP-friendly defaults.
  const new({
    this.contentTypeOptions = 'nosniff',
    this.frameOptions = 'DENY',
    this.referrerPolicy = 'strict-origin-when-cross-origin',
    this.xssProtection = '0',
    this.hstsMaxAge,
    this.hstsIncludeSubDomains = true,
    this.contentSecurityPolicy,
    this.permissionsPolicy,
  });

  /// `X-Content-Type-Options` header value (`null` omits it).
  final String? contentTypeOptions;

  /// `X-Frame-Options` header value (`null` omits it).
  final String? frameOptions;

  /// `Referrer-Policy` header value (`null` omits it).
  final String? referrerPolicy;

  /// `X-XSS-Protection` header value (`null` omits it; defaults to `'0'`).
  final String? xssProtection;

  /// Optional `Strict-Transport-Security` max-age duration.
  final Duration? hstsMaxAge;

  /// Whether HSTS includes `; includeSubDomains`.
  final bool hstsIncludeSubDomains;

  /// Optional `Content-Security-Policy` header value.
  final String? contentSecurityPolicy;

  /// Optional `Permissions-Policy` header value.
  final String? permissionsPolicy;

  @override
  Handler call(Handler next) => createMiddleware(onResponse: _apply)(next);

  Response _apply(Response response) {
    final defaults = <String, String>{
      'X-Content-Type-Options': ?contentTypeOptions,
      'X-Frame-Options': ?frameOptions,
      'Referrer-Policy': ?referrerPolicy,
      'X-XSS-Protection': ?xssProtection,
      if (hstsMaxAge != null)
        'Strict-Transport-Security': Headers.strictTransportSecurity
            .encode(
              StrictTransportSecurityHeader(
                maxAge: hstsMaxAge!.inSeconds,
                includeSubDomains: hstsIncludeSubDomains,
              ),
            )
            .single,
      'Content-Security-Policy': ?contentSecurityPolicy,
      'Permissions-Policy': ?permissionsPolicy,
    }..removeWhere((name, _) => response.headers[name] != null);

    return defaults.isEmpty
        ? response
        : response.copyWith(
            headers: response.headers.transform((headers) {
              defaults.forEach((key, value) => headers[key] = [value]);
            }),
          );
  }
}
