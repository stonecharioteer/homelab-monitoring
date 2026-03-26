# homelab-monitoring

Ansible playbooks to deploy a centralized Prometheus + Grafana stack and node exporters across your homelab.

## Architecture

- Central monitoring VM on Proxmox (`monitoring.home.arpa`):
  - Prometheus (main, short retention for general system metrics)
  - Prometheus Power (long retention for power/ping/speedtest history)
  - Grafana
  - Grafana Image Renderer service (for panel/dashboard image rendering)
  - nginx reverse proxy for Grafana on port `80`
- All monitored computers expose metrics via `node_exporter`.
- Prometheus scrapes targets based on Ansible inventory groups.
- Grafana dashboards are provisioned from this repo automatically.
- Monitoring VM also runs:
  - hourly internet speed tests
  - periodic ping reachability checks for your configured switches/IPs
- Recommended retention split:
  - `prometheus_retention: 90d` (general system metrics)
  - `prometheus_power_retention: 550d` (power/ping/speedtest metrics for year-over-year comparison)

## What gets monitored on each computer

From `node_exporter`, you get:

- CPU usage, load, per-core stats
- Memory usage (used/free/cache/swap)
- Disk usage and filesystem health
- Disk I/O and basic latency signals
- Network throughput/errors/drops by interface
- Uptime and boot time
- System-level counters (processes, file descriptors, etc.)
- Laptop battery capacity/health/cycle count/charging state (Linux laptops)
- Laptop battery capacity/health/cycle count/charging state (macOS laptops)
- Host availability (`up`) and alerting for down/high-usage/low-disk
- Internet speed (download/upload/latency) from the monitoring VM
- Switch reachability metrics (`up/down`) and ping RTT
- Switch outage duration (`homelab_ping_down_for_seconds`) for "X hours power cut" views
- Quorum outage tracking (`2+` locations down by default): current/last/longest event duration

## Repo layout

- `inventories/homelab/hosts.ini`: your host groups
- `playbooks/monitoring-server.yml`: central stack on monitoring VM
- `playbooks/node-exporter-linux.yml`: Linux + Proxmox hosts
- `playbooks/node-exporter-macos.yml`: macOS hosts (Homebrew)
- `playbooks/site.yml`: run everything

## Prereqs

- Ansible installed on your control machine
- SSH access to all hosts
- `become` privileges for Linux/Proxmox hosts
- Homebrew installed on macOS hosts (for mac role)
- OpenWrt nodes need `python3` for Ansible modules
- DNS entry pointing `monitoring.home.arpa` to your monitoring VM (you already plan to do this in Unbound + AdGuard)
- `inventories/homelab/hosts.ini` is gitignored so your private host/IP list stays local by default
- Monitoring server role is currently targeted at Ubuntu/Debian hosts (native packages, no Docker)
- For Proxmox LXC deployments, the role disables `PrivateUsers` for the Debian Prometheus unit by default (`prometheus_disable_private_users: true`) to avoid `status=217/USER` startup failures.

On each OpenWrt node (once), install Python for Ansible:

```sh
opkg update
opkg install python3
```

## 1) Configure inventory

Create your local inventory from the template, then edit it:

```bash
cp inventories/homelab/hosts.ini.example inventories/homelab/hosts.ini
```

Set your real hosts in `inventories/homelab/hosts.ini`:

- `monitoring_server`: your Grafana/Prometheus VM
- `linux_nodes`: Linux laptops/mini PCs/VMs/LXCs
- `proxmox_hosts`: Proxmox hypervisors (optional but recommended)
- `openwrt_nodes`: OpenWrt routers/devices (optional)
- `mac_nodes`: macOS machines

## 2) Set credentials and defaults

Edit `inventories/homelab/group_vars/monitoring_server.yml`:

- `grafana_admin_user`
- `grafana_admin_password` (change this before first run)
- `grafana_manage_existing_admin_credentials` (default `false`, so reruns don’t overwrite a UI-changed admin password)
- `grafana_install_image_renderer` (default `true`, installs Grafana image renderer support; prefers service package, falls back to plugin)
- `grafana_image_renderer_enable_service` (default `true`, configures the renderer as a local systemd service and points Grafana at it)
- `grafana_image_renderer_token` (shared auth token between Grafana and renderer; default `-`)
- `grafana_public_domain` (required for correct external URLs behind nginx)
- `grafana_root_url` (optional override; if empty, defaults to `{{ grafana_scheme }}://{{ grafana_public_domain }}/`)
- `grafana_image_renderer_callback_url` (optional override; if empty, defaults to `http://127.0.0.1:{{ grafana_internal_port }}/`)
- `prometheus_retention` and `prometheus_power_retention`
- `monitoring_ping_interval` and `monitoring_ping_timeout_seconds` (`30s` / `2s` recommended for power-cut tracking)
- `monitoring_ping_power_cut_quorum` (default `2`) for "consider power cut when N locations go down together"
- `monitoring_ping_targets` with labels and addresses:
  ```yaml
  monitoring_ping_targets:
    - name: living_room_tuya
      address: 192.168.1.210
      location: living-room
    - name: office_tuya
      address: 192.168.1.211
      location: office
  ```

Global scrape and exporter defaults are in `inventories/homelab/group_vars/all.yml`.

## 3) Run playbooks

Run all:

```bash
ANSIBLE_LOCAL_TEMP=/tmp/ansible-local ANSIBLE_REMOTE_TEMP=/tmp/ansible-tmp \
ansible-playbook -i inventories/homelab/hosts.ini playbooks/site.yml
```

Or run in stages:

```bash
# 1) Central VM
ansible-playbook -i inventories/homelab/hosts.ini playbooks/monitoring-server.yml

# 2) Linux + Proxmox hosts
ansible-playbook -i inventories/homelab/hosts.ini playbooks/node-exporter-linux.yml

# 3) macOS hosts
ansible-playbook -i inventories/homelab/hosts.ini playbooks/node-exporter-macos.yml
```

## 4) Access

- Grafana: `http://monitoring.home.arpa`
- Prometheus (main): `http://monitoring.home.arpa:9090`
- Prometheus Power: internal datasource on `127.0.0.1:9091` (used by Grafana power panels)

## Notes for Proxmox + guests

- Add each Proxmox host under `proxmox_hosts` to monitor host-level resources.
- For detailed VM/LXC guest stats, run node exporter inside each guest OS and add them to `linux_nodes`.
- If you later want Proxmox API-level metrics (VM/LXC states from hypervisor APIs), add a dedicated Proxmox exporter as a next step.
- Ping targets and labels should be managed in Ansible (`inventories/homelab/group_vars/monitoring_server.yml`), not manually in Grafana.
- Speedtest metrics are collected only on the monitoring server and scraped from there.

## Useful per-host overrides

In `host_vars/<hostname>.yml` you can override:

- `node_exporter_port`
- `node_exporter_web_listen_address`
- `node_exporter_extra_args`
- `mac_battery_exporter_port` (for macOS battery exporter target/port)
