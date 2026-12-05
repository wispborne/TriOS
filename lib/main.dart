import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:app_links/app_links.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:scaled_app/scaled_app.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:toastification/toastification.dart';
import 'package:trios/chipper/utils.dart';
import 'package:trios/onboarding/onboarding_page.dart';
import 'package:trios/trios/constants.dart';
import 'package:trios/trios/deep_link/deep_link_handler.dart';
import 'package:trios/trios/deep_link/deep_link_parser.dart';
import 'package:trios/trios/deep_link/protocol_registration.dart';
import 'package:trios/trios/deep_link/single_instance_manager.dart';
import 'package:trios/trios/self_updater/script_generator.dart';
import 'package:trios/trios/self_updater/self_updater.dart';
import 'package:trios/trios/settings/app_settings_logic.dart';
import 'package:trios/trios/settings/settings.dart';
import 'package:trios/utils/dialogs.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/utils/logging.dart';
import 'package:trios/vram_estimator/vram_estimator_page.dart';
import 'package:trios/widgets/conditional_wrap.dart';
import 'package:trios/widgets/moving_tooltip.dart';
import 'package:trios/trios/toasts/widgets/april_fools_2026_toast.dart';
import 'package:trios/trios/toasts/widgets/post_update_toast.dart';
import 'package:trios/widgets/restartable_app.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart';

import 'app_shell.dart';
import 'trios/app_state.dart';

Object? loggingError;

/// The WebView2 environment the in-app browser runs in, on Windows.
///
/// Made the first time something asks for one, not at startup. Making it starts
/// half a dozen Edge processes that come to about three hundred megabytes, and
/// most people never open a web page in TriOS at all. Null on platforms that do
/// not need one, on machines with no WebView2 installed, and for the moment it
/// takes to start.
final webViewEnvironment = FutureProvider<WebViewEnvironment?>((ref) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return null;

  try {
    if (await WebViewEnvironment.getAvailableVersion() == null) return null;

    final userDataFolder = Constants.configDataFolderPath.path;
    final environment = await WebViewEnvironment.create(
      settings: WebViewEnvironmentSettings(userDataFolder: userDataFolder),
    );
    Fimber.i("WebView2 environment started. Data folder: $userDataFolder");
    return environment;
  } catch (error, stackTrace) {
    Fimber.w(
      "Error creating WebView2 environment: $error",
      ex: error,
      stacktrace: stackTrace,
    );
    return null;
  }
});

/// Whether the previous session crashed (running.lock was present at startup).
bool didPreviousSessionCrash = false;

List<Future<void> Function(BuildContext)> onAppLoadedActions = [];

Future<Rect> _convertLogicalToPhysicalPixels(Rect r) async {
  final p = await ScreenRetriever.instance.getPrimaryDisplay();
  final d = (await ScreenRetriever.instance.getAllDisplays()).firstWhere(
    (d) => (((d.visiblePosition ?? Offset.zero) & (d.visibleSize ?? d.size))
        .contains(r.center)),
    orElse: () => p,
  );
  final s = (d.scaleFactor ?? 1).toDouble();
  return Rect.fromLTWH(r.left * s, r.top * s, r.width * s, r.height * s);
}

/// Window size used when nothing is saved, or when the saved size is unusable.
const _defaultWindowSize = Size(1050, 800);

/// The whole area covered by every display, in logical pixels.
///
/// Uses each display's full size rather than its work area, because this is a
/// ceiling on how big a window may be, not a question of what the user can see.
Rect _desktopBounds(List<Display> displays) => displays
    .map((d) => (d.visiblePosition ?? Offset.zero) & d.size)
    .reduce((a, b) => a.expandToInclude(b));

