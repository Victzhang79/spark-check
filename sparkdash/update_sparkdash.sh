#!/bin/bash
# =============================================================================
# update_sparkdash.sh — 一键更新 .100 (Unraid) 上的 sparkDash 监控面板
#
# 用法:
#   ./update_sparkdash.sh            # 更新到上游最新
#   ./update_sparkdash.sh --no-build # 只拉取代码+应用定制, 不重建镜像/容器
#   ./update_sparkdash.sh --dry-run  # 只打印将执行的操作, 不真正执行
#
# 功能(按序):
#   1. 备份当前 repo 到 /mnt/user/appdata/sparkDash_repo_backup_<时间戳>.tar.gz
#   2. 保存全部本地定制的 diff 到 local_customizations.patch
#   3. git fetch 上游
#   4. 展示待更新 commit 与 diffstat, 请求确认
#   5. fast-forward 合并到最新, 用 git apply --3way 重放本地定制 patch
#   6. 重建 sparkdash:latest 镜像(本地 build, arm64)
#   7. 按模板参数重建容器(br0 固定 IP .30, 非特权, 挂载 ssh+config,
#      保留 net.unraid.docker.managed=dockerman 标签, restart=always)
#   8. 验证 HTTP 200 + 页面标题 + 容器状态 + autostart
#
# 本地定制(全部通过统一 patch 重放):
#   - server/collectors/SystemCollector.js: df 加 -x fuse 排除 + || true
#   - server/index.js: /api/sparks/:id/gui 路由 (headless/desktop 开关)
#   - src/api/client.ts: fetchGuiStatus/setGuiMode
#   - src/components/SparkPage/SparkHeader.tsx: GUI 开关按钮
#   - src/components/ui/icons.tsx: MonitorIcon
#   若上游改动导致 patch 冲突(--3way 也失败), 脚本停止并提示人工处理.
#
# 依赖: 本地 ssh 别名 mediaserver (.100 key 认证, IdentityOnly=yes)
# =============================================================================
set -euo pipefail

HOST="mediaserver"
REPO="/mnt/user/appdata/sparkDash/repo"
APP_DATA="/mnt/user/appdata"
CONTAINER="sparkDash"
IMAGE="sparkdash:latest"
IP="192.168.50.30"
PATCH_FILE="local_customizations.patch"

DRY_RUN=0
DO_BUILD=1

# 解析参数
for arg in "$@"; do
  case "$arg" in
    --no-build) DO_BUILD=0 ;;
    --dry-run)  DRY_RUN=1 ;;
    *) echo "未知参数: $arg" >&2; exit 1 ;;
  esac
done

echo "=== sparkDash 更新流程 ==="
echo "目标: ${HOST}:${REPO}"
echo "dry-run=$DRY_RUN  build=$DO_BUILD"
echo

# SSH 前缀: 强制仅用配置里的 IdentityFile, 避免循环尝试 key 导致 lockout
SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 ${HOST}"
# dry-run 时远程只做只读探测
RUN() { if [ "$DRY_RUN" = 1 ]; then echo "[dry-run] $*"; else eval "$*"; fi; }

# ---------- 0. 连通性 + 当前版本 ----------
echo "--- [0] 连通性 / 当前版本 ---"
RUN "$SSH 'cd $REPO && git log -1 --format=\"当前: %H %ci %s\" 2>/dev/null || echo 无仓库'"

# ---------- 1. 备份 ----------
echo
echo "--- [1] 备份当前 repo ---"
RUN "$SSH 'ts=\$(date +%Y%m%d_%H%M%S); cd $APP_DATA; tar czf sparkDash_repo_backup_\${ts}.tar.gz -C sparkDash repo; echo 备份完成: /mnt/user/appdata/sparkDash_repo_backup_\${ts}.tar.gz'"

# ---------- 2. 保存本地定制 ----------
echo
echo "--- [2] 保存全部本地定制 -> $PATCH_FILE ---"
RUN "$SSH 'cd $REPO; if git diff > $APP_DATA/$PATCH_FILE && [ -s $APP_DATA/$PATCH_FILE ]; then echo \"已保存本地定制(涉及文件):\"; git diff --stat; else echo \"无本地改动\"; fi'"

