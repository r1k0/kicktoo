#!/usr/bin/env bash
# dialog.sh - interactive profile generation for kicktoo
#
# Asks a short series of questions and writes a working kicktoo profile,
# which can then be run with:
#   ./kicktoo --profile /tmp/kicktoo-dialog.profile
# or exported/imported like any other config:
#   ./kicktoo --export /tmp/myconf --profile /tmp/kicktoo-dialog.profile
#   ./kicktoo --import /tmp/myconf
#
# Prompts use plain 'read' so the dialog works on any livecd and can be
# scripted (answers piped through stdin, defaults on empty lines).
#
# Answering the LUKS question with yes generates an encrypted layout:
# boot stays plain, swap and root become LUKS mappers (/dev/mapper/swap,
# /dev/mapper/root) formatted and mounted through them, genkernel gets
# --luks, grub/lilo get crypt_root=<unencrypted root device>, and openrc
# gets the dmcrypt service (systemd needs nothing extra: the engine
# writes /etc/crypttab from the luks variable).
#
# Answering the LVM question with yes adds a volume group ("vg"). Root then
# needs an explicit size because the volume group takes all remaining space
# - two '+' partitions do not work with sfdisk. genkernel gets --lvm, the
# kernel gets dolvm, and openrc gets the lvm/lvm-monitoring services (with
# systemd the initramfs activates the volume group).
#
# When BOTH LUKS and LVM are chosen, a stacking-order question decides how
# they are layered:
#   lvm-in-luks (default) - the LUKS container wraps the LVM partition
#     (/dev/mapper/lvm holds the PV) like profiles/gentoo-luks-lvm.profile;
#     root stays a plain partition.
#   luks-in-lvm - the volume group sits on a plain partition and the root
#     logical volume is LUKS-encrypted, like profiles/gentoo-lvm-luks.profile;
#     the encrypted LV is referenced as /dev/mapper/vg-root so luks_on_lvm()
#     makes the engine run setup_lvm before setup_luks.
# Both get genkernel --lvm --luks, dolvm, and the lvm/lvm-monitoring/dmcrypt
# services under openrc.

ask() {
    local prompt=$1
    local def=$2
    local answer=""

    read -r -p "  ${prompt} [${def}]: " answer || true
    echo "${answer:-${def}}"
}

