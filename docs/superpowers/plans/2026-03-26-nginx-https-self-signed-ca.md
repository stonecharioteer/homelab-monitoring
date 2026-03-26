# HTTPS with Self-Signed CA for Grafana/nginx Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add HTTPS support to the Grafana nginx reverse proxy using a self-signed private CA, with automatic certificate generation and renewal via Ansible.

**Architecture:** The playbook generates a private CA (key + cert) and a server certificate signed by that CA, both stored under `/etc/ssl/homelab/`. Nginx is updated to serve HTTPS on port 443 and redirect HTTP port 80 to HTTPS. Certificates are only regenerated when missing or within 30 days of expiry. The CA cert can be installed on client devices for trusted access.

**Tech Stack:** Ansible (openssl modules), nginx, Grafana

---

## File Structure

| File | Action | Responsibility |
|------|--------|----------------|
| `roles/monitoring_server/defaults/main.yml` | Modify | Add SSL-related default variables |
| `roles/monitoring_server/tasks/main.yml` | Modify | Add certificate generation tasks, update Grafana scheme config |
| `roles/monitoring_server/templates/grafana-nginx.conf.j2` | Modify | HTTPS server block + HTTP-to-HTTPS redirect |

---

### Task 1: Add SSL default variables

**Files:**
- Modify: `roles/monitoring_server/defaults/main.yml:38-51`

- [ ] **Step 1: Add SSL variables to defaults**

Add the following after the existing `grafana_scheme` / `grafana_root_url` block (around line 38), before the nginx section:

```yaml
# TLS / self-signed CA
grafana_ssl_enabled: true
grafana_ssl_dir: /etc/ssl/homelab
grafana_ssl_ca_key: "{{ grafana_ssl_dir }}/ca.key"
grafana_ssl_ca_cert: "{{ grafana_ssl_dir }}/ca.crt"
grafana_ssl_server_key: "{{ grafana_ssl_dir }}/server.key"
grafana_ssl_server_cert: "{{ grafana_ssl_dir }}/server.crt"
grafana_ssl_ca_common_name: Homelab CA
grafana_ssl_ca_validity_days: 1825       # 5 years
grafana_ssl_server_validity_days: 730    # 2 years
grafana_ssl_renew_days_before_expiry: 30
```

Also update `grafana_scheme` default from `http` to be conditional — but since defaults are static YAML, keep `grafana_scheme: http` here. The scheme will be overridden in tasks when SSL is enabled.

- [ ] **Step 2: Commit**

```bash
git add roles/monitoring_server/defaults/main.yml
git commit -m "feat: add SSL default variables for self-signed CA"
```

---

### Task 2: Add certificate generation tasks

**Files:**
- Modify: `roles/monitoring_server/tasks/main.yml` (insert after "Ensure monitoring directories exist" block, before "Configure Grafana bind address")

- [ ] **Step 1: Add SSL tasks to main.yml**

Insert the following task block after the "Ensure monitoring directories exist" task and before "Configure Grafana bind address":

