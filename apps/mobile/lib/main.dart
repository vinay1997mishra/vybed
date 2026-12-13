import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_svga/flutter_svga.dart';

import 'app/vybed_app.dart';
import 'infra/crash_reporter.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // SVGA disk cache (2026-12-07, Mr. Wrong): a gift SVGA downloaded once
  // stays on disk for a year (200 MB cap) instead of re-downloading on
  // every gift — the built-in SVGACache handles the files, this only
  // sets how long and how much it may keep.
  SVGACache.shared.setMaxAge(const Duration(days: 365));
  SVGACache.shared.setMaxCacheSize(200 * 1024 * 1024);
  // Image decode cache cap (2026-12-13 perf): big DPs/GIFs must not
  // fill memory on low-end phones; decoded images evict past 80 MB.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 80 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 300;
  CrashReporter.install();
  runZonedGuarded(
    () => runApp(const VybeDApp()),
    (error, stack) => CrashReporter.report(error.toString(), stack: stack),
  );
}
