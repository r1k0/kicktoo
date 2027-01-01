map_device_to_grub_device() {
    local device=$1
    if [ ! -f "${chroot_dir}/boot/grub/device.map" ]; then
        debug map_device_to_grub_device "device.map doesn't exist...creating"
        spawn_chroot "echo quit | /sbin/grub --batch --no-floppy --device-map=/boot/grub/device.map >/dev/null 2>&1" || die "Could not create grub device map"
    fi
    grep "${device}\$" "${chroot_dir}"/boot/grub/device.map | awk '{ print $1; }' | sed -e 's:[()]::g'
}

get_device_and_partition_from_devnode() {
    local devnode=$1
    local device minor

    # split boot devnodes into "device|minor":
    #   /dev/sda3, /dev/sda10   -> /dev/sda|3, /dev/sda|10
    #   /dev/nvme0n1p3, p10     -> /dev/nvme0n1|3, /dev/nvme0n1|10
    #   /dev/md0p1              -> /dev/md0|1
    #   /dev/md0, /dev/sda, /dev/nvme0n1, /dev/mapper/root -> <devnode>|
    case "${devnode}" in
    *p[0-9] | *p[0-9][0-9])
        device="${devnode%p[0-9]*}"
        minor="${devnode##*p}"
        ;;
    */sd[a-z]*[0-9] | */hd[a-z]*[0-9] | */vd[a-z]*[0-9])
        # trailing digits are the partition number (any amount of them)
        minor="${devnode##*[!0-9]}"
        device="${devnode:0:${#devnode}-${#minor}}"
        ;;
    *)
        device="${devnode}"
        minor=""
        ;;
    esac

    debug get_device_and_partition_from_devnode "${devnode} -> ${device}|${minor}"
    echo "${device}|${minor}"
}

get_kernel_and_initrd() {
    local kernels=() initrd="" kpreffixes rpreffixes kversion suffixes
    kpreffixes=("vmlinuz" "kernel-genkernel" "kernel" "vmlinux")
    rpreffixes=("initramfs" "initrd")
    suffixes=(".img" ".cpio" ".gz" ".bz2" ".lzma" ".xz" ".lzo" ".lz4")
    for kpreffix in "${kpreffixes[@]}"; do
        if find "${chroot_dir}"/boot/"${kpreffix}"-* >/dev/null 2>&1; then
            for kernel in "${chroot_dir}"/boot/"${kpreffix}"-*; do
                basekernel=$(basename "${kernel}")
                kversion=$(echo "${basekernel}" | sed -e "s/^${kpreffix}-//" -e "s/.old//")
                for suffix in "${suffixes[@]}"; do
                    kversion="${kversion/${suffix}/}"
                done
                found=0
                for rpreffix in "${rpreffixes[@]}"; do
                    # NOTE the initrd lives in the chroot's /boot (e.g. written
                    # there by genkernel), not in the livecd's /boot
                    if find "${chroot_dir}"/boot/"${rpreffix}-${kversion}"* >/dev/null 2>&1; then
                        for initramfs in "${chroot_dir}"/boot/"${rpreffix}-${kversion}"*; do
                            baseinitrd=$(basename "${initramfs}")
                            iversion=$(echo "${baseinitrd}" | sed -e "s/^${rpreffix}-//" -e "s/.old//")
                            for suffix in "${suffixes[@]}"; do
                                iversion="${iversion/${suffix}/}"
                            done
                            if [[ x$initrd = x"" ]]; then
                                if [[ "${basekernel}" = *?old ]] && [[ "${baseinitrd}" != *?old ]]; then
                                    continue
                                fi
                                found=1
                                kernels+=("${basekernel}|${baseinitrd}")
                                break
                            fi
                        done
                    elif [[ $found = 0 ]]; then
                        kernels+=("${basekernel}|")
                        break
                    fi
                done
            done
        fi
    done
    echo "${kernels[@]}"
}

