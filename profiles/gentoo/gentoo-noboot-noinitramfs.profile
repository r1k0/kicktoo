#############################################################################
# Gentoo no-boot-partition, no-initramfs profile
#
# Swap + root partitions, no /boot partition and no initramfs: grub loads
# the kernel directly from the root partition. Note that this does not
# work together with LUKS-encrypted root (no initramfs to unlock it).
#############################################################################

part sda 1 82 2048M
part sda 2 83 +

format /dev/sda1 swap
format /dev/sda2 ext4

mountfs /dev/sda1 swap
mountfs /dev/sda2 ext4 / noatime

# retrieve latest autobuild stage version for stage_uri
[ "${arch}" == "x86" ]   && stage_latest "$(uname -m)"
[ "${arch}" == "amd64" ] && stage_latest amd64
tree_type   snapshot    https://distfiles.gentoo.org/snapshots/portage-latest.tar.bz2

#cat /proc/config.gz | gzip -d > /dotconfig
#kernel_config_file      /dotconfig
kernel_sources          gentoo-sources
# NOTE no initramfs_builder call on purpose: build_initramfs is skipped
# and grub boots the kernel directly from the root partition
genkernel_kernel_opts    --loglevel=5

grub_install /dev/sda

timezone                UTC
rootpw                  a
bootloader              grub
keymap                  us # be-latin1 fr
hostname                gentoo
extra_packages          net-misc/dhcpcd # syslog-ng vim openssh

#rcadd                  sshd       default
#rcadd                  syslog-ng  default

pre_install_kernel_builder() {
    # NOTE distfiles.gentoo.org is overloaded
    spawn_chroot "echo GENTOO_MIRRORS=\"https://distfiles.gentoo.org\" >> /etc/portage/make.conf"
}