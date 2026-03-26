#!/usr/bin/env bash
set -euo pipefail

INVENTORY="${1:-inventories/homelab/hosts.ini}"
MONITOR_GROUP="${2:-monitoring_server}"
TARGET_PATTERN="${3:-linux_nodes:proxmox_hosts:openwrt_nodes}"

if [ -z "${BASH_VERSION:-}" ]; then
  echo "This script requires bash. Run: bash $0 [inventory] [monitor_group] [target_pattern] [ansible args...]" >&2
  exit 1
fi

if [ "$#" -gt 3 ]; then
  EXTRA_ARGS=("${@:4}")
else
  EXTRA_ARGS=()
fi

# These defaults avoid temp/control-path permission issues on some systems.
export ANSIBLE_LOCAL_TEMP="${ANSIBLE_LOCAL_TEMP:-/tmp/ansible-local}"
export ANSIBLE_REMOTE_TEMP="${ANSIBLE_REMOTE_TEMP:-/tmp/ansible-remote}"
export ANSIBLE_SSH_CONTROL_PATH_DIR="${ANSIBLE_SSH_CONTROL_PATH_DIR:-/tmp/ansible-cp}"
mkdir -p "${ANSIBLE_LOCAL_TEMP}" "${ANSIBLE_REMOTE_TEMP}" "${ANSIBLE_SSH_CONTROL_PATH_DIR}"

echo "=== Timestamp ==="
date -Iseconds
echo

echo "=== Inventory ==="
echo "${INVENTORY}"
echo

echo "=== Target groups pattern ==="
echo "${TARGET_PATTERN}"
echo

TARGETS=()
while IFS= read -r host; do
  if [ -n "$host" ]; then
    TARGETS+=("$host")
  fi
done < <(ansible "${EXTRA_ARGS[@]}" -i "${INVENTORY}" "${TARGET_PATTERN}" --list-hosts | awk 'NR>1 {print $1}')

if [ "${#TARGETS[@]}" -eq 0 ]; then
  echo "No targets resolved from pattern: ${TARGET_PATTERN}" >&2
  exit 1
fi

TARGETS_JOINED="${TARGETS[*]}"

echo "=== Resolved targets ==="
printf '%s\n' "${TARGETS[@]}"
echo

echo "=== node_exporter reachability from monitoring host ==="
ansible "${EXTRA_ARGS[@]}" -i "${INVENTORY}" "${MONITOR_GROUP}" -b -m shell -a "for h in ${TARGETS_JOINED}; do curl -sf \"http://\$h:9100/metrics\" >/dev/null && echo \"\$h OK\" || echo \"\$h FAIL\"; done"
echo

echo "=== Prometheus main (:9090) active targets ==="
ansible "${EXTRA_ARGS[@]}" -i "${INVENTORY}" "${MONITOR_GROUP}" -b -m shell -a 'if command -v jq >/dev/null 2>&1; then curl -s http://127.0.0.1:9090/api/v1/targets?state=active | jq ".data.activeTargets[] | {scrapeUrl, health, lastError}"; else curl -s http://127.0.0.1:9090/api/v1/targets?state=active; fi'
echo

echo "=== Prometheus power (:9091) active targets ==="
ansible "${EXTRA_ARGS[@]}" -i "${INVENTORY}" "${MONITOR_GROUP}" -b -m shell -a 'if command -v jq >/dev/null 2>&1; then curl -s http://127.0.0.1:9091/api/v1/targets?state=active | jq ".data.activeTargets[] | {scrapeUrl, health, lastError}"; else curl -s http://127.0.0.1:9091/api/v1/targets?state=active; fi'
echo

echo "=== Monitoring services status ==="
ansible "${EXTRA_ARGS[@]}" -i "${INVENTORY}" "${MONITOR_GROUP}" -b -m shell -a 'systemctl is-active prometheus prometheus-power grafana-server nginx || true'
echo

echo "=== node_exporter textfile collector diagnostics ==="
ansible "${EXTRA_ARGS[@]}" -i "${INVENTORY}" "${MONITOR_GROUP}" -b -m shell -a 'for f in /var/lib/node_exporter/textfile_collector/*.prom; do if [ ! -e "$f" ]; then echo "No .prom files found in textfile collector"; break; fi; echo "--- $f"; if promtool check metrics < "$f" >/dev/null 2>&1; then echo "OK"; else promtool check metrics < "$f"; fi; done; echo "--- collector sample"; curl -s http://127.0.0.1:9100/metrics | grep -E "^node_textfile_scrape_error|^homelab_ping_|^homelab_speedtest_" | head -n 80'
