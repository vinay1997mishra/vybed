// Automatic crash reports (Mr. Wrong, 2026-11-24): uncaught Flutter
// errors and async zone errors are sent to POST /api/crash-report
// with the screen + device attached. Fire-and-forget and never throws;
// the same error is not re-sent within 60 seconds, so a crash loop
// cannot spam the owner or the server.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'app_route_observer.dart';
import 'backend_api.dart';
import 'device_info.dart';

class CrashReporter {
  static BackendApi? _backend;
  static String Function()? _userIdProvider;
  static bool _installed = false;
  static String _lastError = '';
  static DateTime _lastSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  static final Map<String, DateTime> _problemSentAt = {};
  static Map<String, String>? _cachedInfo;
  static Timer? _freezeTimer;
  static DateTime _lastTick = DateTime.now();
  static final _ResumeObserver _resumeObserver = _ResumeObserver(() {
    _lastTick = DateTime.now();
  });

  static void configure({
    required BackendApi backend,
    required String Function() userId,
  }) {
    _backend = backend;
    _userIdProvider = userId;
    BackendApi.onProblem = ({
      required String type,
      required String route,
      int? durationMs,
      String? errorCode,
      String? giftId,
      String? roomId,
    }) {
      unawaited(reportProblem(
        type: type,
        route: route,
        durationMs: durationMs,
        errorCode: errorCode,
        giftId: giftId,
        roomId: roomId,
      ));
    };
  }

  static void install() {
    if (_installed) return;
    _installed = true;
    FlutterError.onError = (details) {
      // Keep the default behaviour (red screen in debug, log in release).
      FlutterError.presentError(details);
      unawaited(report(details.exceptionAsString(), stack: details.stack));
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(report(error.toString(), stack: stack));
      return true;
    };
    // Ghost2 app-problem tool (2026-12-19): slow screen aur atakna
    // app ke andar se hi pata chale. Ek hi problem 60 second me
    // dobara nahi jati, app slow karne wala kaam kuch nahi hai.
    SchedulerBinding.instance.addTimingsCallback((timings) {
      if (timings.isEmpty) return;
      final slowest = timings
          .map((t) => t.totalSpan.inMilliseconds)
          .fold<int>(0, (a, b) => a > b ? a : b);
      if (slowest >= 700) {
        unawaited(reportProblem(
          type: 'slow_screen',
          route: AppRouteObserver.currentRouteName,
          durationMs: slowest,
        ));
      }
    });
    WidgetsBinding.instance.addObserver(_resumeObserver);
    _lastTick = DateTime.now();
    _freezeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      final gap = now.difference(_lastTick).inMilliseconds;
      _lastTick = now;
      final state = WidgetsBinding.instance.lifecycleState;
      if (gap >= 3500 && state == AppLifecycleState.resumed) {
        unawaited(reportProblem(
          type: 'freeze',
          route: AppRouteObserver.currentRouteName,
          durationMs: gap,
        ));
      }
    });
  }

  static Future<bool> report(String error, {StackTrace? stack}) async {
    try {
      final backend = _backend;
      final userId = _userIdProvider?.call() ?? '';
      if (backend == null || userId.isEmpty) return false;
      final trimmed = error.trim();
      if (trimmed.length < 3) return false;
      final now = DateTime.now();
      if (trimmed == _lastError &&
          now.difference(_lastSentAt).inSeconds < 60) {
        return false;
      }
      _lastError = trimmed;
      _lastSentAt = now;
      final info = await collectDeviceInfo();
      return await backend.submitCrashReport(
        userId: userId,
        error: trimmed,
        stack: stack?.toString() ?? '',
        route: info['route'] ?? '',
        deviceInfo: deviceInfoSummary(info),
        appVersion: info['app_version'] ?? '',
      );
    } catch (_) {
      return false;
    }
  }

  /// Ghost2 problem report: slow/atakna/gift/awaaz. Chat text, awaaz
  /// ya pic kabhi nahi jati — sirf type, screen, samay aur code.
  static Future<bool> reportProblem({
    required String type,
    String route = '',
    int? durationMs,
    String? errorCode,
    String? giftId,
    String? roomId,
    String message = '',
  }) async {
    try {
      final backend = _backend;
      final userId = _userIdProvider?.call() ?? '';
      if (backend == null || userId.isEmpty) return false;
      final key = '$type|$route|${errorCode ?? ''}|${giftId ?? ''}';
      final now = DateTime.now();
      final last = _problemSentAt[key];
      if (last != null && now.difference(last).inSeconds < 60) {
        return false;
      }
      _problemSentAt[key] = now;
      final info = _cachedInfo ??= await collectDeviceInfo();
      return await backend.submitProblemReport(
        userId: userId,
        type: type,
        route: route.isNotEmpty ? route : (info['route'] ?? ''),
        durationMs: durationMs,
        errorCode: errorCode ?? '',
        giftId: giftId ?? '',
        roomId: roomId ?? '',
        message: message,
        deviceInfo: deviceInfoSummary(info),
        appVersion: info['app_version'] ?? '',
      );
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _backend = null;
    _userIdProvider = null;
    _installed = false;
    _lastError = '';
    _lastSentAt = DateTime.fromMillisecondsSinceEpoch(0);
    _problemSentAt.clear();
    _cachedInfo = null;
    _freezeTimer?.cancel();
    _freezeTimer = null;
    BackendApi.onProblem = null;
  }
}

class _ResumeObserver extends WidgetsBindingObserver {
  _ResumeObserver(this.onResumed);

  final void Function() onResumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResumed();
  }
}
