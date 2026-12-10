import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/qingyu_theme.dart';

final RegExp _inlinePattern = RegExp(
  r'(\*\*[^*]+\*\*)' // 粗体
  r'|(`[^`\n]+`)' // 行内代码
  r'|(\[[^\]]+\]\([^)\s]+\))' // 链接
  r'|(~~[^~\n]+~~)' // 删除线
  r'|(\*[^*\n]+\*)' // 斜体
  r'|(https?://[^\s<>"]+)', // 裸链接
  caseSensitive: false,
);

final RegExp _orderedItem = RegExp(r'^\s*(\d{1,3})[.、)]\s+(.*)$');
final RegExp _heading = RegExp(r'^(#{1,6})\s+(.*)$');

/// 轻量 Markdown 渲染：粗体 / 斜体 / 删除线 / 列表 / 引用 / 行内代码 / 代码块（可复制）/ 链接。
class MarkdownMessage extends StatelessWidget {
  const MarkdownMessage({
    super.key,
    required this.text,
    required this.color,
    this.fontSize = 15,
    this.onLongPress,
  });

  final String text;
  final Color color;
  final double fontSize;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final children = _buildBlocks(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  List<Widget> _buildBlocks(BuildContext context) {
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    final blocks = <Widget>[];
    final paragraph = <String>[];

    void flushParagraph() {
      if (paragraph.isEmpty) return;
      final content = paragraph.join('\n').trimRight();
      paragraph.clear();
      if (content.trim().isEmpty) return;
      blocks.add(Padding(
        padding: EdgeInsets.only(top: blocks.isEmpty ? 0 : 6),
        child: _richText(context, content),
      ));
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trimLeft();

      // 代码块 ```
      if (trimmed.startsWith('```')) {
        flushParagraph();
        final lang = trimmed.substring(3).trim();
        final buffer = <String>[];
        i++;
        while (i < lines.length && !lines[i].trimLeft().startsWith('```')) {
          buffer.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        blocks.add(_codeBlock(context, buffer.join('\n'), lang));
        continue;
      }

      // 引用
      if (trimmed.startsWith('>')) {
        flushParagraph();
        final quote = <String>[];
        while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
          quote.add(lines[i].trimLeft().substring(1).trimLeft());
          i++;
        }
        blocks.add(_quote(context, quote.join('\n')));
        continue;
      }

      // 标题
      final heading = _heading.firstMatch(trimmed);
      if (heading != null) {
        flushParagraph();
        final level = heading.group(1)!.length;
        final size = switch (level) {
          1 => fontSize + 5,
          2 => fontSize + 3,
          3 => fontSize + 1,
          _ => fontSize,
        };
        blocks.add(Padding(
          padding: EdgeInsets.only(top: blocks.isEmpty ? 0 : 8, bottom: 2),
          child: _richText(
            context,
            heading.group(2)!,
            style: TextStyle(
              fontSize: size,
              height: 1.35,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ));
        i++;
        continue;
      }

      // 无序列表
      if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
        flushParagraph();
        blocks.add(_listRow(context, '•', trimmed.substring(2)));
        i++;
        continue;
      }

      // 有序列表
      final ordered = _orderedItem.firstMatch(line);
      if (ordered != null) {
        flushParagraph();
        blocks.add(_listRow(context, '${ordered.group(1)}.', ordered.group(2)!));
        i++;
        continue;
      }

      if (trimmed.isEmpty) {
        flushParagraph();
        i++;
        continue;
      }

      paragraph.add(line);
      i++;
    }
    flushParagraph();
    if (blocks.isEmpty) {
      return <Widget>[_richText(context, text)];
    }
    return blocks;
  }

  Widget _richText(BuildContext context, String content, {TextStyle? style}) {
    final base = (style ??
            TextStyle(fontSize: fontSize, height: 1.45, color: color))
        .copyWith(color: style?.color ?? color);
    final spans = _inlineSpans(context, content, base);
    return SelectableText.rich(
      TextSpan(style: base, children: spans),
      onTap: null,
    );
  }

  List<InlineSpan> _inlineSpans(
    BuildContext context,
    String content,
    TextStyle base,
  ) {
    final codeBg = Haiwu.surfaceAlt(context);
    final linkColor = Haiwu.accent(context);
    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final match in _inlinePattern.allMatches(content)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: content.substring(cursor, match.start)));
      }
      final raw = match.group(0)!;
      if (raw.startsWith('**') && raw.length > 4) {
        spans.add(TextSpan(
          text: raw.substring(2, raw.length - 2),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ));
      } else if (raw.startsWith('`') && raw.length > 2) {
        spans.add(TextSpan(
          text: raw.substring(1, raw.length - 1),
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: base.fontSize! - 1,
            backgroundColor: codeBg,
          ),
        ));
      } else if (raw.startsWith('~~') && raw.length > 4) {
        spans.add(TextSpan(
          text: raw.substring(2, raw.length - 2),
          style: const TextStyle(decoration: TextDecoration.lineThrough),
        ));
      } else if (raw.startsWith('[') && raw.contains('](')) {
        final split = raw.indexOf('](');
        final label = raw.substring(1, split);
        final url = raw.substring(split + 2, raw.length - 1);
        spans.add(_linkSpan(label, url, base, linkColor));
      } else if (raw.startsWith('*') && raw.length > 2) {
        spans.add(TextSpan(
          text: raw.substring(1, raw.length - 1),
          style: const TextStyle(fontStyle: FontStyle.italic),
        ));
      } else if (raw.toLowerCase().startsWith('http')) {
        spans.add(_linkSpan(raw, raw, base, linkColor));
      } else {
        spans.add(TextSpan(text: raw));
      }
      cursor = match.end;
    }
    if (cursor < content.length) {
      spans.add(TextSpan(text: content.substring(cursor)));
    }
    return spans;
  }

  InlineSpan _linkSpan(
    String label,
    String url,
    TextStyle base,
    Color linkColor,
  ) {
    return TextSpan(
      text: label,
      style: TextStyle(color: linkColor, decoration: TextDecoration.underline),
      recognizer: TapGestureRecognizer()
        ..onTap = () {
          final uri = Uri.tryParse(url);
          if (uri != null) {
            launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        },
    );
  }

  Widget _listRow(BuildContext context, String marker, String content) {
    final base = TextStyle(fontSize: fontSize, height: 1.45, color: color);
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 18,
            child: Text(
              marker,
              style: base.copyWith(color: Haiwu.textSecondary(context)),
            ),
          ),
          Expanded(
            child: SelectableText.rich(
              TextSpan(style: base, children: _inlineSpans(context, content, base)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _quote(BuildContext context, String content) {
    final base = TextStyle(fontSize: fontSize - 1, height: 1.4, color: color);
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 2),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: Haiwu.brand.withValues(alpha: 0.6), width: 2.5),
        ),
      ),
      child: SelectableText.rich(
        TextSpan(style: base, children: _inlineSpans(context, content, base)),
      ),
    );
  }

  Widget _codeBlock(BuildContext context, String code, String lang) {
    final bg = Haiwu.isDark(context)
        ? const Color(0xFF0B0F11)
        : const Color(0xFF1F2933);
    final fg = Haiwu.isDark(context)
        ? const Color(0xFFE6EDF3)
        : const Color(0xFFE6EDF3);
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    lang.isEmpty ? '代码' : lang,
                    style: TextStyle(
                      fontSize: 10,
                      color: fg.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('代码已复制'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Row(
                      children: [
                        Icon(Icons.copy_rounded,
                            size: 13, color: fg.withValues(alpha: 0.8)),
                        const SizedBox(width: 4),
                        Text(
                          '复制',
                          style: TextStyle(
                            fontSize: 11,
                            color: fg.withValues(alpha: 0.8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
            child: SelectableText(
              code,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                height: 1.5,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
