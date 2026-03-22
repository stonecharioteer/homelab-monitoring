# homelab-monitoring

Ansible playbooks to deploy a centralized Prometheus + Grafana stack and node exporters across your homelab.

## Architecture

- Central monitoring VM on Proxmox (`monitoring.home.arpa`):
  - Prometheus
  - Grafana
- All monitored computers expose metrics via `node_exporter`.
- Prometheus scrapes targets based on Ansible inventory groups.
- Grafana dashboards are provisioned from this repo automatically.
- Monitoring VM also runs:
  - hourly internet speed tests
  - periodic ping reachability checks for your configured switches/IPs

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
- DNS entry pointing `monitoring.home.arpa` to your monitoring VM (you already plan to do this in Unbound + AdGuard)
- `inventories/homelab/hosts.ini` is gitignored so your private host/IP list stays local by default

## 1) Configure inventory

Create your local inventory from the template, then edit it:

```bash
cp inventories/homelab/hosts.ini.example inventories/homelab/hosts.ini
```

Set your real hosts in `inventories/homelab/hosts.ini`:

- `monitoring_server`: your Grafana/Prometheus VM
- `linux_nodes`: Linux laptops/mini PCs/VMs/LXCs
- `proxmox_hosts`: Proxmox hypervisors (optional but recommended)
- `mac_nodes`: macOS machines

## 2) Set credentials and defaults

Edit `group_vars/monitoring_server.yml`:

- `grafana_admin_user`
- `grafana_admin_password` (change this before first run)
- `monitoring_ping_targets` with labels and addresses:
  ```yaml
  monitoring_ping_targets:
    - name: living_room_tuya
      address: 192.168.1.210
    - name: office_tuya
      address: 192.168.1.211
  ```

Global scrape and exporter defaults are in `group_vars/all.yml`.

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

- Grafana: `http://monitoring.home.arpa:3000`
- Prometheus: `http://monitoring.home.arpa:9090`

## Notes for Proxmox + guests

- Add each Proxmox host under `proxmox_hosts` to monitor host-level resources.
- For detailed VM/LXC guest stats, run node exporter inside each guest OS and add them to `linux_nodes`.
- If you later want Proxmox API-level metrics (VM/LXC states from hypervisor APIs), add a dedicated Proxmox exporter as a next step.
- Ping targets and labels should be managed in Ansible (`group_vars/monitoring_server.yml`), not manually in Grafana.

## Useful per-host overrides

In `host_vars/<hostname>.yml` you can override:

- `node_exporter_port`
- `node_exporter_web_listen_address`
- `node_exporter_extra_args`
- `mac_battery_exporter_port` (for macOS battery exporter target/port)
