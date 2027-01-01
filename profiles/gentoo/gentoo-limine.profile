#############################################################################
# Gentoo limine profile
#
# Simple layout for limine (see the Gentoo wiki Limine page): a vfat boot
# partition -- the ESP on UEFI systems, where limine reads its own files,
# the config and the kernel from -- and an ext4 root. The same layout also
# works for BIOS boots: limine-bios.sys lives on the vfat partition and
# 'limine bios-install' writes the MBR.
#
# NOTE sys-boot/limine may still be unmasked (~arch keyword); if emerging
# it fails, add 'sys-boot/limine ~amd64' to /etc/portage/package.accept_keywords
#############################################################################

part sda 1 ef 512M     # vfat boot partition / ESP (ef = EFI FAT12/16/32)
part sda 2 82 2048M    # swap
part sda 3 83 +        # root

format /dev/sda1 fat32
format /dev/sda2 swap
format /dev/sda3 ext4

# NOTE the mount type is vfat (that is what mount/fstab understand);
# kicktoo normalizes fat16/fat32 to vfat here anyway
mountfs /dev/sda1 vfat /boot
mountfs /dev/sda2 swap
mountfs /dev/sda3 ext4 / noatime

# retrieve latest autobuild stage version for stage_uri
[ "${arch}" == "x86" ]   && stage_latest "$(uname -m)"
[ "${arch}" == "amd64" ] && stage_latest amd64
tree_type   snapshot    https://distfiles.gentoo.org/snapshots/portage-latest.tar.bz2

kernel_sources          gentoo-sources
initramfs_builder
genkernel_kernel_opts    --loglevel=5
genkernel_initramfs_opts --loglevel=5

# NOTE limine needs no grub_install: configure_bootloader_limine copies
# the boot files and writes /boot/limine.conf
bootloader              limine

timezone                UTC
rootpw                  a
keymap                  us # be-latin1 fr
hostname                gentoo
extra_packages          net-misc/dhcpcd # vim openssh

#rcadd                  sshd       default