get_boot_and_root() {
    local devnode mountpoint root boot
    for mount in ${localmounts}; do
        devnode=$(echo "${mount}" | cut -d ':' -f1)
        mountpoint=$(echo "${mount}" | cut -d ':' -f3)
        if [ "${mountpoint}" = "/" ]; then
            root="${devnode}"
        elif [ "${mountpoint}" = "/boot" ] || [ "${mountpoint}" = "/boot/" ]; then
            boot="${devnode}"
        fi
    done
    if [ -z "${boot}" ]; then
        boot="${root}"
    fi
    echo "${boot}|${root}"
}

# Syslinux (BIOS systems): install the MBR boot sector, install SYSLINUX
# (FAT boot filesystem) or EXTLINUX (ext2/3/4) on the boot partition and
# write the config. See the Gentoo wiki Syslinux page.
configure_bootloader_syslinux() {
    debug configure_bootloader_syslinux "configuring syslinux"

    check_chroot_fstab /boot && spawn_chroot "[ -z \"\$(mount | grep /boot)\" ] && mount /boot"

    local boot_root boot boot_device boot_minor root boot_fs config
    boot_root="$(get_boot_and_root)"
    boot="$(echo "${boot_root}" | cut -d '|' -f1)"
    boot_device="$(get_device_and_partition_from_devnode "${boot}" | cut -d '|' -f1)"
    boot_minor="$(get_device_and_partition_from_devnode "${boot}" | cut -d '|' -f2)"
    root="$(echo "${boot_root}" | cut -d '|' -f2)"

    if [ -z "${boot_device}" ] || [ -z "${boot_minor}" ]; then
        die "syslinux: could not determine the boot device and partition"
    fi

    # MBR boot sector: gptmbr.bin for GPT layouts, mbr.bin for msdos
    local mbr="mbr.bin"
    if set | grep -q '^gptpartitions_' || set | grep -q '^gptspartitions_'; then
        mbr="gptmbr.bin"
    fi
    spawn "dd bs=440 conv=notrunc count=1 if=${chroot_dir}/usr/share/syslinux/${mbr} of=${boot_device}" ||
        die "Could not install ${mbr} on ${boot_device}"

    # install the bootloader on the boot partition filesystem
    boot_fs="$(echo "${localmounts:-}" | tr ' ' '\n' | grep "^${boot}:" | cut -d ':' -f2)"
    case "${boot_fs}" in
    fat16 | fat32 | vfat)
        spawn_chroot "syslinux --install ${boot}" || die "Could not install syslinux on ${boot}"
        config="/boot/syslinux.cfg"
        ;;
    *)
        # ext2/3/4 (and anything else): extlinux
        spawn_chroot "extlinux --install ${boot}" || die "Could not install extlinux on ${boot}"
        config="/boot/extlinux.conf"
        ;;
    esac

    # write the config; LINUX/INITRD paths are absolute and relative to
    # the boot filesystem root (see the Gentoo wiki Syslinux page)
    local k kernel initrd
    {
        echo "DEFAULT gentoo"
        echo "TIMEOUT 50"
        echo "PROMPT 0"
        echo ""
        for k in $(get_kernel_and_initrd); do
            kernel="$(echo "${k}" | cut -d '|' -f1)"
            initrd="$(echo "${k}" | cut -d '|' -f2)"
            echo "LABEL ${kernel}"
            echo "    LINUX /${kernel}"
            [ -n "${initrd}" ] && echo "    INITRD /${initrd}"
            echo "    APPEND root=${root} ro ${bootloader_kernel_args:-}"
            echo ""
        done
    } >"${chroot_dir}${config}"
}

local_arch=$(get_arch)
if [ -f "modules/bootloader_${local_arch}.sh" ] || [ -f "/usr/share/kicktoo/modules/bootloader_${local_arch}.sh" ]; then
    debug bootloader.sh "loading arch-specific module bootloader_${local_arch}.sh"
    import bootloader_"${local_arch}"
fi