/// Caps a saved window size to something the machine can actually draw.
///
/// A window bigger than the whole desktop is a bad reading rather than a real
/// preference, and an extreme one is fatal: graphics drivers commonly refuse a
/// surface longer than 8192 pixels on a side, so the window opens blank and the
/// app dies. That repeats on every launch and survives reinstalling, because
/// the size lives in the settings file and not in the install folder.
Future<Rect> _clampWindowFrameToDesktop(Rect frame) async {
  final displays = await ScreenRetriever.instance.getAllDisplays();
  if (displays.isEmpty) return frame;
  final desktop = _desktopBounds(displays);

  double usable(double saved, double fallback, double limit) {
    if (!saved.isFinite || saved <= 0) return fallback;
    return math.min(saved, limit);
  }

  return Rect.fromLTWH(
    frame.left.isFinite ? frame.left : 0,
    frame.top.isFinite ? frame.top : 0,
    usable(frame.width, _defaultWindowSize.width, desktop.width),
    usable(frame.height, _defaultWindowSize.height, desktop.height),
  );
}

/// Whether window bounds reported by the OS are worth saving. GTK and Windows
/// can both hand back an unconstrained size while the window is changing state,
/// and saving that would leave the next launch unable to start.
Future<bool> _isWindowFrameWorthSaving(Rect frame) async {
  if (!frame.width.isFinite || !frame.height.isFinite) return false;
  if (frame.width <= 0 || frame.height <= 0) return false;
  final displays = await ScreenRetriever.instance.getAllDisplays();
  if (displays.isEmpty) return true;
  final desktop = _desktopBounds(displays);
  return frame.width <= desktop.width && frame.height <= desktop.height;
}

Future<void> _ensureWindowIsVisible() async {
  Rect vis(Display d) {
    final o = d.visiblePosition ?? Offset.zero, s = d.visibleSize ?? d.size;
    return Rect.fromLTWH(o.dx, o.dy, s.width, s.height);
  }

  final display = await ScreenRetriever.instance.getAllDisplays();
  if (display.isEmpty) return;

  final bounds = await windowManager.getBounds();
  if (display.any((d) {
    final r = vis(d);
    return r.overlaps(bounds) || r.contains(bounds.center);
  })) {
    return;
  }

  final t = await ScreenRetriever.instance.getPrimaryDisplay();
  final r = vis(t), s = (t.scaleFactor ?? 1).toDouble();
  await windowManager.setBounds(
    Rect.fromLTWH(
      r.left * s,
      r.top * s,
      math.min(bounds.width, r.width) * s,
      math.min(bounds.height, r.height) * s,
    ),
  );
}

/// Resizes the window by one pixel and back, so the app redraws at the right
/// size.
///
/// On Windows the app sometimes keeps drawing at the size the window had before
/// startup resized it. The picture ends up in the wrong place inside the window,
/// squashed or with a black gap, or the whole window stays black. The app's own
/// idea of the window size is right the whole time. It's the drawing surface
/// underneath that's out of date, and nothing in Dart can see or set it. An
/// actual resize is the only thing that rebuilds it, which is why dragging the
/// window edge clears the problem. This does the same thing once,
/// automatically. The real bug is in Flutter's Windows code; this works around
/// it.
Future<void> _nudgeWindowToRedraw() async {
  if (!Platform.isWindows) return;

  try {
    // Wait until a frame has actually been drawn, so the resize doesn't land in
    // the same startup gap that causes the problem.
    await WidgetsBinding.instance.endOfFrame;

    // A maximized window is sized by Windows, and setting bounds would only
    // un-maximize it.
    if (await windowManager.isMaximized()) return;

    final bounds = await windowManager.getBounds();
    await windowManager.setBounds(
      Rect.fromLTWH(bounds.left, bounds.top, bounds.width, bounds.height + 1),
    );
    await windowManager.setBounds(bounds);
  } catch (e) {
    Fimber.w("Unable to nudge the window into redrawing.", ex: e);
  }
}

final shouldDebugRiverpod = false;

