import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

/// 聊天列表的滚动控制权，交给页面持有：发消息 / 点回底 / 搜索跳转都走它。
class ChatScrollController {
  _ChatMessageListState? _state;

  void _attach(_ChatMessageListState state) {
    _state = state;
  }

  void _detach(_ChatMessageListState state) {
    if (identical(_state, state)) _state = null;
  }

  bool get isAttached => _state?._isListAttached ?? false;

  /// 当前是否停在底部（index == 0 的锚点可见）。
  bool get isAtBottom => _state?._atBottom ?? true;

  /// 回底：仅执行一次，若用户主动拖动立即打断。
  void scrollToBottom({bool settle = false}) {
    _state?._scrollToBottom(settle: settle);
  }

  /// 立即取消任何待执行的自动回底。
  void cancelAutoScroll() {
    _state?._cancelAutoScroll();
  }

  /// 按列表索引定位（0 = 底部锚点）。
  void jumpToIndex(int index, {double alignment = 0}) {
    _state?._jumpTo(index, alignment: alignment);
  }
}

/// 倒序消息列表：`ScrollablePositionedList.builder(reverse: true)`，
/// index == 0 是 1px 底部锚点，靠它的可见性判断「是否在底部」。
class ChatMessageList extends StatefulWidget {
  const ChatMessageList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.controller,
    this.onAtBottomChanged,
    this.onLoadMore,
    this.loadMoreThreshold = 6,
    this.onVisibleIndexChanged,
    this.padding = const EdgeInsets.fromLTRB(14, 10, 14, 8),
    this.emptyBuilder,
  });

  /// 业务条目数量（不含锚点）。
  final int itemCount;

  /// index 为业务索引，0 = 最早一条。
  final IndexedWidgetBuilder itemBuilder;

  final ChatScrollController? controller;
  final ValueChanged<bool>? onAtBottomChanged;
  final VoidCallback? onLoadMore;
  final int loadMoreThreshold;
  final ValueChanged<int>? onVisibleIndexChanged;
  final EdgeInsets padding;
  final WidgetBuilder? emptyBuilder;

  @override
  State<ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends State<ChatMessageList> {
  final ItemScrollController _scrollController = ItemScrollController();
  final ItemPositionsListener _positionsListener =
      ItemPositionsListener.create();
  bool _atBottom = true;
  bool _loadMoreArmed = true;
  bool _userInterrupted = false;
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
    _positionsListener.itemPositions.addListener(_handlePositions);
  }

  @override
  void didUpdateWidget(covariant ChatMessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _positionsListener.itemPositions.removeListener(_handlePositions);
    widget.controller?._detach(this);
    super.dispose();
  }

  void _handlePositions() {
    final positions = _positionsListener.itemPositions.value;
    if (positions.isEmpty) return;

    final anchor = positions.where((p) => p.index == 0);
    final atBottom = anchor.any((p) => p.itemLeadingEdge < 1.0);
    if (atBottom != _atBottom) {
      _atBottom = atBottom;
      widget.onAtBottomChanged?.call(atBottom);
    }

    var maxVisible = 0;
    for (final p in positions) {
      if (p.index > maxVisible) maxVisible = p.index;
    }
    widget.onVisibleIndexChanged?.call(maxVisible);

    final total = widget.itemCount;
    if (total > 0) {
      final nearTop = maxVisible >= total - widget.loadMoreThreshold;
      if (nearTop && _loadMoreArmed) {
        _loadMoreArmed = false;
        widget.onLoadMore?.call();
      } else if (!nearTop && maxVisible < total - widget.loadMoreThreshold - 2) {
        _loadMoreArmed = true;
      }
    }
  }

  bool get _isListAttached => _scrollController.isAttached;

  void _cancelAutoScroll() {
    _userInterrupted = true;
    _settleTimer?.cancel();
    _settleTimer = null;
  }

  void _scrollToBottom({bool settle = false}) {
    _settleTimer?.cancel();
    _settleTimer = null;
    _userInterrupted = false;
    if (!_scrollController.isAttached) return;
    _scrollController.jumpTo(index: 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.isAttached || _userInterrupted) return;
      _scrollController.jumpTo(index: 0);
    });
    if (!settle) return;
    _settleTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted ||
          !_scrollController.isAttached ||
          _userInterrupted ||
          !_atBottom) {
        return;
      }
      _scrollController.jumpTo(index: 0);
    });
  }

  void _jumpTo(int index, {double alignment = 0}) {
    if (!_scrollController.isAttached) return;
    _scrollController.jumpTo(index: index, alignment: alignment);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount == 0) {
      return widget.emptyBuilder?.call(context) ?? const SizedBox.shrink();
    }
    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        if (notification.direction != ScrollDirection.idle) {
          _cancelAutoScroll();
        }
        return false;
      },
      child: ScrollablePositionedList.builder(
        reverse: true,
        itemScrollController: _scrollController,
        itemPositionsListener: _positionsListener,
        initialScrollIndex: 0,
        initialAlignment: 0,
        padding: widget.padding,
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        itemCount: widget.itemCount + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            // 1px 底部锚点：只用来判定「是否在底部」，不可见也不占位。
            return const SizedBox(height: 1);
          }
          final businessIndex = widget.itemCount - index;
          if (businessIndex < 0 || businessIndex >= widget.itemCount) {
            return const SizedBox.shrink();
          }
          return widget.itemBuilder(context, businessIndex);
        },
      ),
    );
  }
}
