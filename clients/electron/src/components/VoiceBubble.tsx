import React, { useEffect, useState } from 'react';
import { FileText, Loader2, Pause, Play } from 'lucide-react';

// 全局互斥音频播放器，避免多条语音同时播放
let activeAudio: HTMLAudioElement | null = null;
let activeStopCallback: (() => void) | null = null;

interface VoiceBubbleProps {
  mediaId: string;
  src: string;
  duration?: number;
  transcript?: string;
  transcribing?: boolean;
  onTranscribe: (mediaId: string) => void;
}

export const VoiceBubble: React.FC<VoiceBubbleProps> = ({
  mediaId,
  src,
  duration = 0,
  transcript,
  transcribing = false,
  onTranscribe,
}) => {
  const [playing, setPlaying] = useState(false);
  const [progress, setProgress] = useState(0);
  const [actualDuration, setActualDuration] = useState(duration);

  useEffect(() => {
    return () => {
      if (playing && activeAudio) {
        activeAudio.pause();
        activeAudio = null;
        activeStopCallback = null;
      }
    };
  }, [playing]);

  const togglePlay = () => {
    if (playing && activeAudio) {
      activeAudio.pause();
      activeAudio = null;
      activeStopCallback = null;
      setPlaying(false);
      return;
    }

    if (activeStopCallback) {
      activeStopCallback();
    }

    const audio = new Audio(src);
    activeAudio = audio;
    activeStopCallback = () => {
      audio.pause();
      setPlaying(false);
      setProgress(0);
    };

    audio.onloadedmetadata = () => {
      if (Number.isFinite(audio.duration) && audio.duration > 0) {
        setActualDuration(audio.duration);
      }
    };
    audio.ontimeupdate = () => {
      if (audio.duration > 0) {
        setProgress(Math.min(100, (audio.currentTime / audio.duration) * 100));
      }
    };
    audio.onended = () => {
      setPlaying(false);
      setProgress(0);
      if (activeAudio === audio) {
        activeAudio = null;
        activeStopCallback = null;
      }
    };
    audio.onerror = () => {
      setPlaying(false);
      setProgress(0);
    };

    setPlaying(true);
    void audio.play().catch(() => {
      setPlaying(false);
    });
  };

  const displaySeconds = Math.max(1, Math.round(actualDuration || duration || 1));

  return (
    <div className="voice-bubble">
      <div className="voice-main-row">
        <button
          type="button"
          className="voice-play-btn"
          onClick={togglePlay}
          title={playing ? '暂停语音' : '播放语音'}
        >
          {playing ? <Pause size={14} /> : <Play size={14} />}
        </button>
        <div className="voice-track">
          <div className="voice-progress" style={{ width: `${playing ? Math.max(progress, 8) : 0}%` }} />
        </div>
        <span className="voice-duration mono">{displaySeconds}&quot;</span>
      </div>

      {transcript ? (
        <div className="voice-transcript">{transcript}</div>
      ) : (
        <button
          type="button"
          className="voice-transcribe-btn"
          disabled={transcribing}
          onClick={() => onTranscribe(mediaId)}
        >
          {transcribing ? (
            <>
              <Loader2 size={11} style={{ verticalAlign: '-2px', marginRight: 4 }} />
              转写中...
            </>
          ) : (
            <>
              <FileText size={11} style={{ verticalAlign: '-2px', marginRight: 4 }} />
              转文字
            </>
          )}
        </button>
      )}
    </div>
  );
};
