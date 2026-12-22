# Sarus Store API example

A baseline Sarus backend with seven feature modules, native Relic routing, class
based controllers and endpoints, scoped middleware, JSON request handling, and
process-local mock data. The modules demonstrate a small store API rather than
an engine implementation.

## Structure

```text
example/
├── bin/server.dart
├── lib/
│   ├── main.dart            # App setup, global config, and root route
│   ├── core/                # Shared in-memory data and auth middleware
│   ├── config/              # AppConfig and generated environment values
│   ├── auth/                # Login controller and protected session endpoint
│   ├── users/               # Authenticated collection and user endpoint
│   ├── catalog/             # Public product list and detail endpoint
│   ├── orders/              # Authenticated order list and creation
│   ├── admin/               # Admin middleware and inventory operations
│   ├── reports/             # Admin sales summary and streamed export
│   └── assets/              # Public static files, uploads and raw channel demo
├── assets/                  # Runtime JSON fixtures and public files
├── test/                    # In-process and real HTTP integration tests
└── .postman/                # Importable HTTP request collection
```

Each module has a `router.dart` and `controller.dart`. Modules that expose a
single resource also use `endpoint.dart` to declare supported HTTP methods.
Middleware is attached to the narrowest useful controller or endpoint scope.
Shared state is passed through constructors, so dependencies stay visible.
The application also installs request ID and security header middleware
globally, while its configured CORS policy is applied by Sarus.

## Mock data and authentication

At application setup, `assets/data/users.json`, `assets/data/products.json`, and
`assets/data/orders.json` are decoded into mutable in-memory collections. Creating an
order reduces product stock and adds an order; admin stock updates mutate the
same store. The application clears its records in `dispose()` and reloads the
fixtures on restart. No database service or additional package is needed.

Login accepts the seeded email addresses:

| Email | Token | Access |
| --- | --- | --- |
| `admin@sarus.dev` | `demo-admin-token` | All routes, including admin and reports |
| `sam@example.com` | `demo-user-token` | User and order routes |

Send tokens with `Authorization: Bearer <token>`. These tokens are for local
examples only.

## Routes

| Method | Route | Access | Purpose |
| --- | --- | --- | --- |
| GET | `/` | Public | App and module overview |
| GET | `/health` | Public | Built-in health check |
| POST | `/auth/login` | Public | Issue a demo token by email |
| POST | `/auth/login/form` | Public | Issue a token from URL-encoded `email` |
| GET | `/auth/me` | Authenticated | Current session user |
| GET | `/users` | Authenticated | List users |
| GET | `/users/me` | Authenticated | Current user profile |
| GET | `/users/:id` | Authenticated | Read a user profile |
| GET | `/catalog` | Public | List products; optional `?category=` filter |
| GET | `/catalog/:id` | Public | Product details |
| GET | `/orders` | Authenticated | List own orders (admins see all) |
| POST | `/orders` | Authenticated | Create an order with `productId` and `quantity` |
| WS | `/orders/live` | Authenticated | Stream order snapshots when visible orders change |
| GET | `/admin/summary` | Admin | Counts and low stock summary |
| PATCH | `/admin/products/:id/stock` | Admin | Set non-negative stock quantity |
| GET | `/reports` | Admin | Order count |
| GET | `/reports/sales` | Admin | Order count and total revenue |
| GET | `/reports/export` | Admin | Stream order records as newline-delimited JSON |
| GET, HEAD | `/assets/public/store-info.txt` | Public | Static asset with native caching and ranges |
| POST | `/assets/upload` | Authenticated | Inspect multipart `label` and `file` (up to 1 MiB) |
| POST | `/assets/inspect` | Authenticated | Count bytes in a bounded streaming request |
| GET | `/assets/raw` | Public | Reference example of a native hijacked connection |

## Native Relic features

- Form login uses `request.urlEncodedForm()` with a small body limit.
- Uploads use `request.multipartForm()` with native `FormLimits` and
  `TempUploadStorage`. The endpoint reads the file, returns its metadata, and
  disposes the form in `finally`. Uploads are temporary and never published
  in the static asset directory.
- `StaticHandler.directory()` serves only `assets/public/`. Relic handles
  HEAD, ETag validation, ranges and path containment.
- `/assets/inspect` reads chunks with `request.read(maxLength: ...)` and
  `/reports/export` returns them through `Response.stream()` using one JSON
  record per line. Relic delegates oversized-body handling to its native
  error boundary. With oversized chunked requests, the IO connection may
  close before the client receives the 413 response.
- `WebSocketUpgrade` sends the authenticated customer's initial order list
  and pushes a fresh snapshot when that customer creates an order. Admins
  receive all orders and updates. Relic handles the handshake, origin check
  and shutdown. The demo cancels its order subscription on socket close.
- `/assets/raw` is a reference for advanced `Hijack` usage. The callback owns
  the returned byte channel and writes the complete HTTP reply itself.

To try the live feed, open a WebSocket request in Postman at
`ws://127.0.0.1:8080/orders/live` and add `Authorization: Bearer demo-user-token`
as a handshake header. Create a customer order using the HTTP collection and
watch for the updated snapshot. The default Relic origin policy rejects
cross-origin browser connections, and the demo doesn't negotiate subprotocols.

## Environment and run

Declared variables and flavor files are configured in `sarus.yaml`. Only those
variables are loaded; OS environment variables override values from the selected file. Generated `AppEnv` selects the configured filename and passes its path to `SarusEnv.load`. With no flavor mapping, the default file is `.env`.

```sh
# From the repository root, generate environment bindings if needed:
dart run sarus_cli:sarus env -d example

# Run from example/:
dart pub get
dart run bin/server.dart
```

The server listens on `HOST` and `PORT` (`0.0.0.0:8080` by default). `sarus
dev` runs it with hot restart when the CLI is activated.

The example exercises `setup()` and `dispose()` using the mock database.
Its integration tests cover restarting on the same port with fresh fixtures
and shutting down the real entrypoint on SIGINT and SIGTERM.

## Postman

Import `.postman/Sarus Store API.postman_collection.json` and start the server.
Requests use `http://127.0.0.1:8080`, the seeded record IDs, and the demo bearer
tokens directly. Use the folders to exercise the user, catalog, order, admin,
and report routes. The login requests demonstrate token issuance. For the
multipart request, select a local file in the `file` form field (for example,
`assets/public/store-info.txt`). The collection also includes static ranges,
the streamed export, raw request inspection and the hijack reference route.

## Verify

```sh
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```

Runtime assets are resolved from the application working directory (run from `example/`). The generated Dockerfile copies `assets/` beside the executable. The repository example uses local path dependencies; generated standalone projects use Git dependencies for Docker builds.
