#!/usr/bin/env bash
# Sets up (or updates) the StoryForge server on a fresh Ubuntu 24.04 Lightsail instance.
# Run by scripts/deploy-aws.ps1 over SSH; safe to run again (it updates the code and restarts).
#   BRANCH=feat/on-device-v2 bash server-setup.sh
set -euo pipefail

REPO=https://github.com/mradul-grit/video_simple.git
BRANCH=${BRANCH:-feat/on-device-v2}
ROOT=/srv/storyforge
APP=$ROOT/video_simple/storyforge-ai-studio
COMPOSE="docker compose -f docker-compose.yml -f docker-compose.prod.yml -f deploy/aws/docker-compose.aws.yml --env-file .env.prod --profile dub --profile enhance"

log() { printf '\n== %s\n' "$*"; }

# 2 GB of RAM is enough to run StoryForge, not to build its images: add swap once.
if ! swapon --show | grep -q /swapfile; then
  log "adding 4 GB swap"
  sudo fallocate -l 4G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile >/dev/null
  sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
  echo 'vm.swappiness=10' | sudo tee /etc/sysctl.d/90-storyforge.conf >/dev/null
  sudo sysctl -q -p /etc/sysctl.d/90-storyforge.conf
fi

if ! command -v docker >/dev/null; then
  log "installing Docker"
  sudo apt-get update -q
  sudo apt-get install -y -q ca-certificates curl git
  sudo install -m 0755 -d /etc/apt/keyrings
  sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  sudo chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" |
    sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
  sudo apt-get update -q
  sudo apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  sudo usermod -aG docker "$USER"
  # Keep container logs from filling the disk.
  echo '{"log-driver":"json-file","log-opts":{"max-size":"20m","max-file":"3"}}' | sudo tee /etc/docker/daemon.json >/dev/null
  sudo systemctl restart docker
fi

log "fetching the code ($BRANCH)"
sudo mkdir -p "$ROOT" /srv/backups
sudo chown "$USER" "$ROOT" /srv/backups
if [ -d "$ROOT/video_simple/.git" ]; then
  git -C "$ROOT/video_simple" fetch -q origin "$BRANCH"
  git -C "$ROOT/video_simple" checkout -q -B "$BRANCH" "origin/$BRANCH"
else
  git clone -q --branch "$BRANCH" "$REPO" "$ROOT/video_simple"
fi

# The environment file was copied next to this script by deploy-aws.ps1.
if [ -f "$HOME/storyforge.env" ]; then
  install -m 600 "$HOME/storyforge.env" "$APP/.env.prod"
  rm -f "$HOME/storyforge.env"
fi
[ -f "$APP/.env.prod" ] || { echo "missing $APP/.env.prod"; exit 1; }

log "building and starting (the first build takes 10-20 minutes)"
cd "$APP"
sudo $COMPOSE build
sudo $COMPOSE up -d --remove-orphans
sudo docker image prune -f >/dev/null

# Nightly database backup, the last 7 kept on the server.
sudo tee /etc/cron.daily/storyforge-backup >/dev/null <<'EOF'
#!/bin/sh
set -e
f=/srv/backups/storyforge-$(date +%F).sql.gz
docker exec storyforge-ai-studio-postgres-1 pg_dump -U storyforge storyforge | gzip > "$f.tmp" && mv "$f.tmp" "$f"
find /srv/backups -name 'storyforge-*.sql.gz' -mtime +7 -delete
EOF
sudo chmod 755 /etc/cron.daily/storyforge-backup

log "waiting for the API"
for _ in $(seq 1 60); do
  if curl -fsS http://127.0.0.1:8000/api/v1/health/live >/dev/null 2>&1; then
    echo "API is up"
    sudo $COMPOSE ps --format 'table {{.Service}}\t{{.Status}}'
    exit 0
  fi
  sleep 5
done
echo "the API did not come up; recent logs:"
sudo $COMPOSE logs --tail 60 api
exit 1
