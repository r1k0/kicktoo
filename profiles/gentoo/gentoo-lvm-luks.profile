#############################################################################
# Gentoo (amd64) with LVM and LUKS - the reverse stacking of
# gentoo-luks-lvm.profile. The volume group sits on a plain partition and
# selected logical volumes are LUKS-encrypted (root and home here; var, tmp
# and swap stay plain). Use this layout when only some filesystems should be
# encrypted, or when each encrypted volume needs its own LUKS container.
#
# NOTE the encrypted LVs are referenced through their /dev/mapper/<vg>-<lv>
# path on purpose: luks_on_lvm() in runsteps.sh detects mapper devices and
# makes the engine run setup_lvm BEFORE setup_luks, so the logical volumes
# exist by the time they are encrypted. A plain /dev/vg/<lv> reference would
# be missed and the engine would try to encrypt the LVs before they exist.
#############################################################################

part sda 1 83 100M
part sda 2 8e +      # linux lvm type

lvm_volgroup vg /dev/sda2

lvm_logvol vg 20G   root
lvm_logvol vg 10G   home
lvm_logvol vg 10G   var
lvm_logvol vg 2G    tmp
lvm_logvol vg 2G    swap

# LUKS inside LVM: encrypt the selected logical volumes (mapper paths)
luks bootpw            a
luks /dev/mapper/vg-root root aes cbc-plain sha256
luks /dev/mapper/vg-home home aes cbc-plain sha256

format /dev/sda1         ext2
format /dev/mapper/root  ext4
format /dev/mapper/home  ext4
format /dev/vg/var       ext4
format /dev/vg/tmp       ext4
format /dev/vg/swap      swap

mountfs /dev/sda1         ext2 /boot
mountfs /dev/mapper/root  ext4 /      noatime
mountfs /dev/mapper/home  ext4 /home  noatime
mountfs /dev/vg/var       ext4 /var   noatime
mountfs /dev/vg/tmp       ext4 /tmp   noatime
mountfs /dev/vg/swap      swap

# retrieve latest autobuild stage version for stage_uri
[ "${arch}" == "x86" ]   && stage_latest "$(uname -m)"
[ "${arch}" == "amd64" ] && stage_latest amd64
tree_type   snapshot     http://gentoo.mirrors.ovh.net/gentoo-distfiles/snapshots/portage-latest.tar.bz2

kernel_sources           gentoo-sources
initramfs_builder        genkernel
genkernel_kernel_opts    --loglevel=5
genkernel_initramfs_opts --loglevel=5 --lvm --luks

grub_install             /dev/sda

timezone                 UTC
rootpw                   a
bootloader               grub
bootloader_kernel_args   dolvm crypt_root=/dev/mapper/vg-root
keymap                   us # fr be-latin1
hostname                 lvm-luks
extra_packages           lvm2 cryptsetup net-misc/dhcpcd gentoo-sources genkernel # vim openssh vixie-cron syslog-ng

rcadd                    lvm            default
rcadd                    lvm-monitoring default
rcadd                    dmcrypt        default

pre_build_kernel() {
    # NOTE we need lvm2 and cryptsetup *before* the kernel
    spawn_chroot "emerge lvm2 --autounmask-write" || die "could not autounmask lvm2"
    spawn_chroot "etc-update --automode -5" || die "could not etc-update --automode -5"
    spawn_chroot "emerge lvm2 -q" || die "could not emerge lvm2"
    spawn_chroot "emerge cryptsetup --autounmask-write" || die "could not autounmask cryptsetup"
    spawn_chroot "etc-update --automode -5" || die "could not etc-update --automode -5"
    spawn_chroot "emerge cryptsetup -q" || die "could not emerge cryptsetup"
}