run_dialog() {
    local disk boot_size swap_size rootfs init hostname keymap timezone
    local root_password bootloader kernel luks_answer luks_enc lvm_answer
    local use_lvm stack_answer stack_order root_on_lvm root_part lvm_part
    local root_size

    debug dialog "starting interactive profile generation"

    disk=$(ask "Target disk (e.g. sda)" "sda")
    boot_size=$(ask "Boot partition size" "100M")
    # NOTE the default is empty on purpose: ask() falls back to the default
    # on an empty line, so a non-empty default would make "blank for no
    # swap" impossible - blank has to yield an empty swap_size
    swap_size=$(ask "Swap size (blank for no swap)" "")
    luks_answer=$(ask "Encrypt root and swap with LUKS (yes/no)" "no")
    case "$(echo "${luks_answer}" | tr 'A-Z' 'a-z')" in
    y | yes) luks_enc="yes" ;;
    *) luks_enc="no" ;;
    esac
    lvm_answer=$(ask "Use LVM (yes/no)" "no")
    case "$(echo "${lvm_answer}" | tr 'A-Z' 'a-z')" in
    y | yes) use_lvm="yes" ;;
    *) use_lvm="no" ;;
    esac
    # NOTE only meaningful when both LUKS and LVM are selected
    stack_order="lvm-in-luks"
    root_on_lvm="no"
    if [ "${luks_enc}" == "yes" ] && [ "${use_lvm}" == "yes" ]; then
        stack_answer=$(ask "Stack LVM inside LUKS or LUKS inside LVM (lvm-in-luks/luks-in-lvm)" "lvm-in-luks")
        case "$(echo "${stack_answer}" | tr 'A-Z' 'a-z' | tr -d ' -_')" in
        *luksinlvm*) stack_order="luks-in-lvm"; root_on_lvm="yes" ;;
        *) stack_order="lvm-in-luks" ;;
        esac
    fi
    # NOTE with LVM the root needs an explicit size: the volume group takes
    # all remaining space and two '+' partitions do not work with sfdisk.
    # With luks-in-lvm the size applies to the root logical volume instead.
    if [ "${use_lvm}" == "yes" ]; then
        root_size=$(ask "Root size" "20G")
    else
        root_size="+"
    fi
    rootfs=$(ask "Root filesystem (ext2/ext3/ext4/btrfs/xfs)" "ext4")
    init=$(ask "Init system (openrc/systemd)" "systemd")
    hostname=$(ask "Hostname" "gentoo")
    keymap=$(ask "Keymap" "us")
    timezone=$(ask "Timezone" "UTC")
    root_password=$(ask "Root password" "changeme")
    bootloader=$(ask "Bootloader (grub/syslinux/lilo)" "grub")
    kernel=$(ask "Kernel sources" "gentoo-sources")

    # partition numbering: with luks-in-lvm root is a logical volume and only
    # boot, swap and the LVM partition exist; otherwise root is a plain
    # partition and the LVM partition follows it
    if [ "${root_on_lvm}" == "yes" ]; then
        root_part=""
        if [ -n "${swap_size}" ]; then
            lvm_part=3
        else
            lvm_part=2
        fi
    else
        if [ -n "${swap_size}" ]; then
            root_part=3
        else
            root_part=2
        fi
        lvm_part=$((root_part + 1))
    fi

    dialog_profile="/tmp/kicktoo-dialog.profile"

    {
        echo "#############################################################################"
        echo "# profile generated by kicktoo --dialog on $(date)"
        echo "# review it, then run:  ./kicktoo --profile ${dialog_profile}"
        echo "#############################################################################"
        echo ""
        echo "init ${init}"
        echo ""
        echo "part ${disk} 1 83 ${boot_size}"
        if [ -n "${swap_size}" ]; then
            echo "part ${disk} 2 82 ${swap_size}"
        fi
        if [ "${root_on_lvm}" == "yes" ]; then
            # NOTE no root partition: root is a logical volume inside the VG
            echo "part ${disk} ${lvm_part} 8e +"
        else
            echo "part ${disk} ${root_part} 83 ${root_size}"
            if [ "${use_lvm}" == "yes" ]; then
                echo "part ${disk} ${lvm_part} 8e +"
            fi
        fi

        if [ "${luks_enc}" == "yes" ]; then
            echo ""
            echo "luks bootpw    ${root_password}    # CHANGE ME"
            if [ -n "${swap_size}" ]; then
                echo "luks /dev/${disk}2 swap aes cbc-plain sha256"
            fi
            if [ "${root_on_lvm}" == "yes" ]; then
                # NOTE LUKS sits on the root logical volume; the mapper path is
                # what makes luks_on_lvm run setup_lvm before setup_luks
                echo "luks /dev/mapper/vg-root root aes cbc-plain sha256"
            elif [ "${use_lvm}" == "yes" ]; then
                # NOTE the LUKS container wraps the LVM partition; root stays plain
                echo "luks /dev/${disk}${lvm_part} lvm aes cbc-plain sha256"
            else
                echo "luks /dev/${disk}${root_part} root aes cbc-plain sha256"
            fi
        fi

        if [ "${use_lvm}" == "yes" ]; then
            echo ""
            if [ "${root_on_lvm}" == "yes" ]; then
                # NOTE the volume group sits on the plain LVM partition
                echo "lvm_volgroup vg /dev/${disk}${lvm_part}"
                echo ""
                echo "lvm_logvol vg ${root_size} root"
                echo "lvm_logvol vg 10G   usr"
                echo "lvm_logvol vg 5G    home"
                echo "lvm_logvol vg 5G    opt"
                echo "lvm_logvol vg 10G   var"
                echo "lvm_logvol vg 2G    tmp"
            else
                if [ "${luks_enc}" == "yes" ]; then
                    echo "lvm_volgroup vg /dev/mapper/lvm"
                else
                    echo "lvm_volgroup vg /dev/${disk}${lvm_part}"
                fi
                echo ""
                echo "lvm_logvol vg 10G   usr"
                echo "lvm_logvol vg 5G    home"
                echo "lvm_logvol vg 5G    opt"
                echo "lvm_logvol vg 10G   var"
                echo "lvm_logvol vg 2G    tmp"
            fi
        fi

        echo ""
        echo "format /dev/${disk}1 ext2"
        if [ -n "${swap_size}" ]; then
            if [ "${luks_enc}" == "yes" ]; then
                echo "format /dev/mapper/swap swap"
            else
                echo "format /dev/${disk}2 swap"
            fi
        fi
        if [ "${root_on_lvm}" == "yes" ]; then
            # NOTE root is the encrypted root LV; the extras are plain LVs
            echo "format /dev/mapper/root ${rootfs}"
            echo "format /dev/vg/usr ${rootfs}"
            echo "format /dev/vg/home ${rootfs}"
            echo "format /dev/vg/opt ${rootfs}"
            echo "format /dev/vg/var ${rootfs}"
            echo "format /dev/vg/tmp ${rootfs}"
        elif [ "${use_lvm}" == "yes" ]; then
            # NOTE root stays a plain partition; the LVs hold the extras
            echo "format /dev/${disk}${root_part} ${rootfs}"
            echo "format /dev/vg/usr ${rootfs}"
            echo "format /dev/vg/home ${rootfs}"
            echo "format /dev/vg/opt ${rootfs}"
            echo "format /dev/vg/var ${rootfs}"
            echo "format /dev/vg/tmp ${rootfs}"
        else
            if [ "${luks_enc}" == "yes" ]; then
                echo "format /dev/mapper/root ${rootfs}"
            else
                echo "format /dev/${disk}${root_part} ${rootfs}"
            fi
        fi

        echo ""
        echo "mountfs /dev/${disk}1 ext2 /boot"
        if [ -n "${swap_size}" ]; then
            if [ "${luks_enc}" == "yes" ]; then
                echo "mountfs /dev/mapper/swap swap"
            else
                echo "mountfs /dev/${disk}2 swap"
            fi
        fi
        if [ "${root_on_lvm}" == "yes" ]; then
            echo "mountfs /dev/mapper/root ${rootfs} / noatime"
            echo "mountfs /dev/vg/usr ${rootfs} /usr noatime"
            echo "mountfs /dev/vg/home ${rootfs} /home noatime"
            echo "mountfs /dev/vg/opt ${rootfs} /opt noatime"
            echo "mountfs /dev/vg/var ${rootfs} /var noatime"
            echo "mountfs /dev/vg/tmp ${rootfs} /tmp noatime"
        elif [ "${use_lvm}" == "yes" ]; then
            echo "mountfs /dev/${disk}${root_part} ${rootfs} / noatime"
            echo "mountfs /dev/vg/usr ${rootfs} /usr noatime"
            echo "mountfs /dev/vg/home ${rootfs} /home noatime"
            echo "mountfs /dev/vg/opt ${rootfs} /opt noatime"
            echo "mountfs /dev/vg/var ${rootfs} /var noatime"
            echo "mountfs /dev/vg/tmp ${rootfs} /tmp noatime"
        else
            if [ "${luks_enc}" == "yes" ]; then
                echo "mountfs /dev/mapper/root ${rootfs} / noatime"
            else
                echo "mountfs /dev/${disk}${root_part} ${rootfs} / noatime"
            fi
        fi
        echo ""
        echo "# retrieve latest autobuild stage version for stage_uri"
        echo "[ \"\${arch}\" == \"x86\" ]   && stage_latest \"\$(uname -m)\""
        echo "[ \"\${arch}\" == \"amd64\" ] && stage_latest amd64"
        echo "tree_type   snapshot    https://distfiles.gentoo.org/snapshots/portage-latest.tar.bz2"
        echo ""
        echo "kernel_sources          ${kernel}"
        echo "initramfs_builder genkernel"
        echo "genkernel_kernel_opts    --loglevel=5"
        if [ "${luks_enc}" == "yes" ] && [ "${use_lvm}" == "yes" ]; then
            echo "genkernel_initramfs_opts --loglevel=5 --luks --lvm"
        elif [ "${luks_enc}" == "yes" ]; then
            echo "genkernel_initramfs_opts --loglevel=5 --luks"
        elif [ "${use_lvm}" == "yes" ]; then
            echo "genkernel_initramfs_opts --loglevel=5 --lvm"
        else
            echo "genkernel_initramfs_opts --loglevel=5"
        fi
        echo ""
        case "${bootloader}" in
        syslinux | lilo)
            echo "bootloader              ${bootloader}"
            ;;
        *)
            echo "bootloader              grub"
            echo "grub_install /dev/${disk}"
            ;;
        esac
        if [ "${use_lvm}" == "yes" ] && [ "${luks_enc}" == "yes" ]; then
            if [ "${root_on_lvm}" == "yes" ]; then
                # NOTE crypt_root is the encrypted root LV; dolvm activates the
                # volume group before the initramfs unlocks it
                echo "bootloader_kernel_args   dolvm crypt_root=/dev/mapper/vg-root"
            else
                # NOTE crypt_root points at the LUKS device wrapping the volume group
                echo "bootloader_kernel_args   dolvm crypt_root=/dev/${disk}${lvm_part}"
            fi
        elif [ "${use_lvm}" == "yes" ]; then
            echo "bootloader_kernel_args   dolvm"
        elif [ "${luks_enc}" == "yes" ]; then
            # NOTE the initramfs needs the unencrypted device holding the root mapper
            echo "bootloader_kernel_args   crypt_root=/dev/${disk}${root_part}"
        fi
        echo ""
        echo "timezone                ${timezone}"
        echo "rootpw                  ${root_password}"
        echo "keymap                  ${keymap}"
        echo "hostname                ${hostname}"
        local extra_pkgs="net-misc/dhcpcd"
        [ "${luks_enc}" == "yes" ] && extra_pkgs="cryptsetup ${extra_pkgs}"
        [ "${use_lvm}" == "yes" ] && extra_pkgs="lvm2 ${extra_pkgs}"
        echo "extra_packages          ${extra_pkgs} # vim openssh"
        if [ "${luks_enc}" == "yes" ] || [ "${use_lvm}" == "yes" ]; then
            if [ "${init}" == "openrc" ]; then
                echo ""
                [ "${luks_enc}" == "yes" ] && echo "rcadd                    dmcrypt default"
                if [ "${use_lvm}" == "yes" ]; then
                    echo "rcadd                    lvm            default"
                    echo "rcadd                    lvm-monitoring default"
                fi
            else
                echo ""
                echo "# NOTE with systemd the engine writes /etc/crypttab (LUKS)"
                echo "# NOTE with systemd the initramfs activates the volume group (dolvm)"
            fi
            echo ""
            echo "# NOTE cryptsetup/lvm2 must be installed before the kernel"
            echo "pre_build_kernel() {"
            if [ "${luks_enc}" == "yes" ]; then
                echo "    spawn_chroot \"emerge cryptsetup --autounmask-write\" || die \"could not autounmask cryptsetup\""
                echo "    spawn_chroot \"etc-update --automode -5\" || die \"could not etc-update --automode -5\""
                echo "    spawn_chroot \"emerge cryptsetup -q\" || die \"could not emerge cryptsetup\""
            fi
            if [ "${use_lvm}" == "yes" ]; then
                echo "    # NOTE sys-fs/lvm2 ships /etc/init.d/lvm and lvm-monitoring only with"
                echo "    # NOTE USE=lvm, which is off by default (2023-01-01 news item)"
                echo "    spawn_chroot \"mkdir -p /etc/portage/package.use && echo 'sys-fs/lvm2 lvm' >> /etc/portage/package.use/kicktoo-lvm\" || die \"could not pin USE=lvm for lvm2\""
                echo "    spawn_chroot \"emerge lvm2 --autounmask-write\" || die \"could not autounmask lvm2\""
                echo "    spawn_chroot \"etc-update --automode -5\" || die \"could not etc-update --automode -5\""
                echo "    spawn_chroot \"emerge lvm2 -q\" || die \"could not emerge lvm2\""
            fi
            echo "}"
        fi
    } >"${dialog_profile}"

    notify "Profile written to ${dialog_profile}"
    echo "# review it, then run:"
    echo "#   ./kicktoo --profile ${dialog_profile}"
    echo ""
    cat "${dialog_profile}"

    debug dialog "profile written to ${dialog_profile}"
    return 0
}