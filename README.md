# sys-snapshot.sh

A **single-file**, **best-effort** Linux system snapshot script that collects a comprehensive HW/SW inventory and runtime state into a timestamped folder (and optionally a `.tar.gz` bundle).

It includes checks for:

- Kernel & OS details (`uname`, `/etc/os-release`, boot cmdline, systemd state)
- **Kernel settings** (runtime `sysctl -a` + persistent sysctl config files + kernel build config if present)
- CPU topology & frequency/scaling (lscpu, cpufreq sysfs, cpupower if installed)
- Memory + **HugePages / THP** (meminfo + `/sys/kernel/mm/hugepages/*` + hugetlbfs mounts)
- **NUMA topology** (sysfs + numactl/numastat if installed)
- Disk layout/filesystems, RAID/LVM/ZFS/Btrfs (best-effort)
- Network config + per-NIC details (ip, routes, **ethtool per interface**)
- **SR-IOV** snapshot (PFs with `sriov_totalvfs/sriov_numvfs`, plus VF list + netdev mapping)
- **PCIe** inventory + link info, plus **PCIe Gen summary** (Gen1..Gen6 mapping from link speed)

> ⚠️ **Privacy note:** This captures sensitive information (IPs/MACs, routes, package list, running processes, firewall rules, etc.). Review output before sharing externally.

---

## Quick start

```bash
chmod +x sys-snapshot.sh

# Basic snapshot (no privileged extras)
./sys-snapshot.sh --tar

# Full snapshot (recommended if you can): includes SMART/NVMe logs + full boot journal
sudo ./sys-snapshot.sh --full --tar

Options
Option	Description
-o, --out DIR	Output directory name (default: sys-snapshot_<host>_<timestamp>)
--tar	Create DIR.tar.gz archive
--timeout SECONDS	Timeout per command (default: 30). Use 0 to disable.
--smart	Attempt smartctl and NVMe smart logs (root typically required)
--no-journal	Skip journalctl capture
--journal-lines N	Capture last N lines from current boot (default: 2000). Use 0 for full boot journal.
--full	Convenience flag: enables --smart and full boot journal (--journal-lines 0)
-h, --help	Show help

## Output
sys-snapshot_myhost_YYYYmmddTHHMMSSzzzz/
├── README.txt
├── MANIFEST.txt
├── SKIPPED.txt
├── meta/
├── os/
├── kernel/
├── hw/
├── storage/
├── net/
├── logs/
├── security/
└── sw/

