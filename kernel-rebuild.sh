#!/bin/bash
# kernel-rebuild.sh — rebuild the kernel module for a given kernel and
# optionally install persistence across kernel upgrades.
#
#   kernel-rebuild.sh --install [--src DIR] [--name MOD] [--codename CN] [--yes]
#   kernel-rebuild.sh --build <kernel-version>
#   kernel-rebuild.sh --build-current
#
# Zero extra dependencies: bash builtins + make/gcc/depmod/uname (already
# required by the repo). No DKMS. Only shells out to coreutils + the kernel
# build system.
#
# On-disk artifact names are derived from CODENAME (discreet, configurable
# below or with --codename). Default codename: kmod-sync.
# What --install leaves on disk:
#   /usr/src/<codename>/                    sources (Makefile, main.c, ftrace/, include/, modules/)
#   /etc/<codename>.conf                    SRC= / NAME= / CODENAME= for the hook
#   /usr/local/sbin/<codename>.sh           copy of this script (stable path)
#   /etc/kernel/postinst.d/zz-<codename>    Debian/Ubuntu hook: rebuilds on new kernel install
#   /etc/systemd/system/<codename>.service  fallback: rebuild for $(uname -r) at boot if missing
#   /etc/modules-load.d/<codename>.conf     load the module at boot (content = module name)

# --- discreet name used for everything this script installs (override with --codename) ---
CODENAME_DEFAULT="kmod-sync"

SRC_DEFAULT="/usr/src/$CODENAME_DEFAULT"
CONF="/etc/$CODENAME_DEFAULT.conf"
HOOK_DIR="/etc/kernel/postinst.d"
HOOK="$HOOK_DIR/zz-$CODENAME_DEFAULT"
UNIT="/etc/systemd/system/$CODENAME_DEFAULT.service"
SBIN="/usr/local/sbin/$CODENAME_DEFAULT.sh"

info() { echo "[*] $*"; }
ok()   { echo "[+] $*"; }
warn() { echo "[!] $*" >&2; }

usage() {
    cat <<'EOF'
Usage:
  kernel-rebuild.sh --install [--src DIR] [--name MOD] [--codename NAME] [--yes]
      Install kernel-change persistence (asks for 'SI' confirmation unless --yes).
      --codename changes the names of everything left on disk (default: kmod-sync).
  kernel-rebuild.sh --build <kernel-version>
      Rebuild the module against /lib/modules/<version>/build and install it there.
  kernel-rebuild.sh --build-current
      Same as --build "$(uname -r)" but skips if the .ko already exists (boot fallback).
EOF
}

# Rebuild the module for kernel $1 and install it into its modules tree.
# Silent no-op (rc 0) when the kernel headers for that version are absent:
# the boot must never be broken by a missing headers package.
build_for() {
    local ver="$1" if_missing="${2:-0}" kdir ko dest_dir log rc
    kdir="/lib/modules/$ver/build"
    if [ ! -d "$kdir" ]; then
        info "kernel headers for $ver not found ($kdir); skipping rebuild"
        return 0
    fi
    if [ "$if_missing" = "1" ]; then
        if [ -f "/usr/lib/modules/$ver/kernel/$NAME.ko" ] || [ -f "/lib/modules/$ver/kernel/$NAME.ko" ]; then
            info "$NAME.ko already present for $ver; nothing to do"
            return 0
        fi
    fi
    if [ ! -f "$SRC/Makefile" ]; then
        warn "sources not found in $SRC — run 'kernel-rebuild.sh --install' first"
        return 1
    fi
    log="$(mktemp /tmp/${CODENAME}-build.XXXXXX 2>/dev/null || echo /tmp/${CODENAME}-build.log)"
    if ! make -C "$SRC" KDIR="$kdir" clean >"$log" 2>&1 \
       || ! make -C "$SRC" KDIR="$kdir" >>"$log" 2>&1; then
        warn "build for $ver failed (log: $log)"
        tail -n 10 "$log" >&2 || true
        return 1
    fi
    ko="$SRC/$NAME.ko"
    if [ ! -f "$ko" ]; then
        if [ -f "$SRC/singularity.ko" ]; then
            warn "Makefile produced singularity.ko but NAME=$NAME; --name must match the Makefile obj-m name"
        else
            warn "expected module $ko not produced"
        fi
        return 1
    fi
    if [ -d "/usr/lib/modules/$ver" ]; then
        dest_dir="/usr/lib/modules/$ver/kernel"
    else
        dest_dir="/lib/modules/$ver/kernel"
    fi
    mkdir -p "$dest_dir" || return 1
    cp -f "$ko" "$dest_dir/$NAME.ko" || return 1
    if command -v depmod >/dev/null 2>&1; then
        depmod -a "$ver" >/dev/null 2>&1 || true
    fi
    ok "rebuilt $NAME.ko for $ver -> $dest_dir/$NAME.ko"
    return 0
}

