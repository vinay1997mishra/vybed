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
// taaki call sites par sirf naam badalna pade.
import 'package:material_ui/material_ui.dart';
import 'package:material_ui/material_ui.dart' as ui;

import '../infra/app_route_observer.dart';

class NavGuard {
  NavGuard._();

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
  /// page/sheet/dialog is already open above this context.
  static Future<T?> push<T>(BuildContext context, Route<T> route) {
    if (!_canOpen(context)) return Future<T?>.value();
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
  }) {
    if (!_canOpen(context)) return Future<T?>.value();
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
  }) {
    if (!_canOpen(context)) return Future<T?>.value();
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
  }) {
    if (!_canOpen(context)) return Future<DateTime?>.value();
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
