import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../services/voice_playback.dart';
import '../theme/qingyu_theme.dart';

/// 语音气泡：波形 + 时长，点击播放，播放中显示进度。
class VoiceBubble extends StatelessWidget {
  const VoiceBubble({
    super.key,
    required this.mediaId,
    required this.url,
    required this.seconds,
    required this.mine,
    this.transcript,
    this.transcribing = false,
    this.onTranscribe,
  });

  final String mediaId;
  final String url;
  final double seconds;
  final bool mine;
  final String? transcript;
  final bool transcribing;
  final VoidCallback? onTranscribe;

  @override
  Widget build(BuildContext context) {
    final fg = mine ? Haiwu.mineText(context) : Haiwu.textPrimary(context);
    final dur = seconds <= 0 ? 1.0 : seconds;
    final width = (98 + dur * 2.4).clamp(98.0, 210.0).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: width,
          child: ValueListenableBuilder<String?>(
            valueListenable: VoicePlayback.instance.currentId,
            builder: (context, current, _) {
              final active = current == mediaId;
              return StreamBuilder<PlayerState>(
                stream: VoicePlayback.instance.player.playerStateStream,
                initialData: VoicePlayback.instance.player.playerState,
                builder: (context, stateSnap) {
                  final pState = stateSnap.data;
                  final completed =
                      pState?.processingState == ProcessingState.completed;
                  final playing = active && (pState?.playing == true) && !completed;
                  return StreamBuilder<Duration>(
                    stream: VoicePlayback.instance.player.positionStream,
                    initialData: Duration.zero,
                    builder: (context, snapshot) {
                      final pos = (active && !completed)
                          ? (snapshot.data ?? Duration.zero)
                          : Duration.zero;
                      final progress =
                          (pos.inMilliseconds / (dur * 1000)).clamp(0.0, 1.0).toDouble();
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () =>
                            VoicePlayback.instance.toggle(mediaId, url),
                        child: Row(
                          children: [
                            Icon(
                              playing
                                  ? Icons.pause_circle_filled_rounded
                                  : Icons.play_circle_fill_rounded,
                              size: 22,
                              color: fg,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SizedBox(
                                height: 20,
                                child: CustomPaint(
                                  painter: _WavePainter(
                                    progress: progress,
                                    active: fg,
                                    inactive: fg.withValues(alpha: 0.35),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${dur.round()}"',
                              style: TextStyle(fontSize: 11.5, color: fg),
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
        if (transcript != null && transcript!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              transcript!,
              style: TextStyle(fontSize: 13, height: 1.4, color: fg),
            ),
          ),
        ] else if (onTranscribe != null) ...[
          const SizedBox(height: 6),
          Container(
            width: width,
            height: 0.5,
            color: fg.withValues(alpha: 0.14),
          ),
          const SizedBox(height: 4),
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: transcribing ? null : onTranscribe,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.text_fields_rounded,
                    size: 13,
                    color: fg.withValues(alpha: 0.72),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    transcribing ? '转写中…' : '转文字',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: fg.withValues(alpha: 0.78),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.progress,
    required this.active,
    required this.inactive,
  });

  final double progress;
  final Color active;
  final Color inactive;

  static const List<double> _heights = <double>[
    0.32, 0.55, 0.8, 0.45, 0.95, 0.6, 0.38, 0.72, 0.5, 0.88, 0.35, 0.62,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final barCount = _heights.length;
    const gap = 2.5;
    final barWidth = (size.width - gap * (barCount - 1)) / barCount;
    final paint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < barCount; i++) {
      final h = size.height * _heights[i];
      final x = i * (barWidth + gap);
      final y = (size.height - h) / 2;
      final ratio = (i + 1) / barCount;
      paint.color = ratio <= progress ? active : inactive;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, barWidth, h),
          Radius.circular(barWidth / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) =>
      old.progress != progress || old.active != active;
}
