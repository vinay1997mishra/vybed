// Single-page + navigation-lock rule (Mr. Wrong, 2026-12-07):
// - Koi bhi tab karne par ek hi page khulna chahiye — lagatar 10 baar
//   tab karo tab bhi sirf 1 page khule, duplicate pages kabhi nahi.
// - Ek page khula ho to jab tak wo band na ho, tab tak dusra page
//   nahi khulega (page, bottom sheet ya dialog — koi bhi).
// - Kisi bhi tab me same time par sirf ek ka hi response hoga.
// EXCEPTION — game bet: bet buttons par ye rule NAHI lagta. Game me
// kitni baar bhi touch karke bet laga sakte hain, har tap par bet
// lagna chahiye. Isliye bet handlers NavGuard use NAHI karte.
//
// How it works: sirf sabse upar wala route (top route) hi agla
// page/sheet/dialog khol sakta hai. Kisi dhake hue (covered) page par
// tap karke khola gaya page ignore ho jata hai. Khule hue page ke
// andar se khola gaya page (uske apne context se) allowed hai, kyunki
// wo usi page ka hissa hai — jaise sheet ke andar se confirm dialog.
// Har open call Flutter wale function jaisi hi signature rakhta hai,
// taaki call sites par sirf naam badalna pade. Blocked open pehle ek
// chhota settle delay deta hai (pop-then-open race, 2026-12-09), phir
// drop + log hota hai — kabhi silent nahi.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_ui/material_ui.dart' as ui;

import '../infra/app_route_observer.dart';

class NavGuard {
  NavGuard._();

  /// How long a dropped open waits for a just-popped dialog/sheet to
  /// finish closing before giving up (bug fix, 2026-12-09). Same order
  /// as the 220ms pop-then-open delay already used in room_screen.dart.
  static const Duration _popSettleDelay = Duration(milliseconds: 250);

  /// Dropped opens since app start (bug fix, 2026-12-09): a lightweight
  /// release-safe count of taps that did nothing, so a "dead tap" is
  /// visible in diagnostics instead of silent. Never throws.
  static int droppedOpens = 0;

  /// Logs a dropped open: full detail in debug, just the count in
  /// release (no crash, no toast — the tap is still dropped, but it is
  /// no longer invisible).
  static void _logDropped(String what, BuildContext context) {
    droppedOpens++;
    if (kDebugMode) {
      final top = AppRouteObserver.topRoute;
      final mine = ModalRoute.of(context);
      debugPrint(
        'NavGuard: dropped $what — top route is '
        '${top == null ? 'none' : top.runtimeType}, caller route is '
        '${mine == null ? 'none' : mine.runtimeType}',
      );
    }
  }

  /// Pop-then-open race (bug fix, 2026-12-09): the caller just popped a
  /// dialog/sheet and immediately opens the next page, but the pop has
  /// not landed yet so this context's route is still not the top route.
  /// Give the pop one short settle delay, then re-check. A root-
  /// navigator fallback was NOT used: it would stack the new page/sheet
  /// above the still-open dialog and break the one-page-at-a-time rule.
  /// Returns true when the open may proceed.
  static Future<bool> _canOpenAfterSettle(BuildContext context) async {
    if (_canOpen(context)) return true;
    await Future<void>.delayed(_popSettleDelay);
    return _canOpen(context);
  }

  /// True when this context may open a new page/sheet/dialog: only the
  /// top-most route may open the next one.
  static bool _canOpen(BuildContext context) {
    final Route<dynamic>? top = AppRouteObserver.topRoute;
    if (top == null) return true;
    final ModalRoute<dynamic>? mine = ModalRoute.of(context);
    // Contexts outside any route cannot be checked — let them through;
    // every real screen sits under a route.
    if (mine == null) return true;
    return mine == top;
  }

  /// Guarded [Navigator.push]: returns a completed null future when a
  /// page/sheet/dialog is already open above this context. A just-popped
  /// dialog/sheet gets one short settle delay first (see
  /// [_canOpenAfterSettle]); a still-blocked open is logged, not silent.
  static Future<T?> push<T>(BuildContext context, Route<T> route) async {
    // Fast path (2026-12-14): already on top -> open in the same
    // frame as the tap, no async gap; a second rapid tap already
    // sees the new top route and drops. Only the pop-then-open
    // race waits for the settle delay.
    if (!_canOpen(context) && !await _canOpenAfterSettle(context)) {
      _logDropped('push', context);
      return null;
    }
    return Navigator.of(context).push<T>(route);
  }

