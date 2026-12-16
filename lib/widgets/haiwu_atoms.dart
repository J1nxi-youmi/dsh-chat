import 'package:flutter/material.dart';

import '../theme/qingyu_theme.dart';

/// Bot 徽章：紧凑圆角小标签。
class BotBadge extends StatelessWidget {
  const BotBadge({super.key, this.dense = false});

  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 4 : 5, vertical: 1),
      decoration: BoxDecoration(
        color: Haiwu.botBg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'BOT',
        style: TextStyle(
          fontSize: dense ? 8 : 9,
          height: 1.3,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: Haiwu.botFg,
        ),
      ),
    );
  }
}

/// 头像右下角的在线绿点。
class OnlineDot extends StatelessWidget {
  const OnlineDot({super.key, this.size = 10, this.online = true});

  final double size;
  final bool online;

  @override
  Widget build(BuildContext context) {
    if (!online) return const SizedBox.shrink();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Haiwu.online,
        shape: BoxShape.circle,
        border: Border.all(color: Haiwu.surface(context), width: 1.6),
      ),
    );
  }
}

/// 未读计数：圆形红点，超过 99 显示 99+。
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final label = count > 99 ? '99+' : '$count';
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: Haiwu.unread,
        borderRadius: BorderRadius.circular(9),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          height: 1.1,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// 常驻圆角搜索框：高 38dp、圆角 19dp。
class QingyuSearchField extends StatelessWidget {
  const QingyuSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.onChanged,
    this.onSubmitted,
    this.trailing,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        autofocus: autofocus,
        textAlignVertical: TextAlignVertical.center,
        style: TextStyle(fontSize: 14, color: Haiwu.textPrimary(context)),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: Haiwu.surfaceAlt(context),
          hintText: hintText,
          hintStyle: TextStyle(fontSize: 14, color: Haiwu.textSecondary(context)),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 18,
            color: Haiwu.textSecondary(context),
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 36),
          suffixIcon: trailing,
          suffixIconConstraints: const BoxConstraints(minWidth: 34),
          contentPadding: const EdgeInsets.symmetric(vertical: 9),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(19),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

/// 时间分割线：居中浅灰圆角胶囊。
class TimeCapsule extends StatelessWidget {
  const TimeCapsule({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: Haiwu.surfaceAlt(context),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 11, color: Haiwu.textSecondary(context)),
          ),
        ),
      ),
    );
  }
}

/// 分组白卡：16 圆角，组内 0.5dp 细分割线。
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(Padding(
          padding: const EdgeInsets.only(left: 52),
          child: Container(height: 0.5, color: Haiwu.divider(context)),
        ));
      }
      rows.add(children[i]);
    }
    return Container(
      decoration: BoxDecoration(
        color: Haiwu.surface(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(children: rows),
    );
  }
}

/// 单行设置项：左侧图标、标题、右侧浅灰状态值与箭头。
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.onTap,
    this.danger = false,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? value;
  final VoidCallback? onTap;
  final bool danger;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final color = danger ? const Color(0xFFE11D48) : Haiwu.textPrimary(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: danger ? color : Haiwu.textSecondary(context),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, color: color),
                ),
              ),
              if (value != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    value!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Haiwu.textSecondary(context),
                    ),
                  ),
                ),
              if (trailing != null) ...[
                const SizedBox(width: 6),
                trailing!,
              ] else if (onTap != null)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: Haiwu.textSecondary(context),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 底部独立悬浮胶囊导航：消息 / 联系人 / 我的，同心圆角 + 图标文字上下居中，严格单选高亮。
class CapsuleTabBar extends StatelessWidget {
  const CapsuleTabBar({
    super.key,
    required this.index,
    required this.onChanged,
    this.unreadCount = 0,
    this.contactBadgeCount = 0,
  });

  final int index;
  final ValueChanged<int> onChanged;
  final int unreadCount;
  final int contactBadgeCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 60,
      decoration: BoxDecoration(
        color: Haiwu.surface(context),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(
          color: Haiwu.divider(context).withValues(alpha: 0.7),
          width: 0.6,
        ),
        boxShadow: Haiwu.capsuleShadow(context),
      ),
      padding: const EdgeInsets.all(5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _item(context, 0, Icons.chat_bubble_outline_rounded,
              Icons.chat_bubble_rounded, '消息', unreadCount),
          _item(context, 1, Icons.people_outline_rounded, Icons.people_rounded,
              '联系人', contactBadgeCount),
          _item(context, 2, Icons.person_outline_rounded, Icons.person_rounded,
              '我的', 0),
        ],
      ),
    );
  }

  Widget _item(
    BuildContext context,
    int i,
    IconData icon,
    IconData activeIcon,
    String label,
    int badge,
  ) {
    final selected = index == i;
    final dark = Haiwu.isDark(context);
    final accent = Haiwu.accent(context);
    final color = selected ? accent : Haiwu.textSecondary(context);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(i),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: dark ? 0.18 : 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(25),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(selected ? activeIcon : icon, size: 22, color: color),
                  if (badge > 0)
                    Positioned(
                      top: -4,
                      right: -10,
                      child: UnreadBadge(count: badge),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 空态占位。
class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.text, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 34, color: Haiwu.textSecondary(context)),
            const SizedBox(height: 10),
          ],
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Haiwu.textSecondary(context)),
          ),
        ],
      ),
    );
  }
}

