#!/usr/bin/env bash
# 不停服升级 / 重启 new-api：逐批替换实例，任何时刻都有实例在处理请求。
#   主节点：deploy/ops/rolling-update.sh
#   从节点：deploy/ops/rolling-update.sh --node
# 先 docker compose pull 拉取新镜像（在 .env 里改了 NEW_API_IMAGE 也一样），然后：
#   1. 新开一批工作实例，等它们健康
#   2. 让旧实例优雅退出（正在进行的流式对话最多给 120 秒收尾）
#   3. 主节点最后重启主实例（这期间由工作实例服务）
# 改了 .env 里 new-api 相关的配置后，也用本脚本生效，不要直接 docker compose up -d。
set -euo pipefail

cd "$(dirname "$0")/.."
if [ "${1:-}" = "--node" ]; then
  cd node
  service="new-api"
  count_var="APP_REPLICAS"
  default_count=2
  master=""
else
  service="new-api-worker"
  count_var="APP_WORKERS"
  default_count=1
  master="new-api"
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a
count="${!count_var:-$default_count}"

wait_healthy() { # 等待给定的容器全部健康
  local ids=("$@") n
  for _ in $(seq 1 60); do
    n=0
    for id in "${ids[@]}"; do
      [ "$(docker inspect -f '{{.State.Health.Status}}' "$id" 2>/dev/null)" = healthy ] && n=$((n + 1))
    done
    [ "$n" -eq "${#ids[@]}" ] && return 0
    sleep 5
  done
  return 1
}

echo "==> 拉取镜像"
docker compose pull -q "$service" ${master:+"$master"}

if [ "$count" -gt 0 ]; then
  mapfile -t old < <(docker compose ps -q "$service")
  echo "==> 启动 $count 个新的 $service 实例（旧实例 ${#old[@]} 个继续服务）"
  docker compose up -d --no-deps --no-recreate --scale "$service=$(( ${#old[@]} + count ))" "$service" 2>&1 | grep -v '^ Container .* Running$' || true
  mapfile -t all < <(docker compose ps -q "$service")
  new=()
  for id in "${all[@]}"; do
    [[ " ${old[*]} " == *" $id "* ]] || new+=("$id")
  done
  if ! wait_healthy "${new[@]}"; then
    echo "新实例 5 分钟内没有就绪，已停止升级，旧实例仍在服务。请查看：docker compose logs $service" >&2
    exit 1
  fi
  if [ "${#old[@]}" -gt 0 ]; then
    echo "==> 新实例已就绪，让 ${#old[@]} 个旧实例优雅退出（最多等 130 秒）"
    docker stop -t 130 "${old[@]}" >/dev/null
    docker rm "${old[@]}" >/dev/null
  fi
fi

if [ -n "$master" ]; then
  if [ "$count" -eq 0 ]; then
    echo "提示：APP_WORKERS=0，主实例重启期间（约 10 到 30 秒）服务会中断。" >&2
  fi
  echo "==> 重启主实例"
  docker compose up -d --no-deps "$master"
  if ! wait_healthy "$master"; then
    echo "主实例 5 分钟内没有就绪，请查看：docker compose logs $master" >&2
    exit 1
  fi
fi

echo "==> 完成，当前实例："
docker compose ps "$service" ${master:+"$master"} --format 'table {{.Name}}\t{{.Image}}\t{{.Status}}'
