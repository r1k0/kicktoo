#############################################################################
# Gentoo systemd profile
#
# Follows the systemd installation path of the Gentoo handbook:
# https://wiki.gentoo.org/wiki/Handbook:AMD64
#
# 'init systemd' makes kicktoo:
#   - pick a systemd stage3 variant (stage_latest)
#   - enable/disable services with systemctl instead of rc-update
#   - configure systemd-networkd (.network files) instead of conf.d/net
#   - write /etc/hostname and /etc/vconsole.conf instead of conf.d/*
#   - set up a systemd machine-id during prepare_chroot
#   - write /etc/crypttab instead of conf.d/dmcrypt for LUKS
#############################################################################

# use systemd as init system of the installed system
init systemd

part sda 1 83 100M
part sda 2 82 2048M
part sda 3 83 +

format /dev/sda1 ext2
format /dev/sda2 swap
format /dev/sda3 ext4

mountfs /dev/sda1 ext2 /boot
mountfs /dev/sda2 swap
mountfs /dev/sda3 ext4 / noatime

# retrieve latest autobuild stage version for stage_uri
# (systemd variant is picked automatically because of 'init systemd' above)
[ "${arch}" == "x86" ]   && stage_latest "$(uname -m)"
[ "${arch}" == "amd64" ] && stage_latest amd64
tree_type   snapshot    https://distfiles.gentoo.org/snapshots/portage-latest.tar.bz2

# get kernel dotconfig from the official running kernel
#cat /proc/config.gz | gzip -d > /dotconfig
#kernel_config_file       /dotconfig
kernel_sources          gentoo-sources
initramfs_builder genkernel
genkernel_kernel_opts    --loglevel=5
genkernel_initramfs_opts --loglevel=5

grub_install /dev/sda

timezone                UTC
rootpw                  a
bootloader              grub
keymap                  us # be-latin1 fr
hostname                gentoo
extra_packages          net-misc/dhcpcd # vim openssh

# post-install networking with systemd-networkd (uncomment one):
# net eth0 dhcp
# net eth0 192.168.1.10/24 192.168.1.1

# systemd services; runlevels are ignored, this becomes
# 'systemctl enable <service>' (uncomment to activate):
#rcadd                  sshd            default
#rcadd                  cronie          default
#rcadd                  systemd-networkd default

pre_install_kernel_builder() {
    # NOTE distfiles.gentoo.org is overloaded
    spawn_chroot "echo GENTOO_MIRRORS=\"https://distfiles.gentoo.org\" >> /etc/portage/make.conf"
}