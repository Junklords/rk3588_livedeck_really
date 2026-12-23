#!/usr/bin/env bash
#
# DANGEROUS OPERATION: restore GT9110 persistent NVRAM from a validated
# read-only export bundle produced by gt9110-readonly-export.sh.
#
# Without --confirm-write=OVERWRITE_GT9110_NVRAM this script performs only a
# dry-run preflight and writes nothing to the touch controller.
#
set -euo pipefail
umask 077

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

note() {
    printf '%s\n' "$*"
}

usage() {
    cat <<'EOF'
Usage:
  gt9110-restore-config.sh --serial SERIAL --bundle DIR [--confirm-write=OVERWRITE_GT9110_NVRAM]

Options:
  -s, --serial SERIAL
  -b, --bundle DIR
      Directory produced by gt9110-readonly-export.sh. It must contain
      gt9110-config.hex and metadata.txt.

  --confirm-write=OVERWRITE_GT9110_NVRAM
      Explicitly authorize writing the donor configuration to the target
      controller's persistent NVRAM. Without this exact option the script is
      a dry-run and does not write to the controller.

Safety requirements enforced by this script:
  - read-only v2 donor bundle with VALIDATION=CLEAN_FACTORY_CANDIDATE
  - donor came from factory Android 12 or an identified Armbian/Linux TVI2340R
  - matching bundle/config SHA-256
  - donor is not the project's reconstructed config
  - valid 186-byte Goodix checksum
  - donor and target chip product ID "9110"
  - donor X/Y output range 1080x1920
  - target is a known TVI2340R identity
  - current target configuration is backed up before any write
  - readback must match the donor after the write

This script never reboots the device automatically. Reboot manually after
reviewing a successful write and then re-read and functionally verify touch.
EOF
}

SERIAL=""
BUNDLE=""
CONFIRM_WRITE=""
REQUIRED_CONFIRM="OVERWRITE_GT9110_NVRAM"