void main(List<String> args) async {
  double scaleFactorCallback(Size deviceSize) {
    return 1;
  }

  try {
    ScaledWidgetsFlutterBinding.ensureInitialized(
      scaleFactor: scaleFactorCallback,
    );
  } catch (e) {
    print("Error initializing Flutter widgets.");
  }

  // Flutter's own image cache defaults to 1000 pictures / 100 MB and never
  // gives that back. TriOS shows lots of small icons and sprites, so a
  // smaller budget holds the same number of useful pictures; anything that
  // falls out is re-read from disk in milliseconds.
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 32 * 1024 * 1024
    ..maximumSize = 400;

  // REMOVED because it was causing a bunch of instances to appear for some people when they updated.
  // Windows: If another instance is already running, bring it to the foreground instead of opening a new instance.
  // (allow one debug + one release to be able to compare)
  // await WindowsSingleInstance.ensureSingleInstance(
  //   args,
  //   "wisp_trios${kDebugMode ? "_dev" : ""}${Constants.version}",
  //   onSecondWindow: (args) {
  //     print(args);
  //   },
  // );

  // Test runs set TRIOS_DATA_DIR so they never touch the real settings.
  final dataDirOverride = Platform.environment['TRIOS_DATA_DIR'];
  Constants.configDataFolderPath =
      dataDirOverride != null && dataDirOverride.isNotEmpty
      ? (Directory(dataDirOverride)..createSync(recursive: true))
      : await getApplicationSupportDirectory();
  try {
    print("Initializing TriOS logging framework...");
    configureLogging(
      LoggingSettings(
        printPlatformInfo: true,
        shouldDebugRiverpod: shouldDebugRiverpod,
      ),
    );
    Fimber.i("${Constants.appName} v${Constants.version} logging started.");
    Fimber.i(
      "Platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}.",
    );
  } catch (ex) {
    print("Error initializing logging. $ex");
    loggingError = ex;
  }

  // Deep link reception. Windows/Linux deliver the launch URI on argv (the
  // native runner forwards it); macOS delivers it via app_links (openURLs).
  appLinks = AppLinks();
  String? launchDeepLink;
  if (Platform.isMacOS) {
    try {
      final initialLink = await appLinks.getInitialLink();
      if (initialLink != null && initialLink.scheme == deepLinkScheme) {
        launchDeepLink = initialLink.toString();
      }
      // macOS single-instances .app bundles at the OS level, so no manual
      // forwarding is needed; app_links' uriLinkStream delivers warm-start URIs.
    } catch (e) {
      Fimber.w('Error checking initial deep link: $e');
    }
  } else {
    launchDeepLink = SingleInstanceManager.extractDeepLinkFromArgs(args);
  }

  if (launchDeepLink != null &&
      !SingleInstanceManager.claimLaunchDeepLink(launchDeepLink)) {
    // This process already handled that link; we're seeing it again because a
    // hot restart re-ran main() and the link outlived the Dart isolate.
    Fimber.i('Launch deep link already handled, ignoring: $launchDeepLink');
    launchDeepLink = null;
  }

  // Single-instance + crash detection via running.lock (contains the owner PID).
  // On Windows/Linux a deep-link launch that finds a live instance forwards the
  // link to it and exits; this also serializes two simultaneous cold launches.
  try {
    final lockResult = SingleInstanceManager.acquireLockOrForward(
      deepLink: Platform.isMacOS ? null : launchDeepLink,
    );
    if (lockResult == LockAcquisition.forwardedAndShouldExit) {
      exit(0);
    }
    didPreviousSessionCrash = lockResult == LockAcquisition.tookOverStaleLock;
    if (didPreviousSessionCrash) {
      Fimber.w("Previous session did not exit cleanly (stale running.lock).");
    }
  } catch (e) {
    Fimber.w("Error managing running.lock file: $e");
  }

  if (launchDeepLink != null) {
    // Cold start with a deep link — store for processing once the app loads.
    pendingDeepLinkUri = launchDeepLink;
    Fimber.i('Cold-start deep link: $pendingDeepLinkUri');
  }

  // Migrate old cache files into the new cache/ subdirectory.
  await _migrateCacheFiles();

  try {
    final locale = PlatformDispatcher.instance.locale;
    Intl.defaultLocale = locale.toLanguageTag();
    await initializeDateFormatting(Intl.defaultLocale ?? "en_US", null);
  } catch (ex) {
    Fimber.w("Error initializing date formatting.", ex: ex);
  }

  try {
    await windowManager.ensureInitialized();
  } catch (ex) {
    Fimber.e("Error initializing!", ex: ex);
  }

  final SettingsFileManager fileManager = SettingsFileManager();

  bool allowCrashReporting = false;
  Settings? settings;

  // Read existing app settings
  try {
    settings = fileManager.loadSync();
  } catch (e) {
    Fimber.e("Error reading app settings.", ex: e);
    onAppLoadedActions.add((context) async {
      await showAlertDialog(
        context,
        title: "TriOS Settings Reset",
        content:
            "Your ${Constants.appName} settings have been reset."
            "\nThis may be due to an update or a broken settings file."
            "\n\nPlease check your settings. Your mods have not been affected."
            "\n\n\nError: \n$e",
      );
    });
  }

  // Show onboarding if crash reporting is not set.
  if (settings?.allowCrashReporting == null) {
    onAppLoadedActions.add((context) async {
      showDialog(
        context: context,
        builder: (context) => const OnboardingCarousel(),
        barrierDismissible: false,
      );
    });
  }

  // Show deep link protocol registration toast for existing users who haven't been asked.
  if (settings?.allowCrashReporting != null &&
      settings?.deepLinkProtocolRegistered == null) {
    onAppLoadedActions.add((context) async {
      toastification.showCustom(
        context: context,
        autoCloseDuration: const Duration(seconds: 15),
        builder: (context, item) => _DeepLinkRegistrationToast(item: item),
      );
    });
  }

  // Fix the protocol handler if TriOS was moved since it was registered.
  if (settings?.deepLinkProtocolRegistered == true) {
    ProtocolRegistration.ensureRegistered();
  }

  // Show changelog notification if post-update.
  try {
    if (settings?.showChangelogNextLaunch == true) {
      onAppLoadedActions.add((context) async {
        toastification.showCustom(
          context: context,
          autoCloseDuration: Duration(milliseconds: 8000),
          builder: (context, item) => PostUpdateToast(item: item),
        );
      });
    }
  } catch (e) {
    Fimber.w("Error checking for changelog notification.", ex: e);
  }

  // April Fools 2026: Show Delta Core toast on April 1st if user hasn't seen it.
  try {
    final now = DateTime.now();
    if (settings?.showAprilFools2026 == null &&
        now.month == 4 &&
        now.day == 1 &&
        now.year == 2026) {
      onAppLoadedActions.add((context) async {
        toastification.showCustom(
          context: context,
          builder: (context, item) => AprilFools2026Toast(item),
        );
      });
    }
  } catch (e) {
    Fimber.w("Error checking for April Fools toast.", ex: e);
  }

  if (settings != null) {
    try {
      fileManager.writeSync(settings.copyWith(showChangelogNextLaunch: false));
    } catch (e) {
      Fimber.w("Error writing changelog notification setting.", ex: e);
    }
  }

  // Size and place the window before the app starts drawing. On Windows the
  // window appears with the app's first frame. Resizing it after that
  // sometimes left the app drawing at the old size, or left the window black
  // until the user resized it by hand.
  try {
    setWindowTitle(Constants.appTitle);
  } catch (e) {
    Fimber.e("Error setting window title.", ex: e);
  }
  const minSize = Size(1050, 700);

  // Restore window position and size
  Rect windowFrame = Rect.fromLTWH(
    settings?.windowXPos ?? 0,
    settings?.windowYPos ?? 0,
    settings?.windowWidth ?? _defaultWindowSize.width,
    settings?.windowHeight ?? _defaultWindowSize.height,
  );
  try {
    windowFrame = await _clampWindowFrameToDesktop(windowFrame);
    setWindowFrame(await _convertLogicalToPhysicalPixels(windowFrame));

    // If the window is off screen, move it to the first display.
    await _ensureWindowIsVisible();
  } catch (e) {
    Fimber.e("Error restoring window position and size.", ex: e);
  }

  // Set up Sentry
  try {
    allowCrashReporting = settings?.allowCrashReporting ?? false;
    modifyLoggingSettings(
      (s) => s.copyWith(allowSentryReporting: allowCrashReporting),
    );
  } catch (e) {
    Fimber.w("Error reading crash reporting setting.", ex: e);
  }

  // Actually it's fine, just don't fuck up.
  // Don't use Sentry in debug mode, ever.
  // There's a max error limit and UI rendering errors send a million errors.
  // if (allowCrashReporting && kDebugMode == false) {
  if (allowCrashReporting) {
    try {
      await SentryFlutter.init(
        (options) {
          options = configureSentry(options, settings);
        },
        appRunner: () {
          Fimber.i("Sentry initialized.");
          _runTriOS(settings, withSentry: true);
        },
      );
    } catch (e) {
      Fimber.e("Error initializing Sentry.", ex: e);
      _runTriOS(settings, withSentry: false);
    }
  } else {
    _runTriOS(settings, withSentry: false);
  }

  try {
    windowManager.waitUntilReadyToShow(
      // No size here: the window was already sized above, and resizing it
      // again after it appears is what leaves it black.
      WindowOptions(minimumSize: minSize),
      () async {
        await windowManager.setPreventClose(true);
        await windowManager.show();
        await windowManager.focus();
        if (settings?.isMaximized ?? false) {
          windowManager.maximize();
        }
        await _nudgeWindowToRedraw();
      },
    );
  } catch (e) {
    Fimber.e("Error showing the window.", ex: e);
  }

  // Clean up old files.
  final filePatternsToClean = [
    logFileName,
    ScriptGenerator.SELF_UPDATE_FILE_NAME,
  ];
  try {
    currentDirectory.list().listen((file) {
      if (file is File) {
        for (var pattern in filePatternsToClean) {
          if (file.path.toLowerCase().contains(pattern.toLowerCase())) {
            try {
              file.delete();
            } catch (e) {
              Fimber.e("Error deleting file: $file", ex: e);
            }
          }
        }
      }
    });
  } catch (e) {
    Fimber.e("Error cleaning up old files.", ex: e);
  }

  runZonedGuarded(
    () {
      SelfUpdater.cleanUpOldUpdateFiles();
    },
    (error, stackTrace) {
      Fimber.w("Error cleaning up old self-update files.", ex: error);
    },
  );
}