confirm_or_abort() {
    if [ "${ASSUME_YES:-0}" -eq 1 ]; then
        info "--yes given: skipping confirmation"
        return 0
    fi
    echo
    warn "Persistencia entre cambios de kernel (opcional, deja huella en disco):"
    warn "  - copia las fuentes del fork a $SRC"
    warn "  - instala $HOOK (hook postinst del kernel en Debian/Ubuntu)"
    warn "  - instala $UNIT (fallback systemd: reconstruye al arrancar si falta el .ko)"
    warn "  - escribe /etc/modules-load.d/$CODENAME.conf (carga el modulo en cada boot)"
    warn "  - NO sobrevive a un rebuild de la VM desde una imagen limpia (eso es disco/imagen)"
    warn "  - necesita los headers del kernel nuevo (linux-headers-$(uname -r)) para reconstruir"
    warn "  - compilar en el hook/arranque ejecuta gcc/make, visible en ps/journal"
    echo
    read -r -p "  Escribi 'SI' para confirmar, o Enter para cancelar: " ans
    if [ "$ans" != "SI" ]; then
        info "Cancelado: no se instalo la persistencia entre cambios de kernel"
        return 1
    fi
    return 0
}

install_persist() {
    local repo item

    [ "$(id -u)" -eq 0 ] || { warn "must be run as root"; exit 1; }
    confirm_or_abort || return 1

    repo="$(cd "$(dirname "$0")" && pwd)"

    # 1) sources that survive reboot (tmpfs is gone after reboot)
    mkdir -p "$SRC" || { warn "cannot create $SRC"; return 1; }
    for item in Makefile main.c ftrace include modules; do
        if [ -e "$repo/$item" ]; then
            cp -a "$repo/$item" "$SRC/" || { warn "cannot copy $item"; return 1; }
        fi
    done
    ok "sources copied to $SRC"

    # 2) config read by --build
    {
        echo "SRC=$SRC"
        echo "NAME=$NAME"
        echo "CODENAME=$CODENAME"
    } > "$CONF" || { warn "cannot write $CONF"; return 1; }
    ok "config written: $CONF"

    # 3) stable copy of this script (the repo dir may be deleted later)
    mkdir -p "$(dirname "$SBIN")"
    cp -f "$0" "$SBIN" && chmod 0755 "$SBIN" || { warn "cannot install $SBIN"; return 1; }
    ok "helper installed: $SBIN"

    # 4) Debian/Ubuntu: rebuild when a new kernel package is installed
    if [ -d "$HOOK_DIR" ]; then
        cat > "$HOOK" <<EOF
#!/bin/sh
# Rebuild local kernel module for the kernel being installed (postinst hook).
# \$1 = kernel ABI version (uname -r), \$2 = path to kernel image.
[ -n "\$1" ] || exit 0
[ -x $SBIN ] || exit 0
$SBIN --build "\$1" >/dev/null 2>&1 || true
exit 0
EOF
        chmod 0755 "$HOOK" || warn "cannot chmod $HOOK"
        ok "kernel postinst hook installed: $HOOK"
    else
        info "no $HOOK_DIR (not Debian/Ubuntu): postinst hook skipped"
    fi

    # 5) fallback: rebuild at boot for the running kernel if its .ko is missing
    if command -v systemctl >/dev/null 2>&1; then
        cat > "$UNIT" <<EOF
[Unit]
Description=Rebuild local kernel module for the running kernel
DefaultDependencies=no
After=local-fs.target
Before=systemd-modules-load.service
ConditionPathExists=$SBIN

[Service]
Type=oneshot
ExecStart=$SBIN --build-current
RemainAfterExit=yes

[Install]
WantedBy=sysinit.target
EOF
        systemctl daemon-reload >/dev/null 2>&1 || true
        systemctl enable "$(basename "$UNIT")" >/dev/null 2>&1 || warn "could not enable $(basename "$UNIT")"
        ok "systemd unit installed and enabled: $UNIT"
    else
        info "systemctl not available: systemd fallback unit skipped"
    fi

    # 6) load at boot (systemd-modules-load): file name is the codename, content is the module name
    mkdir -p /etc/modules-load.d
    echo "$NAME" > "/etc/modules-load.d/$CODENAME.conf" || { warn "cannot write modules-load.d"; return 1; }
    ok "boot load config: /etc/modules-load.d/$CODENAME.conf"

    echo
    ok "Persistencia entre cambios de kernel instalada."
    info "Para quitarla: rm -rf $SRC $HOOK $UNIT /etc/modules-load.d/$CODENAME.conf $CONF $SBIN"
    info "                systemctl daemon-reload 2>/dev/null; reboot"
    return 0
}