while (($#)); do
    case "$1" in
        -s|--serial)
            (($# >= 2)) || die "$1 requires an argument"
            SERIAL="$2"
            shift 2
            ;;
        -b|--bundle)
            (($# >= 2)) || die "$1 requires an argument"
            BUNDLE="$2"
            shift 2
            ;;
        --confirm-write=*)
            CONFIRM_WRITE="${1#--confirm-write=}"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown argument: $1"
            ;;
    esac
done

[[ -n "$SERIAL" ]] || die "--serial is required"
[[ -n "$BUNDLE" && -d "$BUNDLE" ]] || die "--bundle must point to an export directory"

DONOR_CONFIG="$BUNDLE/gt9110-config.hex"
DONOR_METADATA="$BUNDLE/metadata.txt"
[[ -f "$DONOR_CONFIG" ]] || die "missing $DONOR_CONFIG"
[[ -f "$DONOR_METADATA" ]] || die "missing $DONOR_METADATA"

command -v adb >/dev/null 2>&1 || die "adb was not found on the host"
ADB=(adb -s "$SERIAL")

state=$("${ADB[@]}" get-state 2>/dev/null | tr -d '\r' || true)
[[ "$state" == "device" ]] || die "ADB device $SERIAL is not ready"

uid=$("${ADB[@]}" shell id -u 2>/dev/null | tr -d '\r' || true)
[[ "$uid" == "0" ]] || die "target ADB shell must already be root; this script will not run adb root or su"

"${ADB[@]}" shell 'command -v i2ctransfer >/dev/null 2>&1' \
    || die "i2ctransfer is not installed on the target device"

prop() {
    "${ADB[@]}" shell "getprop '$1'" 2>/dev/null | tr -d '\r'
}

meta_value() {
    local key="$1"
    sed -n "s/^${key}=//p" "$DONOR_METADATA" | sed -n '1p'
}

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{ print $1 }'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{ print $1 }'
    else
        die "no sha256sum or shasum command found"
    fi
}

sha256_stdin() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | awk '{ print $1 }'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 | awk '{ print $1 }'
    else
        die "no sha256sum or shasum command found"
    fi
}

normalize_hex_file() {
    local name="$1"
    local path="$2"
    local raw normalized token
    local -a tokens

    raw=$(tr -d '\r\n' < "$path")
    normalized=$(printf '%s' "$raw" | tr 'A-F' 'a-f' | awk '{$1=$1; print}')
    IFS=' ' read -r -a tokens <<< "$normalized"
    [[ "${#tokens[@]}" -eq 186 ]] \
        || die "$name: expected 186 bytes, got ${#tokens[@]}"
    for token in "${tokens[@]}"; do
        [[ "$token" =~ ^0x[0-9a-f]{2}$ ]] \
            || die "$name contains invalid byte token: $token"
    done
    printf '%s' "$normalized"
}

checksum_valid() {
    local -a b=("$@")
    local sum=0 i calc stored
    for ((i = 0; i < 184; i++)); do
        sum=$(((sum + 16#${b[i]#0x}) & 255))
    done
    calc=$(((~sum + 1) & 255))
    stored=$((16#${b[184]#0x}))
    [[ "$stored" -eq "$calc" ]]
}

validate_config_shape() {
    local label="$1"
    shift
    local -a b=("$@")
    local x y
    x=$(((16#${b[2]#0x} << 8) | 16#${b[1]#0x}))
    y=$(((16#${b[4]#0x} << 8) | 16#${b[3]#0x}))
    [[ "$x" -eq 1080 && "$y" -eq 1920 ]] \
        || die "$label config range is ${x}x${y}, expected 1080x1920"
}

export_format=$(meta_value FORMAT)
export_mode=$(meta_value EXPORT_MODE)
source_os=$(meta_value SOURCE_OS)
validation=$(meta_value VALIDATION)
donor_chip=$(meta_value CHIP_PRODUCT_ID)
donor_x=$(meta_value CONFIG_X_OUTPUT_MAX)
donor_y=$(meta_value CONFIG_Y_OUTPUT_MAX)
donor_model=$(meta_value MODEL)
donor_device=$(meta_value DEVICE)
donor_release=$(meta_value RELEASE)
donor_android_release=$(meta_value ANDROID_RELEASE)
donor_sha=$(meta_value CONFIG_SHA256)
donor_canonical_sha=$(meta_value CONFIG_CANONICAL_SHA256)

[[ "$export_format" == "really-gt9110-export-v2" ]] \
    || die "donor metadata FORMAT is not really-gt9110-export-v2"
[[ "$export_mode" == "READ_ONLY" ]] || die "donor metadata EXPORT_MODE is not READ_ONLY"
[[ "$validation" == "CLEAN_FACTORY_CANDIDATE" ]] \
    || die "donor metadata VALIDATION is '$validation'; refusing to use it"
[[ "$donor_chip" == "9110" ]] || die "donor metadata CHIP_PRODUCT_ID is not 9110"
[[ "$donor_x" == "1080" && "$donor_y" == "1920" ]] \
    || die "donor metadata range is not 1080x1920"

case "$source_os" in
    android)
        [[ "$donor_android_release" == 12* ]] \
            || die "Android donor was not exported from Android 12"
        case "${donor_model}:${donor_device}" in
            22011211C:*|TVI2340R:*|rk3588_really:*|rk3588_s:*)
                ;;
            *)
                die "donor metadata has unexpected Android model/device: ${donor_model}:${donor_device}"
                ;;
        esac
        ;;
    linux)
        donor_model_lc=$(printf '%s' "$donor_model" | tr 'A-Z' 'a-z')
        donor_device_lc=$(printf '%s' "$donor_device" | tr 'A-Z' 'a-z')
        [[ "$donor_model_lc" == *tvi2340r* || "$donor_device_lc" == *tvi2340r* ]] \
            || die "Linux donor does not identify TVI2340R: model='$donor_model' compatible='$donor_device'"
        ;;
    *)
        die "donor metadata SOURCE_OS is not android/linux: '$source_os'"
        ;;
esac

actual_donor_sha=$(sha256_file "$DONOR_CONFIG")
[[ "$donor_sha" == "$actual_donor_sha" ]] \
    || die "donor config SHA-256 does not match metadata"

DONOR_HEX=$(normalize_hex_file "donor config" "$DONOR_CONFIG")
IFS=' ' read -r -a DONOR_BYTES <<< "$DONOR_HEX"
checksum_valid "${DONOR_BYTES[@]}" \
    || die "donor config checksum is invalid"
validate_config_shape "donor" "${DONOR_BYTES[@]}"

actual_donor_canonical_sha=$(printf '%s' "$DONOR_HEX" | sha256_stdin)
[[ "$actual_donor_canonical_sha" == "$donor_canonical_sha" ]] \
    || die "donor canonical SHA-256 does not match metadata"

KNOWN_RECONSTRUCTED_SHA256="1b8e0652ede819a8948ff800003fb716945c64d35ea5e33d5b9b0f74e42320cc"
[[ "$actual_donor_canonical_sha" != "$KNOWN_RECONSTRUCTED_SHA256" ]] \
    || die "donor config matches the project's reconstructed config, not an original factory config"

TARGET_MODEL=$(prop ro.product.model)
TARGET_DEVICE=$(prop ro.product.device)
TARGET_RELEASE=$(prop ro.build.version.release)
TARGET_KERNEL=$("${ADB[@]}" shell uname -r 2>/dev/null | tr -d '\r' || true)

case "${TARGET_MODEL}:${TARGET_DEVICE}" in
    22011211C:*|TVI2340R:*|rk3588_really:*|rk3588_s:*)
        ;;
    *)
        die "target identity is not a known TVI2340R: ${TARGET_MODEL}:${TARGET_DEVICE}"
        ;;
esac

find_goodix_i2c() {
    "${ADB[@]}" shell \
        'for d in /sys/bus/i2c/devices/*-*; do n=$(cat "$d/name" 2>/dev/null); case "$n" in gt9xx|goodix*|Goodix*) basename "$d";; esac; done' \
        2>/dev/null | tr -d '\r' | awk 'NF' | sort -u
}

I2C_MATCHES=$(find_goodix_i2c || true)
I2C_COUNT=$(printf '%s\n' "$I2C_MATCHES" | awk 'NF { n++ } END { print n + 0 }')
[[ "$I2C_COUNT" -eq 1 ]] \
    || die "expected exactly one gt9xx Goodix I2C device on target, found $I2C_COUNT"

I2C_NAME=$(printf '%s\n' "$I2C_MATCHES" | awk 'NF { print; exit }')
BUS="${I2C_NAME%%-*}"
ADDR_RAW="${I2C_NAME#*-}"
[[ "$BUS" =~ ^[0-9]+$ ]] || die "invalid target I2C bus: $I2C_NAME"
[[ "$ADDR_RAW" =~ ^[0-9A-Fa-f]{4}$ ]] || die "invalid target I2C address: $I2C_NAME"
ADDR_NUM=$((16#$ADDR_RAW))
ADDR_HEX=$(printf '0x%02x' "$ADDR_NUM")

read_target_hex() {
    local length="$1"
    local reg_hi="$2"
    local reg_lo="$3"
    local out
    if ! out=$("${ADB[@]}" shell \
        "i2ctransfer -f -y $BUS w2@$ADDR_HEX $reg_hi $reg_lo r${length}@$ADDR_HEX 2>/dev/null" \
        2>/dev/null | tr -d '\r\n'); then
        die "target I2C read failed"
    fi
    printf '%s' "$out"
}

normalize_hex_string() {
    local name="$1"
    local expected="$2"
    local raw="$3"
    local normalized token
    local -a tokens
    normalized=$(printf '%s' "$raw" | tr 'A-F' 'a-f' | awk '{$1=$1; print}')
    IFS=' ' read -r -a tokens <<< "$normalized"
    [[ "${#tokens[@]}" -eq "$expected" ]] \
        || die "$name: expected $expected bytes, got ${#tokens[@]}"
    for token in "${tokens[@]}"; do
        [[ "$token" =~ ^0x[0-9a-f]{2}$ ]] \
            || die "$name contains invalid byte token: $token"
    done
    printf '%s' "$normalized"
}

TARGET_INFO=$(normalize_hex_string "target product info" 11 "$(read_target_hex 11 0x81 0x40)")
IFS=' ' read -r -a TARGET_INFO_BYTES <<< "$TARGET_INFO"
[[ "${TARGET_INFO_BYTES[0]}" == "0x39" && "${TARGET_INFO_BYTES[1]}" == "0x31" \
   && "${TARGET_INFO_BYTES[2]}" == "0x31" && "${TARGET_INFO_BYTES[3]}" == "0x30" ]] \
    || die "target chip does not report product ID 9110"

TARGET_CFG_HEX=$(normalize_hex_string "target config" 186 "$(read_target_hex 186 0x80 0x47)")
IFS=' ' read -r -a TARGET_CFG_BYTES <<< "$TARGET_CFG_HEX"
checksum_valid "${TARGET_CFG_BYTES[@]}" \
    || die "target current config checksum is invalid; refusing to continue"

note "DRY-RUN SUMMARY"
note "  donor: os=$source_os model=$donor_model device=$donor_device release=$donor_release"
note "  donor: config_sha256=$actual_donor_sha"
note "  target: serial=$SERIAL model=$TARGET_MODEL device=$TARGET_DEVICE release=$TARGET_RELEASE"
note "  target: kernel=$TARGET_KERNEL i2c=$I2C_NAME bus=$BUS address=$ADDR_HEX"
note "  target: current_config_bytes=186 checksum=0x${TARGET_CFG_BYTES[184]#0x}"

if [[ -z "$CONFIRM_WRITE" ]]; then
    note "DRY RUN ONLY: nothing was written to the controller."
    note "To authorize the destructive NVRAM write, rerun with:"
    note "  --confirm-write=$REQUIRED_CONFIRM"
    exit 0
fi

[[ "$CONFIRM_WRITE" == "$REQUIRED_CONFIRM" ]] \
    || die "invalid --confirm-write value; expected $REQUIRED_CONFIRM"

BACKUP_DIR="$PWD/gt9110-target-backup-${SERIAL}-$(date +%Y%m%d-%H%M%S)"
[[ ! -e "$BACKUP_DIR" ]] || die "backup directory already exists: $BACKUP_DIR"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

printf '%s\n' "$TARGET_CFG_HEX" > "$BACKUP_DIR/gt9110-config-BEFORE-RESTORE.hex"
printf '%s\n' "$TARGET_INFO" > "$BACKUP_DIR/gt9110-product-info.hex"
TARGET_BACKUP_SHA=$(sha256_file "$BACKUP_DIR/gt9110-config-BEFORE-RESTORE.hex")
[[ "$(tr -d '\r\n' < "$BACKUP_DIR/gt9110-config-BEFORE-RESTORE.hex")" == "$TARGET_CFG_HEX" ]] \
    || die "backup verification failed; refusing to write"

{
    printf 'TIMESTAMP_UTC=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'ADB_SERIAL=%s\n' "$SERIAL"
    printf 'MODEL=%s\n' "$TARGET_MODEL"
    printf 'DEVICE=%s\n' "$TARGET_DEVICE"
    printf 'ANDROID_RELEASE=%s\n' "$TARGET_RELEASE"
    printf 'KERNEL_RELEASE=%s\n' "$TARGET_KERNEL"
    printf 'I2C_DEVICE=%s\n' "$I2C_NAME"
    printf 'CONFIG_SHA256=%s\n' "$TARGET_BACKUP_SHA"
    printf 'PRODUCT_INFO_HEX=%s\n' "$TARGET_INFO"
} > "$BACKUP_DIR/metadata.txt"

note "Target configuration backed up to: $BACKUP_DIR"
note "Writing validated donor configuration to GT9110 NVRAM..."

WRITE_BYTES=("${DONOR_BYTES[@]}")
WRITE_BYTES[185]="0x01"
WRITE_HEX=""
for byte in "${WRITE_BYTES[@]}"; do
    WRITE_HEX+=$(printf '0x%02X ' "$((16#${byte#0x}))")
done

if ! "${ADB[@]}" shell \
    "i2ctransfer -f -y $BUS w188@$ADDR_HEX 0x80 0x47 $WRITE_HEX" \
    > "$BACKUP_DIR/write.stdout.log" 2> "$BACKUP_DIR/write.stderr.log"; then
    die "I2C write failed; target backup remains at $BACKUP_DIR"
fi

READBACK_HEX=$(normalize_hex_string "target readback" 186 "$(read_target_hex 186 0x80 0x47)")
IFS=' ' read -r -a READBACK_BYTES <<< "$READBACK_HEX"
checksum_valid "${READBACK_BYTES[@]}" \
    || die "readback checksum invalid; target backup is at $BACKUP_DIR"
validate_config_shape "readback" "${READBACK_BYTES[@]}"

for ((i = 0; i < 185; i++)); do
    [[ "${READBACK_BYTES[i]}" == "${DONOR_BYTES[i]}" ]] \
        || die "readback mismatch at byte $i; target backup is at $BACKUP_DIR"
done

printf '%s\n' "$READBACK_HEX" > "$BACKUP_DIR/gt9110-config-AFTER-RESTORE.hex"

note "WRITE SUCCEEDED: readback matches the donor for all 185 checksum/config bytes."
note "Target backup: $BACKUP_DIR"
note "Reboot manually, then verify:"
note "  - GT9110 product ID is 9110"
note "  - input range is 1080x1920 (before any board input scaling)"
note "  - touch corners and the bottom navigation bar respond on the physical unit"
note "This script did not reboot the device."