```yaml
# --- TLS / self-signed CA ---------------------------------------------------

- name: Ensure SSL directory exists
  ansible.builtin.file:
    path: "{{ grafana_ssl_dir }}"
    state: directory
    owner: root
    group: root
    mode: "0700"
  when: grafana_ssl_enabled

- name: Generate private CA key
  community.crypto.openssl_privatekey:
    path: "{{ grafana_ssl_ca_key }}"
    size: 4096
    mode: "0600"
  when: grafana_ssl_enabled

- name: Generate private CA certificate
  community.crypto.x509_certificate:
    path: "{{ grafana_ssl_ca_cert }}"
    privatekey_path: "{{ grafana_ssl_ca_key }}"
    provider: selfsigned
    selfsigned_not_after: "+{{ grafana_ssl_ca_validity_days }}d"
    force: false
    mode: "0644"
  when: grafana_ssl_enabled

- name: Generate server private key
  community.crypto.openssl_privatekey:
    path: "{{ grafana_ssl_server_key }}"
    size: 2048
    mode: "0600"
  when: grafana_ssl_enabled

- name: Generate server CSR
  community.crypto.openssl_csr_pipe:
    privatekey_path: "{{ grafana_ssl_server_key }}"
    common_name: "{{ grafana_public_domain }}"
    subject_alt_name:
      - "DNS:{{ grafana_public_domain }}"
  register: grafana_ssl_server_csr
  when: grafana_ssl_enabled
  changed_when: false

- name: Check existing server certificate
  ansible.builtin.stat:
    path: "{{ grafana_ssl_server_cert }}"
  register: grafana_ssl_server_cert_stat
  when: grafana_ssl_enabled

- name: Read existing server certificate info
  community.crypto.x509_certificate_info:
    path: "{{ grafana_ssl_server_cert }}"
  register: grafana_ssl_server_cert_info
  when:
    - grafana_ssl_enabled
    - grafana_ssl_server_cert_stat.stat.exists | default(false)

- name: Determine if server certificate needs renewal
  ansible.builtin.set_fact:
    grafana_ssl_server_cert_needs_renewal: >-
      {{
        (not (grafana_ssl_server_cert_stat.stat.exists | default(false))) or
        ((grafana_ssl_server_cert_info.not_after | default(ansible_date_time.iso8601) | to_datetime('%Y-%m-%dT%H:%M:%SZ')) - (ansible_date_time.iso8601 | to_datetime('%Y-%m-%dT%H:%M:%SZ'))).days < (grafana_ssl_renew_days_before_expiry | int)
      }}
  when: grafana_ssl_enabled

- name: Sign server certificate with private CA
  community.crypto.x509_certificate:
    path: "{{ grafana_ssl_server_cert }}"
    csr_content: "{{ grafana_ssl_server_csr.csr }}"
    ownca_path: "{{ grafana_ssl_ca_cert }}"
    ownca_privatekey_path: "{{ grafana_ssl_ca_key }}"
    provider: ownca
    ownca_not_after: "+{{ grafana_ssl_server_validity_days }}d"
    mode: "0644"
  when:
    - grafana_ssl_enabled
    - grafana_ssl_server_cert_needs_renewal | bool
  notify: Restart nginx

- name: Display CA certificate path for client trust
  ansible.builtin.debug:
    msg: >-
      Self-signed CA certificate is at {{ grafana_ssl_ca_cert }} on the monitoring server.
      Copy it to your client devices and add it to their trust stores for warning-free HTTPS.
      Example for macOS: scp root@{{ grafana_public_domain }}:{{ grafana_ssl_ca_cert }} /tmp/homelab-ca.crt &&
      sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain /tmp/homelab-ca.crt
  when: grafana_ssl_enabled
```

- [ ] **Step 2: Override grafana_scheme when SSL is enabled**

In the existing "Compute effective Grafana public and callback URLs" task, the `grafana_scheme` variable is already used. Add a task just before it to override the scheme:

```yaml
- name: Override Grafana scheme to HTTPS when SSL is enabled
  ansible.builtin.set_fact:
    grafana_scheme: https
  when:
    - grafana_ssl_enabled
    - grafana_public_domain != "_"
```

- [ ] **Step 3: Commit**

```bash
git add roles/monitoring_server/tasks/main.yml
git commit -m "feat: add self-signed CA and server certificate generation tasks"
```

---

### Task 3: Update nginx template for HTTPS

**Files:**
- Modify: `roles/monitoring_server/templates/grafana-nginx.conf.j2`

- [ ] **Step 1: Rewrite nginx config template**

Replace the entire file with:

```nginx
{% if grafana_ssl_enabled | default(false) %}
server {
    listen 80;
    server_name {{ grafana_public_domain }};
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    server_name {{ grafana_public_domain }};

    ssl_certificate {{ grafana_ssl_server_cert }};
    ssl_certificate_key {{ grafana_ssl_server_key }};
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers HIGH:!aNULL:!MD5;
    ssl_prefer_server_ciphers on;

    location / {
        proxy_pass http://{{ grafana_bind_address }}:{{ grafana_internal_port }};
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_http_version 1.1;
    }
}
{% else %}
server {
    listen {{ grafana_host_port }};
    server_name {{ grafana_public_domain }};

    location / {
        proxy_pass http://{{ grafana_bind_address }}:{{ grafana_internal_port }};
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_http_version 1.1;
    }
}
{% endif %}
```

- [ ] **Step 2: Commit**

```bash
git add roles/monitoring_server/templates/grafana-nginx.conf.j2
git commit -m "feat: update nginx template for HTTPS with SSL and HTTP redirect"
```

---

### Task 4: Verify and test

- [ ] **Step 1: Run ansible-playbook syntax check**

```bash
cd /Users/stonecharioteer/code/checkouts/personal/homelab-monitoring
ansible-playbook playbooks/monitoring-server.yml --syntax-check
```

Expected: no syntax errors.

- [ ] **Step 2: Commit all remaining changes**

```bash
git add -A
git commit -m "feat: complete HTTPS self-signed CA support for monitoring server"
```
