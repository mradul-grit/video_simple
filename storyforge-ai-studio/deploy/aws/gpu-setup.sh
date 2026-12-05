#!/usr/bin/env bash
# Sets up (or updates) the StoryForge GPU service on an EC2 g4dn instance started from the
# "Deep Learning Base OSS Nvidia Driver GPU AMI (Ubuntu 22.04)" (NVIDIA driver and Docker ready).
# Run by scripts/deploy-gpu.ps1 over SSH; safe to run again.
#
# The instance switches itself off after 20 idle minutes (no dubbing or sharpening request), so
# a forgotten server cannot spend the credits. Start it again from the EC2 console when needed.
set -euo pipefail

REPO=https://github.com/mradul-grit/video_simple.git
BRANCH=${BRANCH:-feat/on-device-v2}
SRC=/srv/storyforge/video_simple
log() { printf '\n== %s\n' "$*"; }

[ -f "$HOME/gpu.env" ] && sudo install -m 600 "$HOME/gpu.env" /etc/storyforge-gpu.env && rm -f "$HOME/gpu.env"
[ -f /etc/storyforge-gpu.env ] || { echo "missing /etc/storyforge-gpu.env (DUB_GPU_TOKEN)"; exit 1; }

nvidia-smi --query-gpu=name,memory.total --format=csv,noheader
if ! sudo docker info 2>/dev/null | grep -qi nvidia; then
  log "installing the NVIDIA container toolkit"
  curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
  curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list |
    sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' |
    sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null
  sudo apt-get update -q && sudo apt-get install -y -q nvidia-container-toolkit
  sudo nvidia-ctk runtime configure --runtime=docker
  sudo systemctl restart docker
fi

log "fetching the GPU service code ($BRANCH)"
sudo mkdir -p /srv/storyforge /srv/models
sudo chown "$USER" /srv/storyforge
if [ -d "$SRC/.git" ]; then
  git -C "$SRC" fetch -q --depth 1 origin "$BRANCH"
  git -C "$SRC" checkout -q -B "$BRANCH" FETCH_HEAD
else
  git clone -q --depth 1 --branch "$BRANCH" --filter=blob:none --sparse "$REPO" "$SRC"
  git -C "$SRC" sparse-checkout set storyforge-ai-studio/gpu
fi

log "building the image for CUDA (about 10 minutes the first time)"
sudo docker build -q -t storyforge-gpu --build-arg TORCH_INDEX=https://download.pytorch.org/whl/cu124 "$SRC/storyforge-ai-studio/gpu"

log "starting the service"
sudo docker rm -f storyforge-gpu >/dev/null 2>&1 || true
# The image runs as uid 1000 ("gpu"); the model folder must be writable by it.
sudo chown -R 1000:1000 /srv/models
sudo docker run -d --name storyforge-gpu --restart unless-stopped --gpus all \
  --env-file /etc/storyforge-gpu.env -e ENHANCE_MODEL_DIR=/models/realesrgan \
  -v /srv/models:/models -p 8100:8100 storyforge-gpu >/dev/null

for _ in $(seq 1 60); do
  curl -fsS http://127.0.0.1:8100/health >/dev/null 2>&1 && break
  sleep 3
done
curl -fsS http://127.0.0.1:8100/health && echo

log "downloading the models once (about 3 GB), so the first dub does not wait for them"
sudo docker exec storyforge-gpu python -c "
import torch, enhance
from chatterbox.mtl_tts import ChatterboxMultilingualTTS as M
d = 'cuda' if torch.cuda.is_available() else 'cpu'
try:
    M.from_pretrained(device=d, t3_model='v3')  # the same checkpoint app.py loads
except TypeError:
    M.from_pretrained(device=d)
enhance._fetch('realesr-general-x4v3.pth'); enhance._fetch('realesr-general-wdn-x4v3.pth')
print('models ready, cuda:', torch.cuda.is_available())
" || echo "model download did not finish; it happens on the first request instead"

log "switching off after 20 idle minutes"
sudo tee /usr/local/bin/storyforge-idle-stop >/dev/null <<'EOF'
#!/bin/sh
# Stops this instance when nothing used the GPU service for 20 minutes (checked every 5).
up=$(cut -d. -f1 /proc/uptime)
[ "$up" -lt 1500 ] && exit 0                                  # 25 minutes to use it after a start
ss -Htn state established '( sport = :8100 )' | grep -q . && exit 0     # a request is running
docker logs --since 20m storyforge-gpu 2>&1 | grep -q 'POST /v1/' && exit 0
logger "storyforge: GPU service idle for 20 minutes, stopping the instance"
/sbin/shutdown -h now
EOF
sudo chmod 755 /usr/local/bin/storyforge-idle-stop
echo '*/5 * * * * root /usr/local/bin/storyforge-idle-stop' | sudo tee /etc/cron.d/storyforge-idle-stop >/dev/null

log "done"
echo "private IP (use with deploy-aws.ps1 -GpuIp): $(hostname -I | awk '{print $1}')"
