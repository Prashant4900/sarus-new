import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sarus_cli/src/env_generator.dart';
import 'package:watcher/watcher.dart';

/// Returns `true` if a file system change at [path] (or move [destination])
/// should trigger a development server restart.
///
/// Matches `.dart` files, `sarus.yaml`, `pubspec.yaml`, and `.env` / `.env.*`
/// files (excluding `.env.example`) and runtime `assets/` outside ignored directories such as
/// `.dart_tool`, `.git`, `build`, `.idea`, and `.vscode`.
bool shouldTriggerRestart(String path, {String? destination}) {
  return _isWatchedPath(path) ||
      (destination != null && _isWatchedPath(destination));
}

bool _isWatchedPath(String rawPath) {
  final segments = p.split(rawPath);
  const ignoredDirs = {'.dart_tool', '.git', 'build', '.idea', '.vscode'};
  if (segments.any(ignoredDirs.contains)) {
    return false;
  }

  final fileName = p.basename(rawPath);
  if (fileName == '.env.example') {
    return false;
  }

  return segments.contains('assets') ||
      fileName.endsWith('.dart') ||
      fileName == 'sarus.yaml' ||
      fileName == 'pubspec.yaml' ||
      fileName == '.env' ||
      fileName.startsWith('.env.');
}

/// Runs a Dart backend entrypoint and automatically restarts it when watched
/// files change during local development.
///
/// Each restart syncs `sarus.env` if configured, stops the running child
/// process, and spawns a fresh `dart run` process (resetting in-memory state).
class DevRunner {
  /// Creates a [DevRunner] targeting [target] inside [workingDirectory].
  new({
    this.workingDirectory = '.',
    this.target = 'bin/server.dart',
    this.port,
    this.flavor,
    this.debounceDuration = const Duration(milliseconds: 250),
    this.shutdownTimeout = const Duration(seconds: 2),
    this.onRestart,
    StringSink? stdoutSink,
    StringSink? stderrSink,
  }) : _stdout = stdoutSink ?? stdout,
       _stderr = stderrSink ?? stderr;

  /// Project directory passed to `dart run` and watched recursively.
  final String workingDirectory;

  /// Server entrypoint script passed to `dart run`.
  final String target;

  /// Optional `PORT` environment variable override passed to the server.
  final int? port;

  /// Optional `APP_ENV` flavor override passed to the server.
  final String? flavor;

  /// Quiet period after a file change before restarting.
  final Duration debounceDuration;

  /// Maximum time to wait for graceful `SIGINT` exit before sending `SIGKILL`.
  final Duration shutdownTimeout;

  /// Optional callback invoked each time the child server process starts.
  final void Function()? onRestart;

  final StringSink _stdout;
  final StringSink _stderr;

  Process? _process;
  StreamSubscription<WatchEvent>? _watchSub;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;
  Timer? _debounceTimer;
  DateTime? _suppressGeneratedUntil;
  Set<String> _envFiles = {};

  bool _isRunning = false;
  bool _isStopping = false;
  bool _isRestarting = false;
  bool _pendingRestart = false;

  /// Whether the dev runner is currently active and watching for changes.
  bool get isRunning => _isRunning;

  /// Syncs `sarus.env` if configured, starts watching [workingDirectory], and
  /// launches the server process.
  ///
  /// Throws a [StateError] if already running or an [ArgumentError] if
  /// [workingDirectory] does not exist.
  Future<void> start() async {
    if (_isRunning) {
      throw StateError('DevRunner is already running.');
    }

    final dir = Directory(workingDirectory);
    if (!dir.existsSync()) {
      throw ArgumentError.value(
        workingDirectory,
        'workingDirectory',
        'Directory does not exist.',
      );
    }

    _isRunning = true;
    _isStopping = false;

    final details = <String>[
      if (flavor != null) 'flavor: $flavor',
      if (port != null) 'port: $port',
    ];
    final suffix = details.isEmpty ? '' : ' (${details.join(', ')})';
    _stdout.writeln('[sarus] Starting dev server ($target)$suffix...');

    await _syncEnv();

    final watcher = DirectoryWatcher(workingDirectory);
    _watchSub = watcher.events.listen(
      _onWatchEvent,
      onError: (Object error) {
        _stderr.writeln('[sarus] File watcher error: $error');
      },
    );
    await watcher.ready;

    await _startProcess();
  }

