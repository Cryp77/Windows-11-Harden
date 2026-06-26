#!/usr/bin/env bash
# make-usb.sh — Inject autounattend.xml + harden.ps1 into Win11 ISO and write to USB
#
# Usage: sudo ./make-usb.sh [/dev/diskN]
#   If no disk is given, lists available disks and prompts.
#
# Requirements (macOS): hdiutil (built-in), wimlib-imagex (brew install wimlib)

set -euo pipefail

ISO="Win11_23H2_English_x64v2.iso"
ANSWER_FILE="autounattend.xml"
HARDEN_SCRIPT="harden.ps1"
WORK_DIR="$(mktemp -d)"
MOUNT_ISO="$WORK_DIR/iso_mount"
FLAT_DIR="$WORK_DIR/iso_flat"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'

info()  { echo -e "${GREEN}[+]${NC} $*"; }
warn()  { echo -e "${YELLOW}[!]${NC} $*"; }
error() { echo -e "${RED}[✗]${NC} $*" >&2; exit 1; }

cleanup() { hdiutil detach "$MOUNT_ISO" 2>/dev/null || true; rm -rf "$WORK_DIR"; }
trap cleanup EXIT

# ── Preflight ────────────────────────────────────────────────────────────────

[[ "$(uname)" == "Darwin" ]] || error "This script runs on macOS only."
[[ -f "$ISO" ]]              || error "ISO not found: $ISO"
[[ -f "$ANSWER_FILE" ]]      || error "Answer file not found: $ANSWER_FILE"
command -v wimlib-imagex &>/dev/null || error "wimlib not found. Install with: brew install wimlib"

# ── Select USB disk ──────────────────────────────────────────────────────────

if [[ -n "${1:-}" ]]; then
    USB_DISK="$1"
else
    echo ""
    warn "Available disks:"
    diskutil list | grep -E "^/dev/disk"
    echo ""
    read -rp "Enter USB disk (e.g. /dev/disk4): " USB_DISK
fi

[[ "$USB_DISK" =~ ^/dev/disk[0-9]+$ ]] || error "Invalid disk: $USB_DISK"

# Safety: refuse to wipe the boot disk
BOOT_DISK=$(diskutil info / | awk '/Part of Whole/ {print "/dev/"$NF}')
[[ "$USB_DISK" == "$BOOT_DISK" ]] && error "Refusing to wipe boot disk $BOOT_DISK"

USB_INFO=$(diskutil info "$USB_DISK" 2>/dev/null) || error "Disk not found: $USB_DISK"
USB_SIZE=$(echo "$USB_INFO" | awk '/Disk Size/ {print $3, $4}')

echo ""
warn "This will ERASE all data on $USB_DISK ($USB_SIZE)."
read -rp "Type YES to continue: " CONFIRM
[[ "$CONFIRM" == "YES" ]] || error "Aborted."

# ── Mount ISO ────────────────────────────────────────────────────────────────

info "Mounting ISO..."
mkdir -p "$MOUNT_ISO"
hdiutil attach "$ISO" -mountpoint "$MOUNT_ISO" -readonly -nobrowse -quiet

# ── Copy ISO contents flat ────────────────────────────────────────────────────

info "Copying ISO contents (this takes a few minutes)..."
mkdir -p "$FLAT_DIR"
rsync -a --progress "$MOUNT_ISO/" "$FLAT_DIR/"

# ── Inject autounattend.xml at ISO root ───────────────────────────────────────

info "Injecting $ANSWER_FILE..."
cp "$ANSWER_FILE" "$FLAT_DIR/autounattend.xml"

# ── Inject harden.ps1 at ISO root (answer file references X:\harden.ps1) ─────

info "Injecting $HARDEN_SCRIPT..."
cp "$HARDEN_SCRIPT" "$FLAT_DIR/harden.ps1"

# ── Format USB as FAT32 with MBR (bootable by UEFI) ──────────────────────────

info "Formatting $USB_DISK as ExFAT/FAT32..."
diskutil unmountDisk "$USB_DISK"
diskutil eraseDisk MS-DOS "WIN11" MBR "$USB_DISK"
USB_PART="${USB_DISK}s1"

# ── Copy flat ISO to USB ──────────────────────────────────────────────────────

info "Copying files to USB (this can take 10-20 minutes)..."
rsync -a --progress "$FLAT_DIR/" "/Volumes/WIN11/"

# ── Make bootable: copy boot sector via dd ────────────────────────────────────

info "Writing boot sector..."
# The Windows boot sector is at the start of the ISO
dd if="$ISO" bs=512 count=1 of="$USB_DISK" 2>/dev/null || warn "Boot sector write failed — USB may still work with UEFI boot."

sync
diskutil unmountDisk "$USB_DISK"

info "Done! USB is ready at $USB_DISK"
echo ""
echo "  Boot the target machine from this USB."
echo "  The install will start automatically, wipe disk 0, and apply hardening."
echo ""
