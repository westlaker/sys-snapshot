#!/usr/bin/env bash
# sys-snapshot.sh - comprehensive HW/SW snapshot for Linux
# Output: directory full of command outputs (+ optional tar.gz)
#
# Run:
#   chmod +x sys-snapshot.sh
#   ./sys-snapshot.sh --tar
#   sudo ./sys-snapshot.sh --full --tar
#
# Notes:
# - Best-effort: missing tools are skipped; failures go to SKIPPED.txt
# - Some data requires root (dmidecode, SMART, firewall rules, full journal, etc.)
# - This script collects sensitive info (IPs/MACs/routes/packages/processes). Review before sharing.

set -euo pipefail
IFS=$'\n\t'

VERSION="1.3"

OUTDIR=""
DO_TAR=0
INCLUDE_SMART=0
INCLUDE_JOURNAL=1
JOURNAL_LINES=2000     # if 0 => full boot journal (can be large)
TIMEOUT_DEFAULT=30     # seconds per command (override with --timeout)
TIMEOUT_SMART=120

usage() {
  cat <<'EOF'
sys-snapshot.sh - comprehensive Linux HW/SW snapshot

Usage:
  sys-snapshot.sh [options]

Options:
  -o, --out DIR           Output directory (default: sys-snapshot_<host>_<timestamp>)
  --tar                   Create tar.gz archive of the output directory
  --timeout SECONDS       Per-command timeout (default: 30). Use 0 to disable timeouts.
  --smart                 Try smartctl/nvme smart logs (root typically required)
  --no-journal            Skip journalctl capture
  --journal-lines N       Number of journal lines from current boot (default: 2000). Use 0 for full boot journal.
  --full                  Enable extra heavy/privileged collection (equivalent to: --smart + full journal)
  -h, --help              Show this help

Examples:
  ./sys-snapshot.sh --tar
  sudo ./sys-snapshot.sh --full --tar
  ./sys-snapshot.sh --timeout 0 --tar

EOF
}

# --- arg parsing ---
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--out) OUTDIR="${2:-}"; shift 2 ;;
    --tar) DO_TAR=1; shift ;;
    --timeout) TIMEOUT_DEFAULT="${2:-}"; shift 2 ;;
    --smart) INCLUDE_SMART=1; shift ;;
    --no-journal) INCLUDE_JOURNAL=0; shift ;;
    --journal-lines) JOURNAL_LINES="${2:-}"; shift 2 ;;
    --full)
      INCLUDE_SMART=1
      INCLUDE_JOURNAL=1
      JOURNAL_LINES=0
      shift
      ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 2 ;;
  esac
done

# --- helpers ---
have() { command -v "$1" >/dev/null 2>&1; }

sanitize() {
  # safe for filenames/paths
  echo "$1" | sed -E 's/[^A-Za-z0-9._-]+/_/g'
}

HOST_SHORT="$(hostname -s 2>/dev/null || hostname 2>/dev/null || echo unknown)"
TS="$(date +%Y%m%dT%H%M%S%z)"
if [[ -z "$OUTDIR" ]]; then
  OUTDIR="sys-snapshot_${HOST_SHORT}_${TS}"
fi

mkdir -p "$OUTDIR"
SKIPPED="$OUTDIR/SKIPPED.txt"
MANIFEST="$OUTDIR/MANIFEST.txt"
README="$OUTDIR/README.txt"
: >"$SKIPPED"
: >"$MANIFEST"

SUDO=()
if [[ ${EUID:-99999} -ne 0 ]]; then
  if have sudo && sudo -n true 2>/dev/null; then
    SUDO=(sudo -n)
  fi
fi

