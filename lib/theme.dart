import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 全站只使用纯黑、纯白与少量中性灰，不使用金色或任何彩色强调色。
class AppColors {
  static const black = Color(0xFF000000);
  static const surface = Color(0xFF111111);
  static const surface2 = Color(0xFF181818);
  static const surface3 = Color(0xFF222222);
  static const line = Color(0xFF262626);
  static const white = Color(0xFFFFFFFF);
  static const gray = Color(0xFFB3B3B3);
  static const muted = Color(0xFF7A7A7A);
  static const dim = Color(0xFF555555);
}

/// 统一按钮规范：所有按钮纯黑底，靠白字透明度与描边强弱区分层级，不使用白底按钮。
class AppBtn {
  static const bg = AppColors.black;
  static const textStrong = Color(0xF2FFFFFF); // 95% 白：主按钮、选中项
  static const text = Color(0xC7FFFFFF);       // 78% 白：次按钮
  static const textWeak = Color(0x9EFFFFFF);   // 62% 白：辅助按钮
  static const textDim = Color(0x5CFFFFFF);    // 36% 白：禁用/最弱
  static const borderStrong = Color(0x8CFFFFFF); // 55% 白边
  static const border = Color(0x3DFFFFFF);       // 24% 白边
  static const borderWeak = Color(0x24FFFFFF);   // 14% 白边
}

ThemeData buildAppTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.white,
    onPrimary: AppColors.black,
    secondary: AppColors.white,
    onSecondary: AppColors.black,
    surface: AppColors.black,
    onSurface: AppColors.white,
    error: AppColors.white,
    onError: AppColors.black,
    outline: AppColors.line,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.black,
    splashFactory: InkRipple.splashFactory,
    highlightColor: Colors.white10,
    splashColor: Colors.white12,
    dividerColor: AppColors.line,
    textTheme: const TextTheme(
      bodyLarge: TextStyle(color: AppColors.white, fontSize: 16),
      bodyMedium: TextStyle(color: AppColors.white, fontSize: 14),
      bodySmall: TextStyle(color: AppColors.gray, fontSize: 12),
    ).apply(bodyColor: AppColors.white, displayColor: AppColors.white),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      hintStyle: const TextStyle(color: AppColors.dim, fontSize: 16),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFF3A3A3A), width: 1),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFF3A3A3A), width: 1),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.surface2,
      contentTextStyle: const TextStyle(color: AppColors.white, fontSize: 14),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titleTextStyle: const TextStyle(color: AppColors.white, fontSize: 18, fontWeight: FontWeight.w700),
      contentTextStyle: const TextStyle(color: AppColors.gray, fontSize: 14, height: 1.5),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: AppColors.surface,
      modalBarrierColor: Color(0xB3000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      showDragHandle: true,
      dragHandleColor: Color(0xFF3A3A3A),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected) ? AppColors.white : AppColors.muted;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected) ? AppColors.surface3 : AppColors.black;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected) ? AppBtn.border : AppBtn.borderWeak;
      }),
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: AppColors.white,
      selectionColor: Color(0x33FFFFFF),
      selectionHandleColor: AppColors.white,
    ),
  );
}

void applySystemChrome() {
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: AppColors.black,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: AppColors.black,
    ),
  );
}

OverlayEntry? _appToastEntry;
Timer? _appToastTimer;

/// 顶部悬浮提示：不占底部布局、不拦截点击，避免遮住底部主按钮。
void showAppToast(BuildContext context, String message, {int ms = 2400}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _appToastTimer?.cancel();
  final old = _appToastEntry;
  if (old != null) {
    try {
      old.remove();
    } catch (_) {}
    _appToastEntry = null;
  }
  final entry = OverlayEntry(builder: (ctx) {
    final top = MediaQuery.of(ctx).padding.top + 62;
    return Positioned(
      top: top,
      left: 24,
      right: 24,
      child: IgnorePointer(
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.line),
                boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 6))],
              ),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.white, fontSize: 13, fontWeight: FontWeight.w600, height: 1.35),
              ),
            ),
          ),
        ),
      ),
    );
  });
  _appToastEntry = entry;
  overlay.insert(entry);
  _appToastTimer = Timer(Duration(milliseconds: ms), () {
    if (identical(_appToastEntry, entry)) _appToastEntry = null;
    try {
      entry.remove();
    } catch (_) {}
  });
}