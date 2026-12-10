import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// 全局唯一的语音播放器：同一时刻只播一条，点另一条会打断前一条。
class VoicePlayback {
  VoicePlayback._();

  static final VoicePlayback instance = VoicePlayback._();

  final AudioPlayer player = AudioPlayer();

  /// 当前挂载的语音 mediaId。
  final ValueNotifier<String?> currentId = ValueNotifier<String?>(null);

  String? _loadingId;

  bool isPlaying(String id) =>
      currentId.value == id && player.playerState.playing;

  Future<void> toggle(String id, String url) async {
    if (_loadingId == id) return;
    if (currentId.value == id) {
      if (player.playerState.playing) {
        await player.pause();
      } else {
        if (player.processingState == ProcessingState.completed) {
          await player.seek(Duration.zero);
        }
        await player.play();
      }
      return;
    }
    _loadingId = id;
    try {
      await player.stop();
      await player.setUrl(url);
      currentId.value = id;
      await player.play();
    } catch (_) {
      currentId.value = null;
    } finally {
      _loadingId = null;
    }
  }

  Future<void> stop() async {
    currentId.value = null;
    await player.stop();
  }
}
