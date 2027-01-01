get_arch() {
    local arch=$(uname -m | sed -e 's:i[4-6]86:x86:' -e 's:x86_64:amd64:' -e 's:parisc:hppa:' -e 's:aarch64:arm64:')
    if [[ $arch == arm* ]]; then
        if grep -q vfp /proc/cpuinfo; then
            arch="${arch}_hardfp"
        fi
    fi
    echo "${arch}"
}

get_mac_address() {
    local mac=""

    # prefer "ip link" (modern); fall back to ifconfig (old livecds)
    if command -v ip >/dev/null 2>&1; then
        mac=$(ip link show | awk '/link\/ether/ { print tolower($2); exit }')
    fi
    if [ -z "${mac}" ]; then
        mac=$(ifconfig 2>/dev/null | awk '{
            for (i = 1; i < NF; i++)
                if ($i == "HWaddr" || $i == "ether") { print tolower($(i + 1)); exit }
        }')
    fi

    echo "${mac}"
}

get_uuid() {
    local device=$1
    blkid -o export "${device}" | grep '^UUID' | cut -d '=' -f2
}

check_chroot_fstab() {
    local mountpoint=$1
    # INFO make sure /boot is writeable or grub-install in configure_bootloader() will fail with
    #       grub-install failed to get canonical path /boot/grub
    if [ "$mountpoint" == '/boot' ]; then
        mount -o rw,remount "$(grep "${mountpoint}" "${chroot_dir}"/etc/fstab | awk '{ print $1; }')"
    fi
    if [ "$(grep "${mountpoint}" "${chroot_dir}"/etc/fstab | awk '{ print $2; }')" == "${mountpoint}" ]; then
        return 0
    else
        return 1
    fi
}

check_emerge_installed_pkg() {
    # NOTE shame on emerge for not having a native easy-for-scripting option to check if a pkg is installed or not
    # why on earth do we have to install yet another pkg?
    # moreover qlist does not check for reverse deps (pkgs that need install *after* said pkg)
    # so, if CTRL-C is hit when merging post pkgs, this function will NOT see it, pfff
    local pkg=$1
    local is_qlist=$(spawn_chroot "command -v qlist")
    #if [ -z "$(spawn_chroot \"command -v qlist\")" ]; then
    if [ -z "${is_qlist}" ]; then
        spawn_chroot "emerge ${emerge_global_opts} portage-utils"
    fi
    chroot "${chroot_dir}" qlist -ICe "${pkg}" >/tmp/.pkg.tmp
    isInstalled=$(cat /tmp/.pkg.tmp)
    rm -f /tmp/.pkg.tmp
    if [ "$(echo "${isInstalled}" | cut -d/ -f2)" == "$(echo "${pkg}" | cut -d/ -f2)" ]; then
        isInstalled="${pkg}"
    else
        isInstalled=""
    fi
    if [ -z ${isInstalled} ]; then
        debug check_emerge_installed_pkg "${pkg} not installed, installing now..."
        return 1
    else
        debug check_emerge_installed_pkg "${pkg} already installed, skipping"
        return 0
    fi
}

check_kernel_symlink() {
    # genkernel and kigen expect the kernel tree at /usr/src/linux.
    # kernel-2.eclass only creates that symlink in postinst when
    # K_SYMLINK>0, i.e. with USE=symlink - which is not part of the
    # default USE set - so it can be missing even when the sources
    # merged fine (and tarball-based flows never create it).
    # Verify it exists and recreate it from the real tree when missing.
    if [ -d "${chroot_dir}/usr/src/linux" ]; then
        return 0
    fi

    local ksrc
    ksrc=$(find "${chroot_dir}/usr/src" -maxdepth 1 -type d -name 'linux-*' 2>/dev/null | head -1)
    if [ -z "${ksrc}" ]; then
        return 1
    fi

    debug check_kernel_symlink "/usr/src/linux missing, symlinking to $(basename "${ksrc}")"
    spawn_chroot "ln -sfn $(basename "${ksrc}") /usr/src/linux" || return 1
    return 0
}

secs_to_minutes_to_hours() {
    local secs=$1 h m s

    if ! [[ "${secs}" =~ ^[0-9]+$ ]]; then
        echo "${secs}"
        return
    fi

    if (( secs < 60 )); then
        echo "${secs}s"
    elif (( secs < 3600 )); then
        m=$(( secs / 60 ))
        s=$(( secs % 60 ))
        echo "${m}m ${s}s"
    else
        h=$(( secs / 3600 ))
        m=$(( (secs % 3600) / 60 ))
        s=$(( secs % 60 ))
        echo "${h}h ${m}m ${s}s"
    fi
}
