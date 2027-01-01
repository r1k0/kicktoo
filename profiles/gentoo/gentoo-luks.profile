part sda 1 83 100M  # /boot
part sda 2 82 2048M # swap
part sda 3 83 +     # /

luks bootpw    a    # CHANGE ME
luks /dev/sda2 swap aes cbc-plain sha256
luks /dev/sda3 root aes cbc-plain sha256

format /dev/sda1        ext2
format /dev/mapper/swap swap
format /dev/mapper/root ext4

mountfs /dev/sda1        ext2 /boot
mountfs /dev/mapper/swap swap
mountfs /dev/mapper/root ext4 / noatime

# retrieve latest autobuild stage version for stage_uri
[ "${arch}" == "x86" ]   && stage_latest "$(uname -m)"
[ "${arch}" == "amd64" ] && stage_latest amd64
tree_type   snapshot    http://gentoo.mirrors.ovh.net/gentoo-distfiles/snapshots/portage-latest.tar.bz2

#cat /proc/config.gz | gzip -d > /dotconfig
#kernel_config_file       /dotconfig
kernel_sources           gentoo-sources
initramfs_builder genkernel
genkernel_kernel_opts    --loglevel=5
genkernel_initramfs_opts --loglevel=5 --luks

grub_install /dev/sda

timezone                 UTC
bootloader               grub
bootloader_kernel_args   crypt_root=/dev/sda3 # should match root device in the $luks variable
rootpw                   a # CHANGE ME
keymap                   us # fr be-latin1
hostname                 gentoo-luks
extra_packages           net-misc/dhcpcd # openssh syslog-ng

rcadd                    dmcrypt default
#rcadd                    sshd default
#rcadd                    syslog-ng default

pre_install_kernel_builder() {
    # NOTE distfiles.gentoo.org is overloaded
    spawn_chroot "echo GENTOO_MIRRORS=\"http://gentoo.mirrors.ovh.net/gentoo-distfiles/\" >> /etc/portage/make.conf"
}

pre_build_kernel() {
    # NOTE we need cryptsetup *before* the kernel
    spawn_chroot "emerge cryptsetup --autounmask-write" || die "could not autounmask cryptsetup"
    spawn_chroot "etc-update --automode -5" || die "could not etc-update --automode -5"
    spawn_chroot "emerge cryptsetup -q" || die "could not emerge cryptsetup"
}

post_install_extra_packages() {
    # this tells where to find the swap to encrypt
    cat >> "${chroot_dir}"/etc/conf.d/dmcrypt <<EOF
swap=swap
source='/dev/sda2'
EOF
}