run_cmd_to() {
  local timeout_s="$1"; shift
  local rel="$1"; shift
  local outfile="$OUTDIR/$rel"
  local outdir
  outdir="$(dirname "$outfile")"
  mkdir -p "$outdir"

  local errfile="${outfile}.stderr"
  : >"$errfile"

  {
    echo "### sys-snapshot ${VERSION}"
    echo "### timestamp : $(date -Is)"
    echo "### hostname  : $(hostname -f 2>/dev/null || hostname 2>/dev/null || echo unknown)"
    echo "### user      : $(id 2>/dev/null || true)"
    echo "### command   : $*"
    echo
  } >"$outfile"

  local rc=0
  set +e
  if [[ "$timeout_s" != "0" ]] && have timeout; then
    timeout --preserve-status "${timeout_s}s" "$@" >>"$outfile" 2>>"$errfile"
    rc=$?
  else
    "$@" >>"$outfile" 2>>"$errfile"
    rc=$?
  fi
  set -e

  {
    echo
    echo "### exit_code : $rc"
  } >>"$outfile"

  if [[ $rc -ne 0 ]]; then
    echo "$rel (rc=$rc): $*" >>"$SKIPPED"
  fi
  echo "$rel" >>"$MANIFEST"
}

run_cmd() { run_cmd_to "$TIMEOUT_DEFAULT" "$@"; }