  /// Stops watching for file changes and terminates the running child process.
  Future<void> stop() async {
    if (!_isRunning) {
      return;
    }

    _isStopping = true;
    _isRunning = false;
    _pendingRestart = false;
    _debounceTimer?.cancel();
    _debounceTimer = null;

    await _watchSub?.cancel();
    _watchSub = null;

    await _stopProcess();
    _stdout.writeln('[sarus] Dev server stopped.');
  }

  void _onWatchEvent(WatchEvent event) {
    if (_isStopping || !_isRunning) {
      return;
    }

    if (!shouldTriggerRestart(event.path) &&
        !_envFiles.contains(p.normalize(p.absolute(event.path)))) {
      return;
    }

    final changedPath = event.path;
    final suppressUntil = _suppressGeneratedUntil;
    if (suppressUntil != null &&
        DateTime.now().isBefore(suppressUntil) &&
        p
            .normalize(changedPath)
            .endsWith(p.normalize(EnvGenerator.generatedDartPath))) {
      return;
    }

    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      unawaited(_restart(reasonPath: changedPath));
    });
  }

  Future<void> _restart({required String reasonPath}) async {
    if (_isStopping || !_isRunning) {
      return;
    }

    if (_isRestarting) {
      _pendingRestart = true;
      return;
    }

    _isRestarting = true;
    try {
      do {
        _pendingRestart = false;
        _stdout.writeln('[sarus] Change detected ($reasonPath). Restarting...');
        await _stopProcess();
        if (_isStopping || !_isRunning) {
          break;
        }
        await _syncEnv();
        if (_isStopping || !_isRunning) {
          break;
        }
        await _startProcess();
      } while (_pendingRestart && !_isStopping && _isRunning);
    } finally {
      _isRestarting = false;
    }
  }

  Future<void> _syncEnv() async {
    try {
      final result = await EnvGenerator.generateIfConfigured(workingDirectory);
      _envFiles = result.envFiles
          .map(
            (file) => p.normalize(p.absolute(p.join(workingDirectory, file))),
          )
          .toSet();
      if (result.changedFiles.isNotEmpty) {
        _suppressGeneratedUntil = DateTime.now().add(
          const Duration(milliseconds: 500),
        );
        _stdout.writeln(
          '[sarus] Synced env files: ${result.changedFiles.join(', ')}.',
        );
      }
    } on Object catch (error) {
      _stderr.writeln('[sarus] Env generation failed: $error');
    }
  }

  Future<void> _startProcess() async {
    final env = Map<String, String>.from(Platform.environment);
    if (port != null) {
      env['PORT'] = '$port';
    }
    if (flavor != null) {
      env['APP_ENV'] = flavor!;
    }

    final process = await Process.start(
      Platform.resolvedExecutable,
      ['run', target],
      workingDirectory: workingDirectory,
      environment: env,
    );

    _process = process;

    _stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_stdout.writeln);

    _stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_stderr.writeln);

    unawaited(
      process.exitCode.then((code) {
        if (identical(_process, process)) {
          _process = null;
          if (!_isStopping && !_isRestarting && _isRunning) {
            _stderr.writeln(
              '[sarus] Server exited with code $code. '
              'Waiting for file changes...',
            );
          }
        }
      }),
    );

    onRestart?.call();
  }

  Future<void> _stopProcess() async {
    final process = _process;
    if (process == null) {
      return;
    }

    _process = null;

    if (Platform.isWindows) {
      process.kill();
    } else {
      process.kill(ProcessSignal.sigint);
    }

    try {
      await process.exitCode.timeout(shutdownTimeout);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    }

    await _stdoutSub?.cancel();
    _stdoutSub = null;
    await _stderrSub?.cancel();
    _stderrSub = null;
  }
}
