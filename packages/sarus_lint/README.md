# sarus_lint

Custom lint and analyzer rules for Sarus application templates and user apps, built on top of Dart's official [`lints`](https://pub.dev/packages/lints) package.

## Usage

Add `sarus_lint` to `dev_dependencies` in `pubspec.yaml`, then include it in `analysis_options.yaml`:

```yaml
include: package:sarus_lint/analysis_options.yaml
```

Customize rules in `lib/analysis_options.yaml`.