run_root_cmd() {
  local rel="$1"; shift
  if [[ ${EUID:-99999} -eq 0 ]]; then
    run_cmd "$rel" "$@"
  elif [[ ${#SUDO[@]} -gt 0 ]]; then
    run_cmd "$rel" "${SUDO[@]}" "$@"
  else
    echo "$rel (needs root): $*" >>"$SKIPPED"
  fi
}

run_if_have() {
  local bin="$1"; shift
  local rel="$1"; shift
  if have "$bin"; then
    run_cmd "$rel" "$@"
  else
    echo "$rel (missing $bin): $*" >>"$SKIPPED"
  fi
}

run_root_if_have() {
  local bin="$1"; shift
  local rel="$1"; shift
  if have "$bin"; then
    run_root_cmd "$rel" "$@"
  else
    echo "$rel (missing $bin): $*" >>"$SKIPPED"
  fi
}

write_readme() {
  cat >"$README" <<EOF
sys-snapshot ${VERSION}
Generated: $(date -Is)
Host: $(hostname -f 2>/dev/null || hostname 2>/dev/null || echo unknown)
User: $(id 2>/dev/null || true)
Output dir: $(realpath "$OUTDIR" 2>/dev/null || echo "$OUTDIR")

Notes:
- This is a best-effort snapshot. Missing tools or permission issues are logged in SKIPPED.txt
- Some captures are large (sysctl -a, journal, package lists, ps output).
- Review data before sharing externally (IP/MACs, routes, package list, running processes, etc.).
EOF
  echo "README.txt" >>"$MANIFEST"
}
write_readme

# --- META / BASIC ---
run_cmd "meta/date.txt" date -Is
run_cmd "meta/uname-a.txt" uname -a
run_cmd "meta/uptime.txt" uptime
run_if_have "hostnamectl" "meta/hostnamectl.txt" hostnamectl
run_if_have "timedatectl" "meta/timedatectl.txt" timedatectl
run_cmd "meta/whoami_id.txt" bash -lc 'whoami; echo; id; echo; groups || true'
run_cmd "meta/locale.txt" locale
run_cmd "meta/ulimit.txt" bash -lc 'ulimit -a'
run_if_have "who" "meta/who.txt" who -a
run_if_have "w" "meta/w.txt" w
run_if_have "last" "meta/last.txt" bash -lc 'last -x 2>/dev/null | head -n 200 || true'
run_if_have "dmesg" "logs/dmesg.txt" dmesg -T
run_root_if_have "dmesg" "logs/dmesg_root.txt" dmesg -T

# --- OS / RELEASE / BOOT ---
run_cmd "os/os-release.txt" bash -lc 'cat /etc/os-release 2>/dev/null || true'
run_cmd "os/issue.txt" bash -lc 'cat /etc/issue 2>/dev/null || true'
run_if_have "lsb_release" "os/lsb_release.txt" lsb_release -a
run_cmd "os/redhat-release.txt" bash -lc 'cat /etc/redhat-release 2>/dev/null || true'
run_cmd "os/debian-version.txt" bash -lc 'cat /etc/debian_version 2>/dev/null || true'
run_if_have "systemd-analyze" "os/systemd-analyze.txt" systemd-analyze
run_if_have "systemd-analyze" "os/systemd-analyze_blame.txt" systemd-analyze blame
run_if_have "systemctl" "os/systemctl_version.txt" systemctl --version
run_if_have "systemctl" "os/services_running.txt" systemctl list-units --type=service --state=running --no-pager
run_if_have "systemctl" "os/services_failed.txt" systemctl --failed --no-pager
run_if_have "systemctl" "os/timers.txt" systemctl list-timers --all --no-pager

# --- KERNEL / MODULES / SYSCTL ---
run_cmd "kernel/proc_version.txt" bash -lc 'cat /proc/version 2>/dev/null || true'
run_cmd "kernel/proc_cmdline.txt" bash -lc 'cat /proc/cmdline 2>/dev/null || true'
run_if_have "sysctl" "kernel/sysctl-a.txt" sysctl -a
run_if_have "lsmod" "kernel/lsmod.txt" lsmod
run_cmd "kernel/modules_loaded_proc.txt" bash -lc 'cat /proc/modules 2>/dev/null || true'
run_cmd "kernel/vulnerabilities.txt" bash -lc 'for f in /sys/devices/system/cpu/vulnerabilities/*; do echo "== $f =="; cat "$f" 2>/dev/null; echo; done'

# Persistent kernel tuning + kernel build config (NEW)
run_cmd "kernel/sysctl_conf_files.txt" bash -lc '
  echo "== /etc/sysctl.conf =="; cat /etc/sysctl.conf 2>/dev/null || true; echo
  for d in /etc/sysctl.d /run/sysctl.d /usr/local/lib/sysctl.d /usr/lib/sysctl.d /lib/sysctl.d; do
    if [[ -d "$d" ]]; then
      echo "== Directory: $d =="
      ls -la "$d" 2>/dev/null || true
      echo
      for f in "$d"/*.conf; do
        [[ -r "$f" ]] || continue
        echo "---- $f ----"
        sed -n "1,200p" "$f" 2>/dev/null || true
        echo
      done
    fi
  done
'

run_cmd "kernel/kernel_build_config.txt" bash -lc '
  echo "== /boot/config-$(uname -r) =="
  cat "/boot/config-$(uname -r)" 2>/dev/null || true
  echo
  echo "== /proc/config.gz (if enabled) =="
  zcat /proc/config.gz 2>/dev/null || true
'

# --- CPU / FREQ / TOPOLOGY ---
run_if_have "lscpu" "hw/lscpu.txt" lscpu
run_if_have "lscpu" "hw/lscpu_extended.txt" lscpu -e
run_cmd "hw/proc_cpuinfo.txt" bash -lc 'cat /proc/cpuinfo 2>/dev/null || true'

run_if_have "cpupower" "hw/cpupower_frequency-info.txt" cpupower frequency-info

run_cmd "hw/cpufreq_sysfs.txt" bash -lc '
  shopt -s nullglob
  echo "CPU frequency / scaling info via sysfs"
  echo
  for cpu in /sys/devices/system/cpu/cpu[0-9]*; do
    c=$(basename "$cpu")
    echo "== $c =="
    for f in scaling_driver scaling_governor scaling_min_freq scaling_max_freq cpuinfo_min_freq cpuinfo_max_freq \
             bios_limit related_cpus affected_cpus; do
      p="$cpu/cpufreq/$f"
      if [[ -r "$p" ]]; then
        printf "%-20s : %s\n" "$f" "$(cat "$p" 2>/dev/null)"
      fi
    done
    if [[ -r "$cpu/cpufreq/scaling_cur_freq" ]]; then
      printf "%-20s : %s\n" "scaling_cur_freq" "$(cat "$cpu/cpufreq/scaling_cur_freq" 2>/dev/null)"
    elif [[ -r "$cpu/cpufreq/cpuinfo_cur_freq" ]]; then
      printf "%-20s : %s\n" "cpuinfo_cur_freq" "$(cat "$cpu/cpufreq/cpuinfo_cur_freq" 2>/dev/null)"
    fi
    echo
  done
'

run_cmd "hw/irq_affinity.txt" bash -lc 'cat /proc/interrupts 2>/dev/null || true'

# --- MEMORY / NUMA ---
run_if_have "free" "hw/free.txt" free -h
run_cmd "hw/proc_meminfo.txt" bash -lc 'cat /proc/meminfo 2>/dev/null || true'
run_if_have "vmstat" "hw/vmstat_s.txt" vmstat -s
run_if_have "lsmem" "hw/lsmem.txt" lsmem --all 2>/dev/null || lsmem 2>/dev/null || true

run_cmd "hw/hugepages_thp.txt" bash -lc '
  echo "== HugePages in /proc/meminfo =="
  grep -i Huge /proc/meminfo 2>/dev/null || true
  echo
  echo "== Transparent HugePages (THP) =="
  for f in /sys/kernel/mm/transparent_hugepage/enabled \
           /sys/kernel/mm/transparent_hugepage/defrag \
           /sys/kernel/mm/transparent_hugepage/khugepaged/defrag; do
    if [[ -r "$f" ]]; then
      echo "$f: $(cat "$f" 2>/dev/null)"
    fi
  done
'

# Deeper hugepages sysfs (NEW)
run_cmd "hw/hugepages_sysfs.txt" bash -lc '
  if [[ -d /sys/kernel/mm/hugepages ]]; then
    for hp in /sys/kernel/mm/hugepages/hugepages-*; do
      [[ -d "$hp" ]] || continue
      echo "== $(basename "$hp") =="
      for f in nr_hugepages free_hugepages resv_hugepages surplus_hugepages; do
        [[ -r "$hp/$f" ]] && echo "$f: $(cat "$hp/$f")"
      done
      echo
    done
  else
    echo "No /sys/kernel/mm/hugepages found."
  fi
  echo "== hugetlbfs mounts (findmnt) =="
  command -v findmnt >/dev/null 2>&1 && findmnt -t hugetlbfs 2>/dev/null || true
'

run_cmd "hw/numa_sysfs.txt" bash -lc '
  if [[ -d /sys/devices/system/node ]]; then
    echo "NUMA nodes (sysfs):"
    echo
    for n in /sys/devices/system/node/node*; do
      [[ -d "$n" ]] || continue
      nn=$(basename "$n")
      echo "== $nn =="
      [[ -r "$n/cpulist" ]] && echo "cpulist: $(cat "$n/cpulist")"
      [[ -r "$n/meminfo" ]] && { echo "-- meminfo --"; head -n 80 "$n/meminfo"; }
      [[ -r "$n/distance" ]] && echo "distance: $(cat "$n/distance")"
      echo
    done
  else
    echo "No /sys/devices/system/node directory found."
  fi
'

run_if_have "numactl" "hw/numactl_hardware.txt" numactl --hardware
run_if_have "numastat" "hw/numastat.txt" numastat

# --- DMI / BIOS / FIRMWARE ---
run_cmd "hw/dmi_sysfs.txt" bash -lc '
  if [[ -d /sys/class/dmi/id ]]; then
    for f in /sys/class/dmi/id/*; do
      [[ -r "$f" ]] || continue
      bn=$(basename "$f")
      echo "== $bn =="
      cat "$f" 2>/dev/null || true
      echo
    done
  else
    echo "No /sys/class/dmi/id directory found."
  fi
'

run_root_if_have "dmidecode" "hw/dmidecode_system_baseboard_bios.txt" dmidecode -t system -t baseboard -t bios
run_root_if_have "dmidecode" "hw/dmidecode_memory.txt" dmidecode -t memory
run_root_if_have "dmidecode" "hw/dmidecode_processor.txt" dmidecode -t processor
run_root_if_have "efibootmgr" "hw/efibootmgr.txt" efibootmgr -v

# --- PCIe / USB / HW INVENTORY ---
run_if_have "lspci" "hw/lspci_nnk.txt" lspci -nnk
run_if_have "lspci" "hw/lspci_nnvv.txt" lspci -nnvv
run_if_have "lspci" "hw/lspci_tv.txt" lspci -tv
run_if_have "lsusb" "hw/lsusb.txt" lsusb
run_if_have "lsusb" "hw/lsusb_tree.txt" lsusb -t

run_cmd "hw/pci_sysfs_links.txt" bash -lc '
  if [[ -d /sys/bus/pci/devices ]]; then
    echo "PCI devices & link info from sysfs (best-effort):"
    echo
    for d in /sys/bus/pci/devices/*; do
      [[ -d "$d" ]] || continue
      bdf=$(basename "$d")
      vend=$(cat "$d/vendor" 2>/dev/null || echo "?")
      dev=$(cat "$d/device" 2>/dev/null || echo "?")
      cls=$(cat "$d/class" 2>/dev/null || echo "?")
      echo "== $bdf vendor=$vend device=$dev class=$cls =="
      for f in current_link_speed current_link_width max_link_speed max_link_width numa_node; do
        if [[ -r "$d/$f" ]]; then
          printf "%-18s : %s\n" "$f" "$(cat "$d/$f" 2>/dev/null)"
        fi
      done
      if [[ -L "$d/driver" ]]; then
        echo "driver: $(basename "$(readlink -f "$d/driver")")"
      fi
      echo
    done
  else
    echo "No /sys/bus/pci/devices found."
  fi
'

# PCIe Gen labeling summary (NEW)
run_cmd "hw/pcie_link_summary.txt" bash -lc '
  pcie_gen() {
    # Map common PCIe link speeds to generations.
    # Gen1 2.5, Gen2 5.0, Gen3 8.0, Gen4 16.0, Gen5 32.0, Gen6 64.0 GT/s
    case "$1" in
      2.5*)  echo "Gen1" ;;
      5.0*)  echo "Gen2" ;;
      8.0*)  echo "Gen3" ;;
      16.0*) echo "Gen4" ;;
      32.0*) echo "Gen5" ;;
      64.0*) echo "Gen6" ;;
      *)     echo "Unknown" ;;
    esac
  }

  printf "%-14s %-10s %-8s %-10s %-10s %-8s %-10s %s\n" "BDF" "CUR_SPD" "CUR_W" "CUR_GEN" "MAX_SPD" "MAX_W" "MAX_GEN" "DRIVER"
  printf "%-14s %-10s %-8s %-10s %-10s %-8s %-10s %s\n" "--------------" "----------" "--------" "----------" "----------" "--------" "----------" "------"

  for d in /sys/bus/pci/devices/*; do
    [[ -d "$d" ]] || continue
    bdf=$(basename "$d")
    cur_spd=$(cat "$d/current_link_speed" 2>/dev/null || echo "-")
    cur_w=$(cat "$d/current_link_width" 2>/dev/null || echo "-")
    max_spd=$(cat "$d/max_link_speed" 2>/dev/null || echo "-")
    max_w=$(cat "$d/max_link_width" 2>/dev/null || echo "-")
    drv="-"
    [[ -L "$d/driver" ]] && drv=$(basename "$(readlink -f "$d/driver")")

    cur_gen=$(pcie_gen "$cur_spd")
    max_gen=$(pcie_gen "$max_spd")

    if [[ "$cur_spd" != "-" || "$max_spd" != "-" ]]; then
      printf "%-14s %-10s %-8s %-10s %-10s %-8s %-10s %s\n" "$bdf" "$cur_spd" "x$cur_w" "$cur_gen" "$max_spd" "x$max_w" "$max_gen" "$drv"
    fi
  done
'

# --- STORAGE / DISKS / FS / RAID / LVM ---
run_if_have "lsblk" "storage/lsblk.txt" lsblk -a -o NAME,KNAME,TYPE,SIZE,MODEL,SERIAL,WWN,TRAN,ROTA,MOUNTPOINT,FSTYPE,UUID,PARTUUID,PKNAME,MAJ:MIN,HCTL
run_if_have "blkid" "storage/blkid.txt" blkid
run_cmd "storage/proc_partitions.txt" bash -lc 'cat /proc/partitions 2>/dev/null || true'
run_cmd "storage/proc_mounts.txt" bash -lc 'cat /proc/mounts 2>/dev/null || true'
run_if_have "df" "storage/df_hT.txt" df -hT
run_if_have "findmnt" "storage/findmnt_all.txt" findmnt -a
run_if_have "mount" "storage/mount.txt" mount
run_cmd "storage/fstab.txt" bash -lc 'cat /etc/fstab 2>/dev/null || true'
run_cmd "storage/mdstat.txt" bash -lc 'cat /proc/mdstat 2>/dev/null || true'

run_if_have "mdadm" "storage/mdadm_scan.txt" mdadm --detail --scan
run_root_if_have "mdadm" "storage/mdadm_detail_all.txt" bash -lc '
  set -e
  if [[ -r /proc/mdstat ]]; then
    for md in $(awk "/^md[0-9]+/ {print \$1}" /proc/mdstat); do
      echo "== /dev/$md =="
      mdadm --detail "/dev/$md" 2>/dev/null || true
      echo
    done
  fi
'

run_if_have "pvs" "storage/lvm_pvs.txt" pvs -a -o +pv_used,pv_free,vg_name
run_if_have "vgs" "storage/lvm_vgs.txt" vgs -a -o +vg_free,vg_size,vg_uuid
run_if_have "lvs" "storage/lvm_lvs.txt" lvs -a -o +devices,lv_size,lv_attr,segtype,origin,lv_uuid

run_if_have "zpool" "storage/zpool_status.txt" zpool status -v
run_if_have "zfs" "storage/zfs_list.txt" zfs list
run_if_have "btrfs" "storage/btrfs_show.txt" btrfs filesystem show
run_if_have "btrfs" "storage/btrfs_df.txt" btrfs filesystem df / 2>/dev/null || true
run_if_have "multipath" "storage/multipath_ll.txt" multipath -ll

run_if_have "nvme" "storage/nvme_list.txt" nvme list
run_if_have "nvme" "storage/nvme_list_subsys.txt" nvme list-subsys 2>/dev/null || true

# Optional: SMART / NVMe smart logs (root usually required)
if [[ "$INCLUDE_SMART" -eq 1 ]]; then
  if have smartctl; then
    run_cmd "storage/smartctl_version.txt" smartctl --version
    disks=()
    if have lsblk; then
      while IFS= read -r line; do
        name="$(awk '{print $1}' <<<"$line")"
        disks+=("/dev/$name")
      done < <(lsblk -dn -o NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1}')
    fi

    mkdir -p "$OUTDIR/storage/smartctl"
    echo "storage/smartctl/" >>"$MANIFEST"

    for dev in "${disks[@]:-}"; do
      bn="$(sanitize "$(basename "$dev")")"
      if [[ ${EUID:-99999} -eq 0 ]]; then
        run_cmd_to "$TIMEOUT_SMART" "storage/smartctl/smartctl_${bn}.txt" smartctl -a "$dev"
      elif [[ ${#SUDO[@]} -gt 0 ]]; then
        run_cmd_to "$TIMEOUT_SMART" "storage/smartctl/smartctl_${bn}.txt" "${SUDO[@]}" smartctl -a "$dev"
      else
        echo "storage/smartctl/smartctl_${bn}.txt (needs root): smartctl -a $dev" >>"$SKIPPED"
      fi
    done
  else
    echo "storage/smartctl (missing smartctl)" >>"$SKIPPED"
  fi

  if have nvme; then
    mkdir -p "$OUTDIR/storage/nvme_smart"
    echo "storage/nvme_smart/" >>"$MANIFEST"
    for n in /dev/nvme[0-9]; do
      [[ -e "$n" ]] || continue
      bn="$(sanitize "$(basename "$n")")"
      if [[ ${EUID:-99999} -eq 0 ]]; then
        run_cmd_to "$TIMEOUT_SMART" "storage/nvme_smart/nvme_smart_${bn}.txt" nvme smart-log "$n"
        run_cmd_to "$TIMEOUT_SMART" "storage/nvme_smart/nvme_idctrl_${bn}.txt" nvme id-ctrl "$n"
      elif [[ ${#SUDO[@]} -gt 0 ]]; then
        run_cmd_to "$TIMEOUT_SMART" "storage/nvme_smart/nvme_smart_${bn}.txt" "${SUDO[@]}" nvme smart-log "$n"
        run_cmd_to "$TIMEOUT_SMART" "storage/nvme_smart/nvme_idctrl_${bn}.txt" "${SUDO[@]}" nvme id-ctrl "$n"
      else
        echo "storage/nvme_smart (needs root): nvme smart-log $n" >>"$SKIPPED"
      fi
    done
  fi
fi

# --- NETWORK / NICs ---
run_if_have "ip" "net/ip_addr.txt" ip addr show
run_if_have "ip" "net/ip_link.txt" ip -d link show
run_if_have "ip" "net/ip_route_all.txt" ip route show table all
run_if_have "ip" "net/ip_rule.txt" ip rule show
run_if_have "ip" "net/ip_neigh.txt" ip neigh show
run_if_have "ss" "net/ss_summary.txt" ss -s
run_if_have "ss" "net/ss_listening.txt" ss -tulpn
run_cmd "net/resolv.conf.txt" bash -lc 'cat /etc/resolv.conf 2>/dev/null || true'
run_cmd "net/hosts.txt" bash -lc 'cat /etc/hosts 2>/dev/null || true'

run_if_have "nmcli" "net/nmcli_general.txt" nmcli general
run_if_have "nmcli" "net/nmcli_dev_status.txt" nmcli dev status
run_if_have "nmcli" "net/nmcli_con_show.txt" nmcli -f all con show 2>/dev/null || nmcli con show 2>/dev/null || true

# Per-interface details
if [[ -d /sys/class/net ]]; then
  mkdir -p "$OUTDIR/net/ifaces"
  echo "net/ifaces/" >>"$MANIFEST"
  for p in /sys/class/net/*; do
    [[ -e "$p" ]] || continue
    iface="$(basename "$p")"
    safe_iface="$(sanitize "$iface")"
    base="net/ifaces/${safe_iface}"
    mkdir -p "$OUTDIR/$base"

    if have ip; then
      run_cmd "${base}/ip_addr.txt" ip addr show dev "$iface"
      run_cmd "${base}/ip_link_stats.txt" ip -s link show dev "$iface"
    fi

    run_cmd "${base}/sysfs_info.txt" bash -lc "
      echo 'iface: $iface'
      echo
      for f in address operstate mtu speed duplex carrier; do
        if [[ -r /sys/class/net/$iface/\$f ]]; then
          echo \"\$f: \$(cat /sys/class/net/$iface/\$f 2>/dev/null)\"
        fi
      done
      echo
      if [[ -d /sys/class/net/$iface/statistics ]]; then
        echo '-- statistics --'
        for s in /sys/class/net/$iface/statistics/*; do
          bn=\$(basename \"\$s\")
          echo \"\$bn: \$(cat \"\$s\" 2>/dev/null)\"
        done
      fi
    "

    if have ethtool; then
      run_cmd "${base}/ethtool_basic.txt" ethtool "$iface"
      run_cmd "${base}/ethtool_driver.txt" ethtool -i "$iface"
      run_cmd "${base}/ethtool_offloads.txt" ethtool -k "$iface" 2>/dev/null || true
      run_cmd "${base}/ethtool_ring.txt" ethtool -g "$iface" 2>/dev/null || true
      run_cmd "${base}/ethtool_pause.txt" ethtool -a "$iface" 2>/dev/null || true
      run_cmd "${base}/ethtool_coalesce.txt" ethtool -c "$iface" 2>/dev/null || true
      run_cmd "${base}/ethtool_stats.txt" ethtool -S "$iface" 2>/dev/null || true
    fi

    if have udevadm; then
      run_cmd "${base}/udevadm_info.txt" udevadm info -q all -p "/sys/class/net/$iface" 2>/dev/null || true
    fi
  done
fi

# SR-IOV summary (NEW)
run_cmd "net/sriov_summary.txt" bash -lc '
  echo "SR-IOV summary (best-effort)"
  echo

  if [[ ! -d /sys/bus/pci/devices ]]; then
    echo "No /sys/bus/pci/devices found."
    exit 0
  fi

  for dev in /sys/bus/pci/devices/*; do
    [[ -d "$dev" ]] || continue
    if [[ -r "$dev/sriov_totalvfs" ]]; then
      bdf=$(basename "$dev")
      total=$(cat "$dev/sriov_totalvfs" 2>/dev/null || echo "?")
      num=$(cat "$dev/sriov_numvfs" 2>/dev/null || echo "?")
      driver="(none)"
      [[ -L "$dev/driver" ]] && driver=$(basename "$(readlink -f "$dev/driver")")

      echo "== PF $bdf =="
      echo "driver         : $driver"
      echo "sriov_totalvfs  : $total"
      echo "sriov_numvfs    : $num"

      if [[ -d "$dev/net" ]]; then
        echo -n "pf netdev(s)   : "
        ls "$dev/net" 2>/dev/null | tr "\n" " "; echo
      fi

      vfcount=0
      for vf in "$dev"/virtfn*; do
        [[ -L "$vf" ]] || continue
        vfpath=$(readlink -f "$vf" 2>/dev/null || true)
        vfbdf=$(basename "$vfpath" 2>/dev/null || echo "?")
        echo "  - VF: $vfbdf"
        if [[ -d "$vfpath/net" ]]; then
          echo -n "    netdev(s): "
          ls "$vfpath/net" 2>/dev/null | tr "\n" " "; echo
        fi
        vfcount=$((vfcount+1))
      done
      [[ $vfcount -eq 0 ]] && echo "  (no virtfn* exposed / no VFs enabled)"
      echo
    fi
  done
'

# Firewall / security (best-effort)
run_root_if_have "nft" "net/nft_ruleset.txt" nft list ruleset
run_root_if_have "iptables-save" "net/iptables_save.txt" iptables-save
run_root_if_have "ip6tables-save" "net/ip6tables_save.txt" ip6tables-save
run_if_have "ufw" "net/ufw_status.txt" ufw status verbose
run_if_have "firewall-cmd" "net/firewalld_state.txt" firewall-cmd --state
run_if_have "firewall-cmd" "net/firewalld_zones.txt" firewall-cmd --get-active-zones
run_if_have "getenforce" "security/selinux_getenforce.txt" getenforce
run_if_have "sestatus" "security/selinux_sestatus.txt" sestatus
run_if_have "aa-status" "security/apparmor_status.txt" aa-status

# --- PROCESSES / RESOURCE SNAPSHOT ---
run_if_have "ps" "sw/ps_auxfww.txt" ps auxfww
run_if_have "top" "sw/top_batch.txt" top -b -n 1
run_if_have "pstree" "sw/pstree.txt" pstree -a -p
run_if_have "lsns" "sw/lsns.txt" lsns
run_if_have "lsipc" "sw/lsipc.txt" lsipc
run_if_have "lsof" "sw/lsof_listening.txt" bash -lc 'lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null || true'

# --- PACKAGES / TOOLCHAINS ---
if have dpkg-query; then
  run_cmd "sw/packages_dpkg.txt" dpkg-query -W -f='${binary:Package}\t${Version}\n'
elif have rpm; then
  run_cmd "sw/packages_rpm.txt" rpm -qa --qf '%{NAME}\t%{VERSION}-%{RELEASE}\t%{ARCH}\n'
else
  echo "sw/packages (no dpkg-query or rpm found)" >>"$SKIPPED"
fi

run_if_have "gcc" "sw/gcc_version.txt" gcc --version
run_if_have "clang" "sw/clang_version.txt" clang --version
run_if_have "python3" "sw/python3_version.txt" python3 --version
run_if_have "java" "sw/java_version.txt" java -version

# --- JOURNAL (optional) ---
if [[ "$INCLUDE_JOURNAL" -eq 1 ]] && have journalctl; then
  if [[ "$JOURNAL_LINES" -eq 0 ]]; then
    run_root_cmd "logs/journalctl_boot_full.txt" journalctl -b --no-pager
  else
    run_root_cmd "logs/journalctl_boot_tail.txt" journalctl -b --no-pager -n "$JOURNAL_LINES"
  fi
fi

# --- Final: permissions + optional tar ---
chmod -R go-rwx "$OUTDIR" 2>/dev/null || true

if [[ "$DO_TAR" -eq 1 ]]; then
  TARFILE="${OUTDIR}.tar.gz"
  tar -czf "$TARFILE" "$OUTDIR"
  echo "Created: $TARFILE" | tee -a "$README" >/dev/null
fi

echo "Done."
echo "Output directory: $OUTDIR"
[[ "$DO_TAR" -eq 1 ]] && echo "Archive: ${OUTDIR}.tar.gz"
echo "Skipped/failed items: $SKIPPED"