/// 时间文案：今天只给时分，昨天给「昨天」，更早给月日。
String formatCapsuleTime(DateTime dt) {
  final now = DateTime.now();
  final local = dt.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  final sameDay = local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  if (sameDay) return '${two(local.hour)}:${two(local.minute)}';
  final yesterday = now.subtract(const Duration(days: 1));
  if (local.year == yesterday.year &&
      local.month == yesterday.month &&
      local.day == yesterday.day) {
    return '昨天 ${two(local.hour)}:${two(local.minute)}';
  }
  if (local.year == now.year) {
    return '${local.month}月${local.day}日 ${two(local.hour)}:${two(local.minute)}';
  }
  return '${local.year}/${local.month}/${local.day} ${two(local.hour)}:${two(local.minute)}';
}

/// 顶部「+」下拉悬浮气泡菜单项。
class AnchoredMenuItem {
  const AnchoredMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Future<void> Function() onTap;
}

/// 在触发按钮正下方弹出微信风格的紧凑下拉气泡（带顶部小三角箭头）。
Future<void> showAnchoredActionMenu({
  required BuildContext context,
  required GlobalKey anchorKey,
  required List<AnchoredMenuItem> items,
}) async {
  final box = anchorKey.currentContext?.findRenderObject() as RenderBox?;
  final media = MediaQuery.of(context);
  final screenSize = media.size;
  const double menuWidth = 166;
  const double arrowHeight = 7;
  const double arrowWidth = 14;
  const double sideMargin = 10;

  final double anchorCenterX = box != null
      ? box.localToGlobal(Offset(box.size.width / 2, 0)).dx
      : screenSize.width - 30;
  final double anchorBottomY = box != null
      ? box.localToGlobal(Offset(0, box.size.height)).dy
      : media.padding.top + 54;

  final double menuLeft = (anchorCenterX - menuWidth + 24)
      .clamp(sideMargin, screenSize.width - menuWidth - sideMargin)
      .toDouble();
  final double arrowCenterX =
      (anchorCenterX - menuLeft).clamp(18.0, menuWidth - 18.0).toDouble();
  final double top = anchorBottomY - 2;

  final picked = await showGeneralDialog<int>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.black.withValues(alpha: 0.08),
    transitionDuration: const Duration(milliseconds: 140),
    pageBuilder: (dialogContext, _, _) {
      final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
      final bgColor =
          isDark ? const Color(0xFF2B2F31) : const Color(0xFFFFFFFF);
      final fgColor =
          isDark ? const Color(0xFFF0F4F4) : const Color(0xFF141819);
      final divColor = isDark
          ? Colors.white.withValues(alpha: 0.08)
          : const Color(0xFFE7ECEF);

      return Stack(
        children: [
          Positioned(
            left: menuLeft,
            top: top,
            width: menuWidth,
            child: Material(
              color: Colors.transparent,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: menuWidth,
                    height: arrowHeight,
                    child: CustomPaint(
                      painter: _PopoverArrowPainter(
                        centerX: arrowCenterX,
                        width: arrowWidth,
                        color: bgColor,
                      ),
                    ),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      color: bgColor,
                      borderRadius: BorderRadius.circular(11),
                      border: isDark
                          ? Border.all(
                              color: Colors.white.withValues(alpha: 0.06),
                              width: 0.6,
                            )
                          : Border.all(
                              color: const Color(0xFFE4EAEC),
                              width: 0.8,
                            ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black
                              .withValues(alpha: isDark ? 0.42 : 0.14),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < items.length; i++) ...[
                          if (i > 0)
                            Padding(
                              padding: const EdgeInsets.only(left: 48),
                              child: Container(height: 0.5, color: divColor),
                            ),
                          InkWell(
                            onTap: () => Navigator.of(dialogContext).pop(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 13.5,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    items[i].icon,
                                    size: 20,
                                    color: fgColor,
                                  ),
                                  const SizedBox(width: 13),
                                  Expanded(
                                    child: Text(
                                      items[i].label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: fgColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          alignment: Alignment(
            (((menuLeft + arrowCenterX) / screenSize.width) * 2 - 1)
                .clamp(-1.0, 1.0)
                .toDouble(),
            ((top / screenSize.height) * 2 - 1).clamp(-1.0, 1.0).toDouble(),
          ),
          scale: Tween<double>(begin: 0.90, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );

  if (picked != null && picked >= 0 && picked < items.length) {
    await items[picked].onTap();
  }
}

class _PopoverArrowPainter extends CustomPainter {
  const _PopoverArrowPainter({
    required this.centerX,
    required this.width,
    required this.color,
  });

  final double centerX;
  final double width;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final half = width / 2;
    final path = Path()
      ..moveTo(centerX, 0)
      ..lineTo(centerX - half, size.height + 1)
      ..lineTo(centerX + half, size.height + 1)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _PopoverArrowPainter oldDelegate) =>
      oldDelegate.centerX != centerX ||
      oldDelegate.width != width ||
      oldDelegate.color != color;
}