/// Moves legacy cache files from [Constants.configDataFolderPath] into the
/// `cache/` subdirectory so all caches live in one place.
Future<void> _migrateCacheFiles() async {
  const filesToMigrate = [
    'trios_version_checker_cache.json',
    'TriOS-VRAM_CheckerCache.json',
  ];

  try {
    final configDir = Constants.configDataFolderPath;
    final cacheDir = Constants.cacheDirPath;

    for (final fileName in filesToMigrate) {
      final oldFile = File(p.join(configDir.path, fileName));
      if (await oldFile.exists()) {
        if (!await cacheDir.exists()) {
          await cacheDir.create(recursive: true);
        }
        final newFile = File(p.join(cacheDir.path, fileName));
        if (!await newFile.exists()) {
          await oldFile.rename(newFile.path);
          Fimber.i('Migrated $fileName to cache/');
        } else {
          // New file already exists, just delete the old one.
          await oldFile.delete();
          Fimber.i('Deleted old $fileName (already exists in cache/)');
        }
      }
    }
  } catch (e) {
    Fimber.w('Error migrating cache files', ex: e);
  }
}

// ignore: missing_provider_scope
void _runTriOS(Settings? appSettings, {required bool withSentry}) => runApp(
  RestartableApp(
    child: ConditionalWrap(
      condition: withSentry,
      wrapper: (appWidget) => SentryWidget(child: appWidget),
      child: ProviderScope(
        retry: (retryCount, error) =>
            null, // disable automatic retry added in riverpod 3.0
        observers: shouldDebugRiverpod ? [RiverpodDebugObserver()] : [],
        child: ExcludeSemantics(
          excluding:
              Platform.isLinux &&
              appSettings?.enableAccessibilitySemanticsOnLinux != true,
          child: TriOSApp(),
        ),
      ),
    ),
  ),
);