ACTION=""
VER=""
IF_MISSING=0
CODENAME="$CODENAME_DEFAULT"
SRC=""
NAME="singularity"
ASSUME_YES=0
CODENAME_SET=0

while [ $# -gt 0 ]; do
    case "$1" in
        --install) ACTION=install; shift ;;
        --build) ACTION=build; VER="${2:-}"; shift 2 ;;
        --build-current) ACTION=build; VER="$(uname -r)"; IF_MISSING=1; shift ;;
        --src) SRC="${2:-}"; shift 2 ;;
        --name) NAME="${2:-singularity}"; shift 2 ;;
        --codename) CODENAME="${2:-$CODENAME_DEFAULT}"; CODENAME_SET=1; shift 2 ;;
        --yes|-y) ASSUME_YES=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) warn "unknown option: $1"; usage; exit 1 ;;
    esac
done

# When invoked via the installed helper (/usr/local/sbin/<codename>.sh), the
# script name itself carries the codename — that is how the boot hook finds
# its config without passing --codename.
if [ "${CODENAME_SET:-0}" != "1" ]; then
    self="$(basename "$0")"
    case "$self" in
        kernel-rebuild.sh) : ;;
        *.sh) CODENAME="${self%.sh}" ;;
    esac
fi

# Derive all paths from CODENAME so --codename changes every artifact name.
if [ -z "$SRC" ]; then SRC="/usr/src/$CODENAME"; fi
CONF="/etc/$CODENAME.conf"
HOOK="$HOOK_DIR/zz-$CODENAME"
UNIT="/etc/systemd/system/$CODENAME.service"
SBIN="/usr/local/sbin/$CODENAME.sh"

# --build runs from the hook: values come from the config file, not the CLI.
if [ "$ACTION" = "build" ] && [ -f "$CONF" ]; then
    # shellcheck disable=SC1090
    . "$CONF"
fi

case "$ACTION" in
    install) install_persist ;;
    build)   build_for "$VER" "$IF_MISSING" ;;
    *)       usage; exit 1 ;;
esac
