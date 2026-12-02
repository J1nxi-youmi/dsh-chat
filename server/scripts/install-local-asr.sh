#!/usr/bin/env bash
set -euo pipefail

# 青屿云端本地语音转文字一键部署脚本（sherpa-onnx + SenseVoice-small int8）
# 电脑端（Electron）与手机端（Flutter）共用 POST /api/transcribe

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
VENV_DIR="${SERVER_DIR}/.venv-asr"
MODEL_DIR="${SERVER_DIR}/data/asr-model"
ENV_FILE="${SERVER_DIR}/.env"

echo "[1/5] 安装系统依赖（ffmpeg / python3-venv）..."
if command -v apt-get >/dev/null 2>&1; then
  apt-get update -y
  apt-get install -y ffmpeg python3 python3-venv curl tar bzip2
elif command -v yum >/dev/null 2>&1; then
  yum install -y ffmpeg python3 curl tar bzip2 || true
fi

echo "[2/5] 创建独立 Python 虚拟环境并安装 sherpa-onnx 与 numpy..."
python3 -m venv "${VENV_DIR}"
"${VENV_DIR}/bin/pip" install --upgrade pip -i https://pypi.tuna.tsinghua.edu.cn/simple
"${VENV_DIR}/bin/pip" install sherpa-onnx numpy -i https://pypi.tuna.tsinghua.edu.cn/simple

echo "[3/5] 下载 SenseVoice-small int8 中文语音模型（约 160MB）..."
mkdir -p "${MODEL_DIR}"
if [ ! -f "${MODEL_DIR}/model.int8.onnx" ] || [ ! -f "${MODEL_DIR}/tokens.txt" ]; then
  TMP_ARCHIVE="/tmp/sensevoice-int8.tar.bz2"
  rm -f "${TMP_ARCHIVE}"
  MODEL_URL_PRIMARY="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17.tar.bz2"
  MODEL_URL_MIRROR="https://gh-proxy.com/${MODEL_URL_PRIMARY}"

  echo "尝试从国内加速镜像下载模型..."
  if ! curl -fL --retry 2 --connect-timeout 15 -o "${TMP_ARCHIVE}" "${MODEL_URL_MIRROR}"; then
    echo "镜像失败，切换 GitHub 直连下载..."
    curl -fL --retry 2 --connect-timeout 20 -o "${TMP_ARCHIVE}" "${MODEL_URL_PRIMARY}"
  fi

  TMP_EXTRACT="/tmp/sensevoice-extract"
  rm -rf "${TMP_EXTRACT}"
  mkdir -p "${TMP_EXTRACT}"
  tar -xjf "${TMP_ARCHIVE}" -C "${TMP_EXTRACT}"
  SRC_DIR="$(find "${TMP_EXTRACT}" -maxdepth 2 -name 'model.int8.onnx' -exec dirname {} \; | head -n 1)"
  if [ -z "${SRC_DIR}" ]; then
    echo "错误：解压后未找到 model.int8.onnx"
    exit 1
  fi
  cp -f "${SRC_DIR}/model.int8.onnx" "${MODEL_DIR}/model.int8.onnx"
  cp -f "${SRC_DIR}/tokens.txt" "${MODEL_DIR}/tokens.txt"
  rm -rf "${TMP_EXTRACT}" "${TMP_ARCHIVE}"
else
  echo "模型文件已存在，跳过下载。"
fi

echo "[4/5] 写入 ASR_COMMAND 到 ${ENV_FILE}..."
chmod +x "${SCRIPT_DIR}/transcribe-sensevoice.py"
ASR_CMD="${VENV_DIR}/bin/python ${SCRIPT_DIR}/transcribe-sensevoice.py {file}"

touch "${ENV_FILE}"
if grep -q '^ASR_COMMAND=' "${ENV_FILE}"; then
  sed -i "s|^ASR_COMMAND=.*|ASR_COMMAND=${ASR_CMD}|" "${ENV_FILE}"
else
  printf '\nASR_COMMAND=%s\n' "${ASR_CMD}" >> "${ENV_FILE}"
fi

echo "[5/5] 重启青屿后端服务..."
if systemctl list-unit-files | grep -q '^qingyu\.service'; then
  systemctl restart qingyu
  systemctl status qingyu --no-pager | head -n 12
else
  echo "未检测到 systemd qingyu 服务，请手动重启青屿后端以生效。"
fi

echo "✅ 云端本地语音转文字（SenseVoice int8）部署完成！Windows 与手机端均可直接使用。"
