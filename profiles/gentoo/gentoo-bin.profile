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
[ "${arch}" == "x86" ]   && stage_latest "$(uname -m)"
[ "${arch}" == "amd64" ] && stage_latest amd64
tree_type   snapshot    http://gentoo.mirrors.ovh.net/gentoo-distfiles/snapshots/portage-latest.tar.bz2

# binaries-only install: every emerge in the engine goes through
# emerge_global_opts, so --usepkgonly makes all merges install binary
# packages from the binhost and fail when no suitable binary exists
# (nothing gets compiled locally)
emerge_global_opts="--usepkgonly --autounmask --autounmask-keep-masks --autounmask-unrestricted-atoms --autounmask-write --autounmask-continue=y"

# the binhost carries no binary package for genkernel or gentoo-kernel-bin
# (both 404 on releases/.../binpackages), so for a binaries-only install:
#  - genkernel's install is skipped (nothing is compiled)
#  - gentoo-kernel-bin is emerged from its ebuild by pre_build_kernel below:
#    the ebuild fetches a prebuilt kernel image, so nothing compiles, and
#    the engine then skips the kernel build
#  - the initramfs is built with dracut, which the binhost does carry
skip install_kernel_builder
kernel_sources          gentoo-kernel-bin
initramfs_builder       dracut
genkernel_kernel_opts    --loglevel=5
genkernel_initramfs_opts --loglevel=5

grub_install /dev/sda

timezone                UTC
rootpw                  a
bootloader              grub
keymap		us # be-latin1 fr
hostname                gentoo
extra_packages          net-misc/dhcpcd # syslog-ng vim openssh

#rcadd                   sshd       default
#rcadd                   syslog-ng  default

pre_install_kernel_builder() {
    # NOTE distfiles.gentoo.org is overloaded
    spawn_chroot "echo GENTOO_MIRRORS=\"http://gentoo.mirrors.ovh.net/gentoo-distfiles/\" >> /etc/portage/make.conf"
}

# gentoo-kernel-bin has no binary package on the binhost: emerge it here
# with --usepkg so its ebuild runs and fetches a prebuilt kernel image (no
# compilation). build_kernel then finds it installed and skips the build.
pre_build_kernel() {
    spawn_chroot "emerge --usepkg ${kernel_sources}" || die "Could not emerge ${kernel_sources}"
}

# dracut needs the kernel version: detect the installed one so the
# initramfs matches the kernel kicktoo's bootloader will pick up
pre_build_initramfs() {
    local kver
    kver=$(ls "${chroot_dir}/lib/modules" 2>/dev/null | grep -vE '^(build|modules|source)$' | head -1)
    [ -n "${kver}" ] || die "Could not determine installed kernel version for dracut"
    dracut_initramfs_opts="--kver ${kver} /boot/initramfs-${kver}.img"
}

# point portage at the Gentoo binhost (per-arch) and let it fetch and use
# binary packages by default; --usepkgonly above keeps the merges
# binaries-only. Written right after the stage3 is unpacked, before the
# first emerge of the run.
post_unpack_stage_tarball() {
    local binhost_uri
    case "${arch}" in
        amd64) binhost_uri="https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64/" ;;
        arm64) binhost_uri="https://distfiles.gentoo.org/releases/arm64/binpackages/23.0/aarch64/" ;;
        x86)   binhost_uri="https://distfiles.gentoo.org/releases/x86/binpackages/23.0/i686/" ;;
        *)     warn "no binhost known for arch '${arch}' - skipping binrepos.conf" ; return ;;
    esac

    # newer stage3 ship this already - only write it when missing
    spawn_chroot "mkdir -p /etc/portage/binrepos.conf && [ -f /etc/portage/binrepos.conf/gentoo.conf ] || printf '[gentoo]\npriority = 9999\nsync-uri = %s\nverify-signature = true\nlocation = /var/cache/binhost/gentoo\n' '${binhost_uri}' > /etc/portage/binrepos.conf/gentoo.conf"

    # FEATURES=getbinpkg: download and use binaries by default - appended as
    # a separate line that composes with whatever FEATURES make.conf already
    # sets (empty when it sets none), so existing values are preserved
    spawn_chroot "echo 'FEATURES=\"\${FEATURES} getbinpkg\"' >> /etc/portage/make.conf"
}