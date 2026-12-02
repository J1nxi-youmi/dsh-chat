import 'package:flutter/material.dart';

import '../models/models.dart';

/// 当前会话内的本地消息搜索：过滤已加载的未撤回消息并支持点击定位。
class MessageSearchDialog extends StatefulWidget {
  const MessageSearchDialog({
    super.key,
    required this.messages,
  });

  final List<ChatMessage> messages;

  @override
  State<MessageSearchDialog> createState() => _MessageSearchDialogState();
}

class _MessageSearchDialogState extends State<MessageSearchDialog> {
  final TextEditingController _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<ChatMessage> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return const <ChatMessage>[];
    return widget.messages
        .where((m) => !m.recalled && m.content.toLowerCase().contains(q))
        .toList();
  }

  String _formatDateTime(DateTime dt) {
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    return '$mm/$dd $hh:$mi';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final results = _filtered;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 440),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '搜索聊天记录',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _controller,
                autofocus: true,
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  hintText: '输入关键词搜索已加载消息',
                  isDense: true,
                  prefixIcon: Icon(Icons.search_rounded),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _query.trim().isEmpty
                  ? Center(
                      child: Text(
                        '输入关键词开始搜索',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : results.isEmpty
                      ? Center(
                          child: Text(
                            '没有找到相关消息',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                          itemCount: results.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final msg = results[index];
                            return ListTile(
                              dense: true,
                              leading: Icon(
                                msg.isMine
                                    ? Icons.person_outline_rounded
                                    : Icons.chat_bubble_outline_rounded,
                                size: 18,
                                color: colors.primary,
                              ),
                              title: Text(
                                '${msg.senderName} · #${msg.seq}',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                msg.content.replaceAll('\n', ' '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Text(
                                _formatDateTime(msg.createdAt),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              onTap: () => Navigator.of(context).pop(msg),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
