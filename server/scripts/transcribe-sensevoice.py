#!/usr/bin/env python3
"""
青屿云端本地语音转文字脚本（基于 sherpa-onnx + SenseVoice-small int8）
用法：python3 transcribe-sensevoice.py <audio_file_path>
输出：纯识别文本到 stdout
"""
import os
import subprocess
import sys
import tempfile
import wave

import numpy as np
import sherpa_onnx


def convert_to_wav_16k(src_path: str) -> str:
    fd, wav_path = tempfile.mkstemp(prefix="qy_asr_", suffix=".wav")
    os.close(fd)
    cmd = [
        "ffmpeg",
        "-y",
        "-i",
        src_path,
        "-ar",
        "16000",
        "-ac",
        "1",
        "-c:a",
        "pcm_s16le",
        wav_path,
    ]
    proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    if proc.returncode != 0:
        try:
            os.remove(wav_path)
        except OSError:
            pass
        err = proc.stderr.decode("utf-8", errors="ignore")[-200:]
        raise RuntimeError(f"ffmpeg 转码失败: {err}")
    return wav_path


def read_wav_float32(wav_path: str):
    with wave.open(wav_path, "rb") as wf:
        sample_rate = wf.getframerate()
        frames = wf.readframes(wf.getnframes())
        samples = np.frombuffer(frames, dtype=np.int16).astype(np.float32) / 32768.0
    return samples, sample_rate


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(1)

    src_path = sys.argv[1]
    if not os.path.isfile(src_path):
        sys.stderr.write("音频文件不存在\n")
        sys.exit(1)

    script_dir = os.path.dirname(os.path.abspath(__file__))
    default_model_dir = os.path.abspath(os.path.join(script_dir, "..", "data", "asr-model"))
    model_dir = os.environ.get("ASR_MODEL_DIR", default_model_dir)

    model_file = os.path.join(model_dir, "model.int8.onnx")
    if not os.path.isfile(model_file):
        model_file = os.path.join(model_dir, "model.onnx")
    tokens_file = os.path.join(model_dir, "tokens.txt")

    if not os.path.isfile(model_file) or not os.path.isfile(tokens_file):
        sys.stderr.write(f"未找到 SenseVoice 模型文件，请先运行 install-local-asr.sh（目录：{model_dir}）\n")
        sys.exit(2)

    wav_path = convert_to_wav_16k(src_path)
    try:
        samples, sample_rate = read_wav_float32(wav_path)
        recognizer = sherpa_onnx.OfflineRecognizer.from_sense_voice(
            model=model_file,
            tokens=tokens_file,
            num_threads=int(os.environ.get("ASR_THREADS", "2")),
            use_itn=True,
            language="auto",
            provider="cpu",
        )
        stream = recognizer.create_stream()
        stream.accept_waveform(sample_rate, samples)
        recognizer.decode_stream(stream)
        text = (stream.result.text or "").strip()
        print(text)
    finally:
        try:
            os.remove(wav_path)
        except OSError:
            pass


if __name__ == "__main__":
    main()
