#############################################################################
# Gentoo limine kbin profile
#
# The limine profile (vfat boot partition / ESP) combined with a prebuilt
# kernel: sys-kernel/gentoo-kernel-bin installs /boot/vmlinuz-* during the
# merge and the engine skips the kernel builder when it finds one (see
# build_kernel in runsteps.sh); kicktoo then builds the initramfs with
# genkernel from the source tree the package ships.
#
# limine reads its own files, the config and the kernel from the vfat boot
# partition -- the ESP on UEFI systems (see the Gentoo wiki Limine page).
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

# prebuilt kernel: no compilation happens for the kernel itself
kernel_sources           gentoo-kernel-bin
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

pre_install_kernel_builder() {
    # NOTE distfiles.gentoo.org is overloaded
    spawn_chroot "echo GENTOO_MIRRORS=\"https://distfiles.gentoo.org\" >> /etc/portage/make.conf"
}