// Tracks the top route name so problem reports and crash reports can
// say which screen the user was on (Mr. Wrong, 2026-11-24).
import 'package:material_ui/material_ui.dart';

class AppRouteObserver extends RouteObserver<ModalRoute<dynamic>> {
  static String currentRouteName = '';

  // Stack of routes currently on the navigator (top = last). NavGuard
  // (single-page + navigation-lock rule, Mr. Wrong, 2026-12-07) uses it
  // to tell whether a page/sheet/dialog is already open above the
  // context that wants to open the next one.
  static final List<Route<dynamic>> _routeStack = <Route<dynamic>>[];

  static Route<dynamic>? get topRoute =>
      _routeStack.isEmpty ? null : _routeStack.last;

  static String _name(Route<dynamic>? route) {
    final settings = route?.settings;
    if (settings?.name != null && settings!.name!.isNotEmpty) {
      return settings.name!;
    }
    // Most pushes in this app use MaterialPageRoute without a name;
    // fall back to the page widget type so the screen is still known.
    final routeType = route?.runtimeType.toString() ?? '';
    if (routeType.isNotEmpty) return routeType;
    return '';
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _routeStack.add(route);
    final name = _name(route);
    if (name.isNotEmpty) currentRouteName = name;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _routeStack.remove(route);
    final name = _name(previousRoute);
    if (name.isNotEmpty) currentRouteName = name;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _routeStack.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null) {
      final index = _routeStack.indexOf(oldRoute);
      if (index >= 0 && newRoute != null) {
        _routeStack[index] = newRoute;
      } else {
        _routeStack.remove(oldRoute);
      }
    }
    if (newRoute != null && !_routeStack.contains(newRoute)) {
      _routeStack.add(newRoute);
    }
    final name = _name(newRoute);
    if (name.isNotEmpty) currentRouteName = name;
  }
}