# ---------- 3. fetch 上游 ----------
echo
echo "--- [3] fetch 上游 ---"
RUN "$SSH 'cd $REPO; git fetch origin 2>&1 | tail -5; echo \"待更新 commit:\"; git log --oneline HEAD..origin/main'"

# ---------- 4. 展示差异, 请求确认 ----------
echo
echo "--- [4] 差异确认 ---"
RUN "$SSH 'cd $REPO; git diff --stat HEAD origin/main | tail -30'"

if [ "$DRY_RUN" = 1 ]; then
  echo
  echo "[dry-run] 以上为将执行的操作预览. 未做任何修改."
  exit 0
fi

# 交互确认
read -r -p "确认合并并更新到上游最新? [y/N] " CONFIRM
if [[ "$CONFIRM" != "y" && "$CONFIRM" != "Y" ]]; then
  echo "已取消. 备份与 patch 已保留."
  exit 1
fi

# ---------- 5. stash + 合并 + 重放定制 ----------
echo
echo "--- [5] stash 本地改动 -> fast-forward 合并 -> 重放本地定制 (git apply --3way) ---"
# 先把本地未提交改动全部 stash, 保证工作区干净可 ff; 合并后优先 --3way 重放
# (容忍上游行号漂移), 失败则停止并提示人工处理, 不静默丢弃定制.
RUN "$SSH 'cd $REPO; \
  git stash push -m \"local customizations\" 2>/dev/null || true; \
  git merge --ff-only origin/main 2>&1 | tail -5; \
  git log -1 --format=\"已更新: %H %ci %s\"; \
  if [ -s $APP_DATA/$PATCH_FILE ]; then \
    if git apply --3way $APP_DATA/$PATCH_FILE 2>&1; then echo \"本地定制已重放 OK (--3way)\"; \
    elif git apply $APP_DATA/$PATCH_FILE 2>&1; then echo \"本地定制已重放 OK (直接 apply)\"; \
    else echo \"!! 本地定制重放失败(上游冲突), 请人工处理: $APP_DATA/$PATCH_FILE\"; exit 1; fi; \
  else echo \"无本地定制需应用\"; fi; \
  echo \"--- 重放后工作区:\"; git status --short'"

# ---------- 6. 重建镜像 ----------
if [ "$DO_BUILD" = 1 ]; then
  echo
  echo "--- [6] 重建镜像 $IMAGE (本地 build, arm64) ---"
  RUN "$SSH 'cd $REPO; docker build --pull -t $IMAGE . 2>&1 | tail -20'"
else
  echo
  echo "--- [6] 跳过镜像构建 (--no-build) ---"
fi

# ---------- 7. 重建容器 ----------
echo
echo "--- [7] 重建容器 $CONTAINER ---"
# 按模板参数重建; labels 不可变, 故 stop+rm 后用相同参数 run
RUN "$SSH 'docker stop $CONTAINER; docker rm $CONTAINER; \
  docker run -d --name $CONTAINER \
    --label net.unraid.docker.managed=dockerman \
    --label net.unraid.docker.webui=http://[IP]:[PORT:5555] \
    --restart always \
    -e NODE_ENV=production -e PORT=5555 -e LLM_PORT=8888 -e BIND_HOST=0.0.0.0 \
    -v /mnt/user/appdata/sparkDash/ssh:/root/.ssh \
    -v /mnt/user/appdata/sparkDash/config:/app/config \
    --network br0 --ip $IP \
    $IMAGE node server/index.js; \
  sleep 4; \
  echo \"--- 容器状态:\"; docker ps --format \"{{.Names}}|{{.Image}}|{{.Status}}|{{.Networks}}\" | grep $CONTAINER; \
  echo \"--- 启动日志:\"; docker logs $CONTAINER --tail 10 2>&1'"

# ---------- 8. 验证 ----------
echo
echo "--- [8] 验证 ---"
RUN "$SSH 'echo \"HTTP: \$(curl -s -o /dev/null -w %{http_code} http://$IP:5555/)\"; \
  curl -s http://$IP:5555/ | grep -oE \"<title>[^<]*</title>\"; \
  echo \"autostart: \$(cat /var/lib/docker/unraid-autostart | grep sparkDash)\"; \
  echo \"container: \$(docker ps --format {{.Names}} | grep $CONTAINER)\"'"

echo
echo "=== ✅ sparkDash 更新完成. 访问 http://$IP:5555 ==="