  /// Guarded [showModalBottomSheet] — same parameters, same result.
  static Future<T?> showSheet<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    Color? backgroundColor,
    String? barrierLabel,
    double? elevation,
    ShapeBorder? shape,
    Clip? clipBehavior,
    BoxConstraints? constraints,
    Color? barrierColor,
    bool isScrollControlled = false,
    bool useRootNavigator = false,
    bool isDismissible = true,
    bool enableDrag = true,
    bool? showDragHandle,
    bool useSafeArea = false,
    RouteSettings? routeSettings,
    AnimationController? transitionAnimationController,
    Offset? anchorPoint,
  }) async {
    if (!_canOpen(context) && !await _canOpenAfterSettle(context)) {
      _logDropped('showSheet', context);
      return null;
    }
    return ui.showModalBottomSheet<T>(
      context: context,
      builder: builder,
      backgroundColor: backgroundColor,
      barrierLabel: barrierLabel,
      elevation: elevation,
      shape: shape,
      clipBehavior: clipBehavior,
      constraints: constraints,
      barrierColor: barrierColor,
      isScrollControlled: isScrollControlled,
      useRootNavigator: useRootNavigator,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      showDragHandle: showDragHandle,
      useSafeArea: useSafeArea,
      routeSettings: routeSettings,
      transitionAnimationController: transitionAnimationController,
      anchorPoint: anchorPoint,
    );
  }

  /// Guarded [showDialog] — same parameters, same result.
  static Future<T?> showDialog<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    bool barrierDismissible = true,
    Color? barrierColor,
    String? barrierLabel,
    bool useSafeArea = true,
    bool useRootNavigator = true,
    RouteSettings? routeSettings,
    Offset? anchorPoint,
    TraversalEdgeBehavior? traversalEdgeBehavior,
  }) async {
    if (!_canOpen(context) && !await _canOpenAfterSettle(context)) {
      _logDropped('showDialog', context);
      return null;
    }
    return ui.showDialog<T>(
      context: context,
      builder: builder,
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
      useSafeArea: useSafeArea,
      useRootNavigator: useRootNavigator,
      routeSettings: routeSettings,
      anchorPoint: anchorPoint,
      traversalEdgeBehavior: traversalEdgeBehavior,
    );
  }

  /// Guarded [showDatePicker] — same parameters, same result.
  static Future<DateTime?> showDatePicker({
    required BuildContext context,
    required DateTime initialDate,
    required DateTime firstDate,
    required DateTime lastDate,
    DateTime? currentDate,
    DatePickerEntryMode initialEntryMode = DatePickerEntryMode.calendar,
    SelectableDayPredicate? selectableDayPredicate,
    String? helpText,
    String? cancelText,
    String? confirmText,
    String? fieldLabelText,
    String? fieldHintText,
    DatePickerMode initialDatePickerMode = DatePickerMode.day,
    String? errorFormatText,
    String? errorInvalidText,
    TextInputType? keyboardType,
    Offset? anchorPoint,
    RouteSettings? routeSettings,
    bool barrierDismissible = true,
    Color? barrierColor,
    String? barrierLabel,
    bool useRootNavigator = true,
  }) async {
    if (!_canOpen(context) && !await _canOpenAfterSettle(context)) {
      _logDropped('showDatePicker', context);
      return null;
    }
    return ui.showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      currentDate: currentDate,
      initialEntryMode: initialEntryMode,
      selectableDayPredicate: selectableDayPredicate,
      helpText: helpText,
      cancelText: cancelText,
      confirmText: confirmText,
      fieldLabelText: fieldLabelText,
      fieldHintText: fieldHintText,
      initialDatePickerMode: initialDatePickerMode,
      errorFormatText: errorFormatText,
      errorInvalidText: errorInvalidText,
      keyboardType: keyboardType,
      anchorPoint: anchorPoint,
      routeSettings: routeSettings,
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
      useRootNavigator: useRootNavigator,
    );
  }
}