class TriOSApp extends ConsumerStatefulWidget {
  const TriOSApp({super.key});

  @override
  TriOSAppState createState() => TriOSAppState();
}

class TriOSAppState extends ConsumerState<TriOSApp> with WindowListener {
  /// Guards against saving window position during startup, before the window
  /// has been fully positioned. The "show" event can fire before the restored
  /// position from [setWindowFrame] is applied, which would overwrite the
  /// correct saved position with stale/default coordinates.
  bool _startupComplete = false;

  @override
  void initState() {
    super.initState();

    // Initialize deep link handler (listens for URIs, processes pending cold-start link).
    ref.read(deepLinkHandlerProvider);

    // Allow window position saving after a short delay so that startup
    // events ("show", etc.) don't overwrite the restored position.
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) _startupComplete = true;
    });

    ref.listenManual(AppState.mods, (_, variants) {
      if (ref.read(
        appSettings.select((value) => value.allowCrashReporting ?? false),
      )) {
        try {
          final mods = variants.orEmpty().toList();
          final variantInfo = mods
              .flatMap((mod) => mod.modVariants)
              .map(
                (v) =>
                    "${v.isEnabled(mods) ? "E" : "X"} ${v.modInfo.id} ${v.modInfo.version}",
              )
              .sorted();

          Sentry.configureScope((scope) {
            scope.setContexts(sentryModsContextKey, variantInfo);
          });
        } catch (e) {
          Fimber.e("Error setting Sentry scope.", ex: e);
        }
      }
    });

    windowManager.addListener(this);
    // loadDefaultLog(ref);
  }

  @override
  Widget build(BuildContext context) {
    final currentTheme = ref.watch(AppState.themeData).value;

    if (currentTheme == null) {
      return const SizedBox();
    }

    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title:
          "${context.appNameWithModifiers(ref.watch(appSettings.select((s) => s.themeModifiers)))}v${Constants.version}",
      theme: currentTheme.themeData,
      themeMode: currentTheme.themeData.brightness == Brightness.light
          ? ThemeMode.light
          : ThemeMode.dark,
      debugShowCheckedModeBanner: false,
      darkTheme: currentTheme.themeData,
      // Packages we depend on (toastification, fl_chart, ...)
      // still use the old built-in `package:flutter/material.dart`, whose
      // Theme/ThemeData/MaterialLocalizations are different classes from
      // material_ui's. This copies our theme across so their widgets don't fall
      // back to Flutter's default colors. Remove once they've all moved to
      // material_ui.
      builder: (context, child) => HideTooltipsWhileScrolling(
        // ignore: deprecated_member_use
        child: MaterialUiCompatibilityBridge(child: child!),
      ),
      home: const ToastificationConfigProvider(
        config: ToastificationConfig(
          alignment: Alignment.bottomRight,
          animationDuration: Duration(milliseconds: 200),
          itemWidth: 450,
        ),
        child: AppShell(child: VramEstimatorPage()),
      ),
    );
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() async {
    // Use the already-cached window state from settings instead of querying
    // native window properties. On Linux/GTK, the underlying widget may already
    // be partially destroyed by the time onWindowClose fires, causing
    // gtk_window_is_maximized() to segfault (GTK_IS_WIDGET assertion failure).
    // The state is kept current by _saveWindowPosition() which runs on every
    // relevant window event (move, resize, maximize, etc.).
    try {
      final currentSettings = ref.read(appSettings);
      SettingsFileManager().writeSync(currentSettings);
      Fimber.i("Window position flushed to disk on close.");
    } catch (e) {
      Fimber.w("Error saving window position on close: $e");
    }

    await windowManager.hide();
    try {
      final lockFile = File(
        '${Constants.configDataFolderPath.path}/running.lock',
      );
      // Only delete the lock if we own it — a coexisting instance must not
      // remove the primary's lock.
      if (await lockFile.exists() && SingleInstanceManager.ownsLock()) {
        await lockFile.delete();
        Fimber.i("running.lock deleted on clean exit.");
      }
    } catch (e) {
      Fimber.w("Error deleting running.lock: $e");
    }
    if (Platform.isWindows) {
      // TLDR; fixes crash-on-quit that was blowing up Sentry and Event Viewer.
      // Neither exit(0) nor windowManager.destroy() exits cleanly on Windows:
      //   - exit(0) → CRT atexit chain crashes in dcomp.dll because the engine's
      //     DirectComposition swap chain is still alive at teardown.
      //   - destroy() → flutter_windows.dll access-violates during WindowProc
      //     teardown (0xc000041d fatal user-callback exception).
      // On Windows, Process.killPid(pid, sigkill) calls TerminateProcess, which
      // skips CRT atexit, DLL_PROCESS_DETACH, and static destructors entirely.
      Process.killPid(pid, ProcessSignal.sigkill);
    } else {
      exit(0);
    }
  }

  void _saveWindowPosition() async {
    if (!_startupComplete) return;

    final windowFrame = await windowManager.getBounds();
    final isMaximized = await windowManager.isMaximized();

    // Don't save window size if minimized, we want to restore to the previous size.
    if (!await windowManager.isMinimized()) {
      // A maximized window doesn't write its size, so only a size that will
      // actually be restored needs checking.
      if (!isMaximized && !await _isWindowFrameWorthSaving(windowFrame)) {
        Fimber.w("Ignoring bad window bounds from the OS: $windowFrame");
        return;
      }
      ref
          .read(appSettings.notifier)
          .update(
            (state) => _applyWindowFrame(state, windowFrame, isMaximized),
          );
    }

    // try {
    //   final config = ConfigManager("TriOS-config.json");
    //   await config.readConfig();
    //   await config.setConfig({
    //     "windowXPos": windowFrame.left,
    //     "windowYPos": windowFrame.top,
    //     "windowWidth": windowFrame.width,
    //     "windowHeight": windowFrame.height,
    //     "isMaximized": isMaximized,
    //   });
    //   Fimber.i("Saved config to ${config.file}");
    // } catch (e) {
    //   Fimber.e("Error saving window position to config file.", ex: e);
    // }
  }

  /// Returns [current] settings with window frame values applied.
  /// If maximized, only the maximized flag is updated so that restoring the
  /// window keeps the previous non-maximized size.
  static Settings _applyWindowFrame(
    Settings current,
    Rect windowFrame,
    bool isMaximized,
  ) {
    if (isMaximized) {
      return current.copyWith(isMaximized: isMaximized);
    }
    return current.copyWith(
      windowXPos: windowFrame.left,
      windowYPos: windowFrame.top,
      windowWidth: windowFrame.width,
      windowHeight: windowFrame.height,
      isMaximized: isMaximized,
    );
  }

  @override
  void onWindowEvent(String eventName) {
    if (Platform.isLinux && eventName == "focus") {
      // Linux doesn't have a "moved" event like Windows and MacOS.
      _saveWindowPosition();
    } else if (eventName != "blur" &&
        eventName != "focus" &&
        eventName != "move" &&
        eventName != "resize") {
      _saveWindowPosition();
    }

    if (eventName == "focus") {
      ref.read(AppState.isWindowFocused.notifier).update((state) => true);
    } else if (eventName == "blur") {
      ref.read(AppState.isWindowFocused.notifier).update((state) => false);
    }
  }
}

