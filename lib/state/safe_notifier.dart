import 'dart:async';

import 'package:flutter/foundation.dart';

/// 安全通知器：dispose 之后自动忽略 notify，避免在元素销毁后仍触发重建。
class SafeNotifier extends ChangeNotifier {
  bool _disposed = false;
  bool _notifyScheduled = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      if (_disposed) return;
      super.notifyListeners();
    });
  }

  /// 立即通知，用于必须同步重建的场合。
  @protected
  void notifyNow() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
