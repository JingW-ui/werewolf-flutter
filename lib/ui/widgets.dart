import 'package:flutter/material.dart';

import '../theme.dart';

class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    this.title,
    this.leading,
    this.trailing,
    this.showBack = true,
  });

  final String? title;
  final Widget? leading;
  final Widget? trailing;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          if (showBack)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded, color: AppColors.white, size: 24),
                tooltip: '返回',
              ),
            )
          else if (leading != null)
            Padding(padding: const EdgeInsets.only(left: 20), child: leading),
          if (leading != null && showBack) Padding(padding: const EdgeInsets.only(left: 4), child: leading),
          const SizedBox(width: 6),
          if (title != null)
            Expanded(
              child: Text(
                title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.white, fontSize: 18, fontWeight: FontWeight.w700),
              ),
            )
          else
            const Spacer(),
          if (trailing != null) Padding(padding: const EdgeInsets.only(right: 12), child: trailing),
        ],
      ),
    );
  }
}

class TextAction extends StatelessWidget {
  const TextAction(this.label, {super.key, required this.onTap, this.color, this.fontSize = 14});

  final String label;
  final VoidCallback? onTap;
  final Color? color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: AppBtn.bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: onTap == null ? AppBtn.borderWeak : AppBtn.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Text(
              label,
              style: TextStyle(
                color: onTap == null ? AppBtn.textDim : (color ?? AppBtn.text),
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum AppButtonKind { primary, secondary, ghost }

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onTap,
    this.kind = AppButtonKind.primary,
    this.loading = false,
    this.height = 52,
    this.leading,
    this.expanded = true,
    this.fontSize = 16,
  });

  final String label;
  final VoidCallback? onTap;
  final AppButtonKind kind;
  final bool loading;
  final double height;
  final Widget? leading;
  final bool expanded;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !loading;
    final fg = !enabled
        ? AppBtn.textDim
        : switch (kind) {
            AppButtonKind.primary => AppBtn.textStrong,
            AppButtonKind.secondary => AppBtn.text,
            AppButtonKind.ghost => AppBtn.textWeak,
          };
    final borderColor = !enabled
        ? AppBtn.borderWeak
        : switch (kind) {
            AppButtonKind.primary => AppBtn.borderStrong,
            AppButtonKind.secondary => AppBtn.border,
            AppButtonKind.ghost => AppBtn.borderWeak,
          };

    final child = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          color: AppBtn.bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
        ),
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: SizedBox(
            height: height,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: loading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (leading != null) ...[leading!, const SizedBox(width: 8)],
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: fg, fontSize: fontSize, fontWeight: FontWeight.w700, letterSpacing: 0.5),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );

    if (!expanded) return child;
    return SizedBox(width: double.infinity, child: child);
  }
}

class NetBadge extends StatelessWidget {
  const NetBadge({super.key, required this.text});

  /// 空字符串表示网络正常，不显示任何角标。
  final String text;

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(999)),
      child: Text(text, style: const TextStyle(color: AppColors.gray, fontSize: 11, fontWeight: FontWeight.w500)),
    );
  }
}

class ErrorBanner extends StatelessWidget {
  const ErrorBanner(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
      child: Text(message, style: const TextStyle(color: AppColors.white, fontSize: 13, height: 1.4)),
    );
  }
}

class StepperRow extends StatelessWidget {
  const StepperRow({
    super.key,
    required this.value,
    required this.onMinus,
    required this.onPlus,
    this.min = 0,
    this.max = 12,
    this.label,
    this.sublabel,
  });

  final int value;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;
  final int min;
  final int max;
  final String? label;
  final String? sublabel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          if (label != null)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label!, style: const TextStyle(color: AppColors.white, fontSize: 15, fontWeight: FontWeight.w600)),
                  if (sublabel != null)
                    Text(sublabel!, style: const TextStyle(color: AppColors.muted, fontSize: 11)),
                ],
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _RoundStepButton(icon: Icons.remove_rounded, onTap: value > min ? onMinus : null),
              SizedBox(
                width: 36,
                child: Text(
                  '$value',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.white, fontSize: 16, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ),
              _RoundStepButton(icon: Icons.add_rounded, onTap: value < max ? onPlus : null),
            ],
          ),
        ],
      ),
    );
  }
}

class _RoundStepButton extends StatelessWidget {
  const _RoundStepButton({required this.icon, this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppBtn.bg,
      shape: CircleBorder(side: BorderSide(color: onTap == null ? AppBtn.borderWeak : AppBtn.border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(icon, size: 18, color: onTap == null ? AppBtn.textDim : AppBtn.text),
        ),
      ),
    );
  }
}

/// 统一确认弹窗（黑底白字，主按钮同样为黑底强白字）。
Future<bool> showAppConfirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirmText = '确定',
  String cancelText = '取消',
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          style: TextButton.styleFrom(
            backgroundColor: AppBtn.bg,
            foregroundColor: AppBtn.textWeak,
            side: const BorderSide(color: AppBtn.borderWeak),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          child: Text(cancelText, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: FilledButton.styleFrom(
            backgroundColor: AppBtn.bg,
            foregroundColor: AppBtn.textStrong,
            disabledBackgroundColor: AppBtn.bg,
            disabledForegroundColor: AppBtn.textDim,
            side: const BorderSide(color: AppBtn.borderStrong),
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: Text(confirmText, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );
  return result == true;
}