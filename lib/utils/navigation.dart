import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'logger.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

class SafeNavigator {
  static void push(Route<dynamic> route) {
    _safeExecute((state) => state.push(route), 'push');
  }

  static void removeRoute(Route<dynamic> route) {
    _safeExecute((state) => state.removeRoute(route), 'removeRoute');
  }

  static void popUntil(RoutePredicate predicate) {
    _safeExecute((state) => state.popUntil(predicate), 'popUntil');
  }

  static void pop() {
    _safeExecute((state) => state.pop(), 'pop');
  }

  static void _safeExecute(void Function(NavigatorState state) action, String operationName) {
    final state = navigatorKey.currentState;
    if (state == null) {
      AppLogger.warn("[SafeNavigator] NavigatorState is null for operation: $operationName");
      return;
    }

    final scheduler = SchedulerBinding.instance;
    final phase = scheduler.schedulerPhase;

    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      AppLogger.debug("[SafeNavigator] Deferring operation '$operationName' (scheduler phase: $phase)");
      scheduler.addPostFrameCallback((_) {
        final currentState = navigatorKey.currentState;
        if (currentState != null) {
          try {
            action(currentState);
          } catch (e) {
            AppLogger.error("[SafeNavigator] Deferred operation '$operationName' failed: $e");
          }
        }
      });
    } else {
      try {
        action(state);
      } catch (e) {
        AppLogger.warn("[SafeNavigator] Immediate operation '$operationName' failed: $e. Retrying in post-frame callback.");
        scheduler.addPostFrameCallback((_) {
          final currentState = navigatorKey.currentState;
          if (currentState != null) {
            try {
              action(currentState);
            } catch (err) {
              AppLogger.error("[SafeNavigator] Fallback deferred operation '$operationName' failed: $err");
            }
          }
        });
      }
    }
  }
}
