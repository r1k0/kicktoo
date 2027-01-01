#!/usr/bin/env bash
# Kicktoo test suite: syntax checks, unit tests and CLI smoke tests.
# Run from anywhere: bash tests/run-tests.sh

set -u

cd "$(dirname "$0")/.." || exit 1

pass=0
fail=0

ok() {
    pass=$((pass + 1))
    echo "ok   - $1"
}

not_ok() {
    fail=$((fail + 1))
    echo "FAIL - $1"
}

assert_eq() {
    local desc=$1 expected=$2 actual=$3
    if [ "${expected}" == "${actual}" ]; then
        ok "${desc}"
    else
        not_ok "${desc} (expected '${expected}', got '${actual}')"
    fi
}

assert_grep() {
    local desc=$1 pattern=$2 input=$3
    if grep -qE -e "${pattern}" <<<"${input}"; then
        ok "${desc}"
    else
        not_ok "${desc} (no match for '${pattern}')"
    fi
}

echo "== syntax checks =="
for f in kicktoo modules/*.sh tests/run-tests.sh; do
    if bash -n "${f}" 2>/dev/null; then
        ok "bash -n ${f}"
    else
        not_ok "bash -n ${f}"
    fi
done
if command -v perl >/dev/null 2>&1; then
    if perl -c daemon/kicktood >/dev/null 2>&1; then
        ok "perl -c daemon/kicktood"
    else
        not_ok "perl -c daemon/kicktood"
    fi
fi

echo "== unit tests =="
debug="no"
verbose="no"
logfile=""
# shellcheck source=modules/output.sh
source modules/output.sh
# shellcheck source=modules/misc.sh
source modules/misc.sh
# shellcheck source=modules/fetcher.sh
source modules/fetcher.sh

# unit-test stubs: record commands instead of running them, and make die
# non-fatal so a failed expectation does not kill the whole test run
die() { error "$1"; return 1; }
spawn_log=$(mktemp /tmp/kicktoo-test-spawn.XXXXXX)
spawn() { echo "$1" >>"${spawn_log}"; }
spawn_chroot() { echo "$1" >>"${spawn_log}"; }
get_uuid() { echo "testuuid$1"; }

assert_eq "secs_to_minutes_to_hours 0" \
    "0s" "$(secs_to_minutes_to_hours 0)"
assert_eq "secs_to_minutes_to_hours 59" \
    "59s" "$(secs_to_minutes_to_hours 59)"
assert_eq "secs_to_minutes_to_hours 60" \
    "1m 0s" "$(secs_to_minutes_to_hours 60)"
assert_eq "secs_to_minutes_to_hours 90" \
    "1m 30s" "$(secs_to_minutes_to_hours 90)"
assert_eq "secs_to_minutes_to_hours 3599" \
    "59m 59s" "$(secs_to_minutes_to_hours 3599)"
assert_eq "secs_to_minutes_to_hours 3600" \
    "1h 0m 0s" "$(secs_to_minutes_to_hours 3600)"
assert_eq "secs_to_minutes_to_hours 3661" \
    "1h 1m 1s" "$(secs_to_minutes_to_hours 3661)"
assert_eq "secs_to_minutes_to_hours non-numeric passthrough" \
    "abc" "$(secs_to_minutes_to_hours abc)"

assert_eq "get_filename_from_uri" \
    "stage3.tar.xz" \
    "$(get_filename_from_uri "http://distfiles.example/releases/amd64/autobuilds/stage3.tar.xz")"
assert_eq "get_protocol_from_uri http" \
    "http" "$(get_protocol_from_uri "http://example.org/x")"
assert_eq "get_protocol_from_uri https" \
    "https" "$(get_protocol_from_uri "https://example.org/x")"
assert_eq "get_protocol_from_uri file" \
    "file" "$(get_protocol_from_uri "file:///tmp/x")"

# format_devnode lives in partition.sh; stub import() so the arch-specific
# module lookup at the bottom of the file becomes a no-op
import() { :; }
# shellcheck source=modules/partition.sh
source modules/partition.sh

assert_eq "format_devnode sda" "/dev/sda2" "$(format_devnode /dev/sda 2)"
assert_eq "format_devnode nvme" "/dev/nvme0n1p2" "$(format_devnode /dev/nvme0n1 2)"

mac=$(get_mac_address)
if [ -z "${mac}" ] || [[ "${mac}" =~ ^([0-9a-f]{2}:){5}[0-9a-f]{2}$ ]]; then
    ok "get_mac_address returns a MAC or is empty (${mac:-none})"
else
    not_ok "get_mac_address returned '${mac}'"
fi

# profile helper flags must match the runstep do_* variables
# shellcheck source=modules/profile.sh
source modules/profile.sh
unset do_mount_network_shares do_setup_root_password
netmount "1.2.3.4:/export" nfs /mnt/export
assert_eq "netmount sets do_mount_network_shares" \
    "yes" "${do_mount_network_shares:-}"
# shellcheck disable=SC2016
rootpw_crypt '$1$salt$hash'
assert_eq "rootpw_crypt sets do_setup_root_password" \
    "yes" "${do_setup_root_password:-}"

# mountfs normalizes fat16/fat32 to vfat (what mount and fstab know)
unset localmounts
mountfs /dev/sda1 fat32 /boot
assert_eq "mountfs normalizes fat32 to vfat" \
    "/dev/sda1:vfat:/boot:defaults" "${localmounts:-}"
unset localmounts
mountfs /dev/sda1 fat16 /boot/efi
assert_eq "mountfs normalizes fat16 to vfat" \
    "/dev/sda1:vfat:/boot/efi:defaults" "${localmounts:-}"
unset localmounts
mountfs /dev/sda3 ext4 / noatime
assert_eq "mountfs passes ext4 through" \
    "/dev/sda3:ext4:/:noatime" "${localmounts:-}"
unset localmounts

# stage_latest against the live Gentoo distfiles (skipped without network)
if command -v curl >/dev/null 2>&1 &&
    curl -fsSL --max-time 20 -o /dev/null "https://distfiles.gentoo.org/releases/amd64/autobuilds/latest-stage3.txt"; then
    distfiles_url="https://distfiles.gentoo.org"
    unset stage_uri do_fetch_stage_tarball do_unpack_stage_tarball do_prepare_chroot do_setup_fstab
    init_system="openrc"
    stage_latest amd64
    assert_eq "stage_latest amd64 sets do_fetch_stage_tarball" \
        "yes" "${do_fetch_stage_tarball:-}"
    assert_grep "stage_latest amd64 resolves a tarball URI" \
        '\.tar\.(xz|bz2|gz)$' "${stage_uri:-}"
    assert_grep "stage_latest openrc picks an OpenRC build" \
        '-openrc-' "${stage_uri:-}"

    unset stage_uri do_fetch_stage_tarball do_unpack_stage_tarball do_prepare_chroot do_setup_fstab
    init_system="systemd"
    stage_latest amd64
    assert_grep "stage_latest systemd picks a systemd build" \
        '-systemd-' "${stage_uri:-}"
    assert_grep "stage_latest systemd resolves a tarball URI" \
        '\.tar\.(xz|bz2|gz)$' "${stage_uri:-}"
else
    echo "skip - stage_latest (no network or no curl)"
fi

echo "== init system tests =="
init_system="openrc"
init systemd
assert_eq "init systemd sets init_system" "systemd" "${init_system}"
init openrc
assert_eq "init openrc sets init_system" "openrc" "${init_system}"
# die is stubbed below, so an invalid value must leave init_system untouched
init runit
assert_eq "init rejects unknown init system" "openrc" "${init_system}"

# shellcheck source=modules/runsteps.sh
source modules/runsteps.sh

run_init_system_tests() {
    local test_chroot
    test_chroot=$(mktemp -d /tmp/kicktoo-test-chroot.XXXXXX)
    mkdir -p "${test_chroot}"/etc "${test_chroot}"/etc/conf.d

    # setup_host: systemd writes /etc/hostname, openrc keeps conf.d/hostname
    chroot_dir="${test_chroot}"
    do_setup_host=yes
    hostname="testhost"
    init_system="systemd"
    setup_host
    assert_eq "setup_host systemd writes /etc/hostname" \
        "testhost" "$(cat "${test_chroot}"/etc/hostname)"
    : >"${spawn_log}"
    init_system="openrc"
    touch "${test_chroot}"/etc/conf.d/hostname
    setup_host
    assert_grep "setup_host openrc adjusts conf.d/hostname" \
        "conf.d/hostname" "$(cat "${spawn_log}")"

    # setup_keymap: systemd writes /etc/vconsole.conf
    do_setup_keymap=yes
    keymap="de"
    init_system="systemd"
    setup_keymap
    assert_eq "setup_keymap systemd writes /etc/vconsole.conf" \
        "KEYMAP=de" "$(cat "${test_chroot}"/etc/vconsole.conf)"

    # setup_timezone: systemd skips conf.d/hwclock, both write /etc/timezone
    do_setup_timezone=yes
    timezone="Europe/Amsterdam"
    : >"${spawn_log}"
    init_system="systemd"
    setup_timezone
    assert_grep "setup_timezone systemd writes /etc/timezone" \
        "etc/timezone" "$(cat "${spawn_log}")"
    assert_eq "setup_timezone systemd skips conf.d/hwclock" \
        "0" "$(grep -c 'conf.d/hwclock' "${spawn_log}")"
    : >"${spawn_log}"
    init_system="openrc"
    setup_timezone
    assert_grep "setup_timezone openrc adjusts conf.d/hwclock" \
        "conf.d/hwclock" "$(cat "${spawn_log}")"

    # add_and_remove_services: systemctl vs rc-update
    do_add_and_remove_services=yes
    services_add="sshd|default cronie|default"
    services_del="sshd|boot"
    : >"${spawn_log}"
    init_system="systemd"
    add_and_remove_services
    assert_grep "add_and_remove_services systemd enables sshd" \
        "systemctl enable sshd" "$(cat "${spawn_log}")"
    assert_grep "add_and_remove_services systemd enables cronie" \
        "systemctl enable cronie" "$(cat "${spawn_log}")"
    assert_grep "add_and_remove_services systemd disables sshd" \
        "systemctl disable sshd" "$(cat "${spawn_log}")"
    : >"${spawn_log}"
    init_system="openrc"
    add_and_remove_services
    assert_grep "add_and_remove_services openrc uses rc-update" \
        "rc-update add sshd default" "$(cat "${spawn_log}")"

    # setup_network_post: systemd-networkd .network files + enable
    do_setup_network_post=yes
    net_devices="eth0|dhcp enp1s0|192.168.1.10/24|192.168.1.1"
    init_system="systemd"
    setup_network_post
    assert_grep "setup_network_post systemd writes dhcp network file" \
        "DHCP=yes" "$(cat "${test_chroot}"/etc/systemd/network/20-eth0.network)"
    assert_grep "setup_network_post systemd writes static address" \
        "Address=192.168.1.10/24" "$(cat "${test_chroot}"/etc/systemd/network/20-enp1s0.network)"
    assert_grep "setup_network_post systemd writes gateway" \
        "Gateway=192.168.1.1" "$(cat "${test_chroot}"/etc/systemd/network/20-enp1s0.network)"
    assert_grep "setup_network_post systemd enables systemd-networkd" \
        "systemctl enable systemd-networkd.service" "$(cat "${spawn_log}")"

    # create_dmcrypt: systemd writes /etc/crypttab, openrc conf.d/dmcrypt
    do_create_dmcrypt=yes
    luks="/dev/sda3:root:aes:xts-plain64:sha512 /dev/sda2:swap:aes:xts-plain64:sha512"
    init_system="systemd"
    create_dmcrypt
    assert_grep "create_dmcrypt systemd writes crypttab root" \
        "root UUID=testuuid/dev/sda3" "$(cat "${test_chroot}"/etc/crypttab)"
    assert_grep "create_dmcrypt systemd writes crypttab swap" \
        "swap UUID=testuuid/dev/sda2 /dev/urandom swap" "$(cat "${test_chroot}"/etc/crypttab)"
    init_system="openrc"
    create_dmcrypt
    assert_grep "create_dmcrypt openrc writes conf.d/dmcrypt" \
        "source=/dev/sda2" "$(cat "${test_chroot}"/etc/conf.d/dmcrypt)"

    # prepare_chroot: machine-id only for systemd
    do_prepare_chroot=yes
    : >"${spawn_log}"
    init_system="systemd"
    prepare_chroot
    assert_grep "prepare_chroot systemd sets machine-id" \
        "systemd-machine-id-setup" "$(cat "${spawn_log}")"
    : >"${spawn_log}"
    init_system="openrc"
    prepare_chroot
    assert_eq "prepare_chroot openrc skips machine-id" \
        "0" "$(grep -c 'machine-id' "${spawn_log}")"

    rm -rf "${test_chroot}"
}
run_init_system_tests
rm -f "${spawn_log}"

echo "== bootloader tests =="
# shellcheck source=modules/bootloader.sh
source modules/bootloader.sh

assert_eq "devnode sda3 splits" "/dev/sda|3" "$(get_device_and_partition_from_devnode /dev/sda3)"
assert_eq "devnode sda10 splits" "/dev/sda|10" "$(get_device_and_partition_from_devnode /dev/sda10)"
assert_eq "devnode nvme0n1p3 splits" "/dev/nvme0n1|3" "$(get_device_and_partition_from_devnode /dev/nvme0n1p3)"
assert_eq "devnode nvme0n1p10 splits" "/dev/nvme0n1|10" "$(get_device_and_partition_from_devnode /dev/nvme0n1p10)"
assert_eq "devnode md0p1 splits" "/dev/md0|1" "$(get_device_and_partition_from_devnode /dev/md0p1)"
assert_eq "devnode md0 whole" "/dev/md0|" "$(get_device_and_partition_from_devnode /dev/md0)"
assert_eq "devnode sda whole" "/dev/sda|" "$(get_device_and_partition_from_devnode /dev/sda)"
assert_eq "devnode mapper whole" "/dev/mapper/root|" "$(get_device_and_partition_from_devnode /dev/mapper/root)"

# get_kernel_and_initrd must find the initrd in the chroot's /boot
kt_chroot=$(mktemp -d /tmp/kicktoo-test-boot.XXXXXX)
mkdir -p "${kt_chroot}"/boot
touch "${kt_chroot}"/boot/vmlinuz-6.6.6-gentoo "${kt_chroot}"/boot/initramfs-6.6.6-gentoo.img
chroot_dir="${kt_chroot}"
assert_eq "get_kernel_and_initrd pairs kernel+initrd" \
    "vmlinuz-6.6.6-gentoo|initramfs-6.6.6-gentoo.img" "$(get_kernel_and_initrd)"

# luks_on_lvm drives the adaptive LVM/LUKS ordering
unset luks
luks_on_lvm
assert_eq "luks_on_lvm false without luks" "1" "$?"
luks="/dev/sda3:root:aes:xts-plain64:sha512"
luks_on_lvm
assert_eq "luks_on_lvm false on plain devices" "1" "$?"
luks="/dev/mapper/root:root:aes:xts-plain64:sha512"
luks_on_lvm
assert_eq "luks_on_lvm true on mapper devices" "0" "$?"
unset luks

# configure_bootloader_limine / configure_bootloader_syslinux against a
# fake chroot; mount is stubbed so check_chroot_fstab stays quiet
mount() { return 0; }
mkdir -p "${kt_chroot}"/etc "${kt_chroot}"/usr/share/limine "${kt_chroot}"/usr/share/syslinux
touch "${kt_chroot}"/usr/share/limine/BOOTX64.EFI "${kt_chroot}"/usr/share/limine/limine-bios.sys
touch "${kt_chroot}"/usr/share/syslinux/mbr.bin "${kt_chroot}"/usr/share/syslinux/gptmbr.bin
echo "/dev/sda1 /boot ext4 defaults 1 2" >"${kt_chroot}"/etc/fstab
chroot_dir="${kt_chroot}"
hostname="testhost"
localmounts="/dev/sda1:ext4:/boot:defaults /dev/sda3:ext4:/:defaults"

: >"${spawn_log}"
limine_uefi="yes"
configure_bootloader_limine
assert_grep "limine uefi copies the EFI app" "BOOTX64.EFI" "$(cat "${spawn_log}")"
assert_grep "limine uefi writes limine.conf kernel_path" \
    "kernel_path: boot\(\):/vmlinuz-6.6.6-gentoo" "$(cat "${kt_chroot}"/boot/limine.conf)"
assert_grep "limine uefi writes cmdline" \
    "cmdline: root=/dev/sda3 rw" "$(cat "${kt_chroot}"/boot/limine.conf)"

: >"${spawn_log}"
limine_uefi="no"
configure_bootloader_limine
assert_grep "limine bios copies limine-bios.sys" "limine-bios.sys" "$(cat "${spawn_log}")"
assert_grep "limine bios installs the MBR" "limine bios-install /dev/sda" "$(cat "${spawn_log}")"

localmounts="/dev/sda1:fat32:/boot:defaults /dev/sda3:ext4:/:defaults"
: >"${spawn_log}"
configure_bootloader_syslinux
assert_grep "syslinux installs mbr.bin" "mbr.bin" "$(cat "${spawn_log}")"
assert_grep "syslinux installs syslinux on fat boot" "syslinux --install /dev/sda1" "$(cat "${spawn_log}")"
assert_grep "syslinux writes syslinux.cfg" "LINUX /vmlinuz-6.6.6-gentoo" "$(cat "${kt_chroot}"/boot/syslinux.cfg)"

localmounts="/dev/sda1:ext4:/boot:defaults /dev/sda3:ext4:/:defaults"
: >"${spawn_log}"
configure_bootloader_syslinux
assert_grep "syslinux installs extlinux on ext boot" "extlinux --install /dev/sda1" "$(cat "${spawn_log}")"
assert_grep "syslinux writes extlinux.conf" "LINUX /vmlinuz-6.6.6-gentoo" "$(cat "${kt_chroot}"/boot/extlinux.conf)"

rm -rf "${kt_chroot}"

echo "== runstep simulation (no root needed) =="
# NOTE kicktoo itself does not run under 'set -u'; the runstep functions
# rely on optional variables (swapoffs, skip_*, ...) being unset, so
# relax it for this section
set +u
# shellcheck source=modules/defaults
source modules/defaults
# shellcheck source=modules/server.sh
source modules/server.sh
# shellcheck source=modules/stepcontrol.sh
source modules/stepcontrol.sh
autoresume="no"
server=""
chroot_dir="/tmp/kt-sim-chroot"
mkdir -p "${chroot_dir}"

# extract the runstep list from the kicktoo script itself
kicktoo_steps=$(awk '/^runstep /{print $2}' kicktoo)
[ -n "${kicktoo_steps}" ] && ok "extracted $(echo "${kicktoo_steps}" | wc -w) runsteps from kicktoo" || not_ok "extracted runsteps from kicktoo"

run_sim_profile() {
    local profile=$1 autoresume_mode=$2 rc=0 step
    source "${profile}"
    autoresume="${autoresume_mode}"
    for step in ${kicktoo_steps}; do
        runstep "${step}" "simulated step" >/dev/null 2>&1 || rc=1
    done
    echo "${rc}"
}

assert_eq "empty profile exits 0" "0" "$(run_sim_profile profiles/test/test_empty.profile no)"
assert_eq "skipfunc profile exits 0" "0" "$(run_sim_profile profiles/test/test_skipfunc.profile no)"

# -n/--noautoresume must run the steps (not just print 'resumed')
kicktoo_test_step() { echo ran >>"${spawn_log}"; }
do_kicktoo_test_step=yes
: >"${spawn_log}"
autoresume="no"
runstep kicktoo_test_step "simulated step" >/dev/null 2>&1
assert_eq "runstep runs steps with autoresume off" "ran" "$(cat "${spawn_log}")"
unset do_kicktoo_test_step kicktoo_test_step

echo "== CLI smoke tests =="
tmp_profile=$(mktemp /tmp/kicktoo-test-profile.XXXXXX)
cat >"${tmp_profile}" <<'EOF'
chroot_dir /mnt/test
timezone Europe/Amsterdam
keymap us
EOF

help_out=$(./kicktoo --help 2>&1)
help_rc=$?
assert_eq "--help exits 0" "0" "${help_rc}"
assert_grep "--help prints usage" "Usage:" "${help_out}"

version_out=$(./kicktoo --version 2>&1)
version_rc=$?
assert_eq "--version exits 0" "0" "${version_rc}"
assert_grep "--version prints version" "Kicktoo version" "${version_out}"

dump_out=$(./kicktoo --dump --profile "${tmp_profile}" 2>/dev/null)
dump_rc=$?
assert_eq "--dump exits 0" "0" "${dump_rc}"
assert_grep "--dump prints variables" "# === START VARIABLES ===" "${dump_out}"
assert_grep "--dump terminates variables" "# === END VARIABLES ===" "${dump_out}"
assert_grep "--dump includes profile vars" "Europe/Amsterdam" "${dump_out}"

export_file=$(mktemp /tmp/kicktoo-test-export.XXXXXX)
./kicktoo --export "${export_file}" --profile "${tmp_profile}" >/dev/null 2>&1
export_rc=$?
assert_eq "--export exits 0" "0" "${export_rc}"
assert_grep "--export writes config file" "# === END VARIABLES ===" "$(cat "${export_file}")"
assert_grep "--export includes profile vars" "Europe/Amsterdam" "$(cat "${export_file}")"

# --dialog generates a working profile from piped answers
printf 'sda\n100M\n2048M\next4\nsystemd\nmyhost\nde\nEurope/Amsterdam\nsecret\nlimine\ngentoo-sources\n' |
    ./kicktoo --dialog >/dev/null 2>&1
dialog_rc=$?
assert_eq "--dialog exits 0" "0" "${dialog_rc}"
assert_grep "--dialog writes init system" "init systemd" "$(cat /tmp/kicktoo-dialog.profile)"
# NOTE that test answers 'limine' for the bootloader, so the boot
# partition uses the ESP type and vfat filesystem
assert_grep "--dialog writes partitions" "part sda 1 ef 100M" "$(cat /tmp/kicktoo-dialog.profile)"
assert_grep "--dialog writes bootloader" "bootloader              limine" "$(cat /tmp/kicktoo-dialog.profile)"
assert_grep "--dialog writes hostname" "hostname                myhost" "$(cat /tmp/kicktoo-dialog.profile)"

# --dialog with empty stdin falls back to all defaults
printf '\n\n\n\n\n\n\n\n\n\n\n' | ./kicktoo --dialog >/dev/null 2>&1
assert_grep "--dialog defaults: disk" "part sda 1 83 100M" "$(cat /tmp/kicktoo-dialog.profile)"
assert_grep "--dialog defaults: bootloader" "bootloader              grub" "$(cat /tmp/kicktoo-dialog.profile)"

# --dialog picks a vfat boot partition for limine (it needs vfat)
printf 'sda\n512M\n2048M\next4\nsystemd\nmyhost\nus\nUTC\nsecret\nlimine\ngentoo-sources\n' |
    ./kicktoo --dialog >/dev/null 2>&1
assert_grep "--dialog limine: ESP type" "part sda 1 ef 512M" "$(cat /tmp/kicktoo-dialog.profile)"
assert_grep "--dialog limine: vfat boot format" "format /dev/sda1 vfat" "$(cat /tmp/kicktoo-dialog.profile)"
assert_grep "--dialog limine: vfat boot mount" "mountfs /dev/sda1 vfat /boot" "$(cat /tmp/kicktoo-dialog.profile)"
rm -f /tmp/kicktoo-dialog.profile

# the limine profile parses and resolves a stage3 (needs network)
if command -v curl >/dev/null 2>&1 &&
    curl -fsSL --max-time 20 -o /dev/null "https://distfiles.gentoo.org/releases/amd64/autobuilds/latest-stage3.txt"; then
    limine_dump=$(./kicktoo --dump --profile profiles/gentoo/gentoo-limine.profile 2>/dev/null)
    assert_grep "limine profile: bootloader" "bootloader=limine" "${limine_dump}"
    assert_grep "limine profile: stage3 resolved" \
        "stage_uri=https://distfiles.gentoo.org/releases/amd64/autobuilds/.+\.tar\.(xz|bz2|gz)" "${limine_dump}"
    assert_grep "limine profile: vfat boot mount" "/dev/sda1:vfat:/boot" "${limine_dump}"

    limine_kbin_dump=$(./kicktoo --dump --profile profiles/gentoo/gentoo-limine-kbin.profile 2>/dev/null)
    assert_grep "limine-kbin profile: bootloader" "bootloader=limine" "${limine_kbin_dump}"
    assert_grep "limine-kbin profile: prebuilt kernel" "kernel_sources=gentoo-kernel-bin" "${limine_kbin_dump}"
    assert_grep "limine-kbin profile: vfat boot mount" "/dev/sda1:vfat:/boot" "${limine_kbin_dump}"
fi

rm -f "${tmp_profile}" "${export_file}"

echo
echo "passed: ${pass}, failed: ${fail}"
[ "${fail}" -eq 0 ] || exit 1
exit 0