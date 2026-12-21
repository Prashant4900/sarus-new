# Sarus Store API example

A baseline Sarus backend with six feature modules, native Relic routing, class
based controllers and endpoints, scoped middleware, JSON request handling, and
process-local mock data. The modules demonstrate a small store API rather than
an engine implementation.

## Structure

```text
example/
├── bin/server.dart
├── lib/
│   ├── data/                 # JSON seed fixtures loaded into memory
│   ├── main.dart            # App setup, global config, and root route
│   ├── core/                # Shared in-memory data and auth middleware
│   ├── config/              # AppConfig and generated environment values
│   ├── auth/                # Login controller and protected session endpoint
│   ├── users/               # Authenticated collection and user endpoint
│   ├── catalog/             # Public product list and detail endpoint
│   ├── orders/              # Authenticated order list and creation
│   ├── admin/               # Admin middleware and inventory operations
│   └── reports/             # Admin-only sales summary endpoint
└── test/server_test.dart    # Module and HTTP behavior through SarusTestClient
```

Each module has a `router.dart` and `controller.dart`. Modules that expose a
single resource also use `endpoint.dart` to declare supported HTTP methods.
Middleware is attached to the narrowest useful controller or endpoint scope.
Shared state is passed through constructors, so dependencies stay visible.
The application also installs request ID and security header middleware
globally, while its configured CORS policy is applied by Sarus.

## Mock data and authentication

At application setup, `lib/data/users.json`, `lib/data/products.json`, and
`lib/data/orders.json` are decoded into mutable in-memory collections. Creating an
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
| GET | `/auth/me` | Authenticated | Current session user |
| GET | `/users` | Authenticated | List users |
| GET | `/users/me` | Authenticated | Current user profile |
| GET | `/users/:id` | Authenticated | Read a user profile |
| GET | `/catalog` | Public | List products; optional `?category=` filter |
| GET | `/catalog/:id` | Public | Product details |
| GET | `/orders` | Authenticated | List own orders (admins see all) |
| POST | `/orders` | Authenticated | Create an order with `productId` and `quantity` |
| GET | `/admin/summary` | Admin | Counts and low stock summary |
| PATCH | `/admin/products/:id/stock` | Admin | Set non-negative stock quantity |
| GET | `/reports` | Admin | Order count |
| GET | `/reports/sales` | Admin | Order count and total revenue |

## Environment and run

Declared variables and flavor files are configured in `sarus.yaml`. Only those
variables are loaded; OS environment variables override values from `.env`.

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
and report routes. The login requests demonstrate token issuance.

## Verify

```sh
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```
