chroot_dir="/mnt/chroot"

chroot_into() {
    local root

    mkdir -p "${chroot_dir}" &>/dev/null
    echo "Checking type of setup: clear, luks or lvm"
    root=$(grep ^mountfs "${profile}" | grep " / " | cut -d" " -f2)
    if is_luks "$root"; then
        echo "Found: $root->$luks_dev luks"
        chroot_luks "$luks_dev"
    elif is_lvm "$root"; then
        echo "Found: $root lvm"
        chroot_lvm "$root"
    else
        echo "Found: $root"
        chroot_clear "$root"
    fi
}

is_luks() {
    # FIXME do more regex checks on profile
    if echo "$1" | grep /dev/mapper 1>/dev/null 2>&1; then
        luks_dev=$(grep luks "${profile}" | grep "$(basename "$1")" | cut -d" " -f2)
        cryptsetup isLuks "$luks_dev"
        return 0
    fi
    return 1
}

is_lvm() {
    # FIXME do more regex checks on profile
    local lvm

    lvm=$(grep ^lvm_volgroup "${profile}")
    [ -z "$lvm" ] && return 1
    return 0
}

chroot_clear() {
    mount "$1" $chroot_dir

    mount -t proc proc ${chroot_dir}/proc &>/dev/null
    mount -o rbind /dev ${chroot_dir}/dev &>/dev/null
    mount -o bind /sys ${chroot_dir}/sys &>/dev/null

    echo "When done:"
    echo " # exit"
    echo " # kicktoo --close <profile>"
    echo "Chrooting..."

    chroot ${chroot_dir} /bin/bash
}

chroot_luks() {
    local device name

    # LUKS on top of LVM (the encrypted devices sit on /dev/mapper/*
    # volumes): activate the volume groups before unlocking them
    if grep '^luks ' "${profile}" | grep -q '/dev/mapper/'; then
        vgscan
        vgchange -a y
    fi

    # unlock every encrypted device the profile defines (answers the old
    # FIXME: this covers LUKS, and LUKS underneath LVM via the vg scan
    # above -- see also chroot_lvm)
    grep '^luks ' "${profile}" | grep -v -e bootpw -e '^luks key' |
        while read -r _ device name _; do
            cryptsetup luksOpen "${device}" "${name}" || die "failed auth"
        done

    mount /dev/mapper/root "${chroot_dir}" || die "could not mount root"

    mount -t proc proc "${chroot_dir}/proc" &>/dev/null
    mount -o rbind /dev "${chroot_dir}/dev" &>/dev/null
    mount -o bind /sys "${chroot_dir}/sys" &>/dev/null

    echo "When done:"
    echo " # exit"
    echo " # kicktoo --close <profile>"
    echo "Chrooting into LUKS env..."

    chroot "${chroot_dir}" /bin/bash
}

chroot_lvm() {
    local device name

    # LVM on top of LUKS: the volume groups sit on encrypted devices,
    # so unlock them before scanning for the volume groups
    if grep -q '^luks ' "${profile}"; then
        grep '^luks ' "${profile}" | grep -v -e bootpw -e '^luks key' |
            while read -r _ device name _; do
                cryptsetup luksOpen "${device}" "${name}" || die "failed auth"
            done
    fi

    # scan for lvm devices
    vgscan
    vgchange -a y

    mount "$1" "${chroot_dir}" || die "could not mount root"

    mount -t proc proc "${chroot_dir}/proc" &>/dev/null
    mount -o rbind /dev "${chroot_dir}/dev" &>/dev/null
    mount -o bind /sys "${chroot_dir}/sys" &>/dev/null

    echo "When done:"
    echo " # exit"
    echo " # kicktoo --close <profile>"
    echo "Chrooting into LVM env..."
    echo "Run 'mount -a' to mount LVM devices from the chroot"

    chroot "${chroot_dir}" /bin/bash
}

# NOTE the luks/lvm combinations are handled above:
#   chroot_luks: LUKS, and LUKS on top of LVM (vg scan before unlocking)
#   chroot_lvm:  LVM, and LVM on top of LUKS (unlock before vg scan)

# FIXME where is chroot_mdraid_lvm()?