/// Toast shown to existing users prompting them to enable deep link protocol registration.
class _DeepLinkRegistrationToast extends ConsumerWidget {
  final ToastificationItem item;

  const _DeepLinkRegistrationToast({required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 32),
      child: Card(
        elevation: 8,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Icon(Icons.link, size: 32),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '"Install with TriOS" link support',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Enable support for "Install with TriOS" buttons on the forum?'
                      '\nYou can always change this on the Settings page.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () {
                            ref
                                .read(appSettings.notifier)
                                .update(
                                  (s) => s.copyWith(
                                    deepLinkProtocolRegistered: false,
                                  ),
                                );
                            toastification.dismiss(item);
                          },
                          child: const Text('No thanks'),
                        ),
                        FilledButton(
                          onPressed: () async {
                            final settings = ref.read(appSettings.notifier);
                            final result = await ProtocolRegistration.register();
                            // A failed registration leaves the setting off.
                            settings.update(
                              (s) => s.copyWith(
                                deepLinkProtocolRegistered: result.succeeded,
                              ),
                            );
                            toastification.dismiss(item);
                            final dialogContext =
                                rootNavigatorKey.currentContext;
                            if (!result.succeeded &&
                                dialogContext != null &&
                                dialogContext.mounted) {
                              showAlertDialog(
                                dialogContext,
                                title: "Error",
                                content: ProtocolRegistration.failureMessage(
                                  result,
                                ),
                              );
                            }
                          },
                          child: const Text('Enable'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
