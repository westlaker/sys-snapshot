# sys-snapshot.sh

A **single-file**, **best-effort** Linux system “snapshot” script that collects a comprehensive HW/SW inventory and runtime state into a timestamped folder (and optionally a `.tar.gz` bundle).

It captures things like:

- Kernel & OS details (release, cmdline, systemd, services)
- CPU topology & frequency/scaling (lscpu, cpufreq sysfs, cpupower if present)
- Memory layout + hugepages/THP + **NUMA topology** (sysfs, numactl/numastat if present)
- PCIe inventory + PCIe link width/speed (lspci + sysfs)
- Disk layout, filesystems, mounts, RAID/LVM/ZFS/Btrfs (best-effort)
- Network configuration + per-NIC details (ip, routes, ethtool per interface)
- Processes & basic runtime state (ps/top/pstree, namespaces, IPC)
- Logs (dmesg, journalctl) and kernel/sysctl state

> ⚠️ **Privacy note:** This can include sensitive information (IP/MAC addresses, routes, package list, running processes, firewall rules, etc.). Review the output before sharing.

---

## Contents

- [Quick start](#quick-start)
- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Usage](#usage)
- [Options](#options)
- [What gets collected](#what-gets-collected)
- [Output structure](#output-structure)
- [Security & privacy](#security--privacy)
- [Troubleshooting](#troubleshooting)
- [License](#license)

---

## Quick start

```bash
chmod +x sys-snapshot.sh

# Basic snapshot (no privileged extras)
./sys-snapshot.sh --tar

# Full snapshot (recommended if you can): includes SMART/NVMe logs + full boot journal
sudo ./sys-snapshot.sh --full --tar

