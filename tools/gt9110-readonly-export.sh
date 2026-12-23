#!/usr/bin/env bash
#
# Read-only GT9110 configuration exporter for an untouched TVI2340R running
# factory Android 12 or Armbian/Linux.
#
# SAFETY:
#   - This script never writes to the touch controller.
#   - It does not enable driver configuration writes.
#   - It does not run "adb root" or "su".
#   - It only performs I2C random reads (transport write of the two-byte
#     register address followed by a read), and saves the result on the host.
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
  gt9110-readonly-export.sh --local        [-o OUTPUT_ROOT]
  gt9110-readonly-export.sh --adb SERIAL   [-o OUTPUT_ROOT]
  gt9110-readonly-export.sh --ssh HOST     [--ssh-port 22] [-o OUTPUT_ROOT]

Transport (choose one):
  --local                 Run on the Really/Armbian device itself
  --adb SERIAL, -s SERIAL Read an Android device through ADB
  --ssh [USER@]HOST       Read an Armbian/Linux device through SSH
  --ssh-port PORT         SSH port (default: 22)

Other options:
  -o, --output-root DIR   Parent directory for the export (default: current dir)
  -h, --help              Show this help

This tool is READ-ONLY. It contains no command that writes GT9110 NVRAM.
The target must already provide root (or passwordless sudo on Linux) and
i2ctransfer. The script never raises privileges by itself.
EOF
}

TRANSPORT=""
ADB_SERIAL=""
SSH_TARGET=""
SSH_PORT=22
OUTPUT_ROOT="$PWD"

choose_transport() {
    local wanted="$1"
    if [[ -n "$TRANSPORT" && "$TRANSPORT" != "$wanted" ]]; then
        die "transport already selected as '$TRANSPORT'; refusing '$wanted'"
    fi
    TRANSPORT="$wanted"
}

while (($#)); do
    case "$1" in
        --local)
            choose_transport local
            shift
            ;;
        -s|--serial|--adb)
            (($# >= 2)) || die "$1 requires an argument"
            choose_transport adb
            ADB_SERIAL="$2"
            shift 2
            ;;
        --ssh)
            (($# >= 2)) || die "$1 requires an argument"
            choose_transport ssh
            SSH_TARGET="$2"
            shift 2
            ;;
        --ssh-port)
            (($# >= 2)) || die "$1 requires an argument"
            SSH_PORT="$2"
            shift 2
            ;;
        -o|--output-root)
            (($# >= 2)) || die "$1 requires an argument"
            OUTPUT_ROOT="$2"
            shift 2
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

if [[ -z "$TRANSPORT" ]]; then
    TRANSPORT="local"
fi

run_sh() {
    local cmd="$1"
    case "$TRANSPORT" in
        local)
            bash -c "$cmd"
            ;;
        adb)
            adb -s "$ADB_SERIAL" shell "$cmd"
            ;;
        ssh)
            ssh -o ConnectTimeout=10 -p "$SSH_PORT" "$SSH_TARGET" "$cmd"
            ;;
    esac
}

case "$TRANSPORT" in
    adb)
        [[ "$ADB_SERIAL" =~ ^[A-Za-z0-9._:-]+$ ]] || die "invalid ADB serial"
        command -v adb >/dev/null 2>&1 || die "adb was not found on the host"
        state=$(adb -s "$ADB_SERIAL" get-state 2>/dev/null | tr -d '\r' || true)
        [[ "$state" == "device" ]] || die "ADB device $ADB_SERIAL is not ready"
        TARGET_LABEL="$ADB_SERIAL"
        ;;
    ssh)
        [[ "$SSH_PORT" =~ ^[0-9]+$ ]] || die "invalid SSH port: $SSH_PORT"
        [[ -n "$SSH_TARGET" ]] || die "empty SSH target"
        command -v ssh >/dev/null 2>&1 || die "ssh was not found on the host"
        run_sh ':' || die "SSH connection failed: $SSH_TARGET"
        TARGET_LABEL="$SSH_TARGET"
        ;;
    local)
        TARGET_LABEL=$(hostname 2>/dev/null || printf 'local')
        ;;
esac

uid=$(run_sh 'id -u' 2>/dev/null | tr -d '\r\n' || true)
PRIV=""
if [[ "$uid" != "0" ]]; then
    if [[ "$TRANSPORT" != "adb" ]] && \
       run_sh 'command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1' >/dev/null 2>&1; then
        PRIV="sudo -n"
    else
        die "target commands need root or passwordless sudo; this script will not run adb root, su, or prompt for a password"
    fi
fi

run_priv() {
    local cmd="$1"
    if [[ -n "$PRIV" ]]; then
        run_sh "$PRIV $cmd"
    else
        run_sh "$cmd"
    fi
}

run_sh 'command -v i2ctransfer >/dev/null 2>&1' >/dev/null 2>&1 \
    || die "i2ctransfer is not installed on the target"

SOURCE_OS=""
MODEL="unknown"
DEVICE="unknown"
PRODUCT="unknown"
RELEASE="unknown"
SDK="unknown"
FINGERPRINT="unknown"
BOARD="unknown"
ANDROID_RELEASE=""
ANDROID_SDK=""
ANDROID_FINGERPRINT=""
LINUX_OS_NAME=""
LINUX_OS_VERSION=""

prop() {
    run_sh "getprop '$1'" 2>/dev/null | tr -d '\r\n'
}

if run_sh 'command -v getprop >/dev/null 2>&1' >/dev/null 2>&1; then
    SOURCE_OS="android"
    MODEL=$(prop ro.product.model)
    DEVICE=$(prop ro.product.device)
    PRODUCT=$(prop ro.product.name)
    RELEASE=$(prop ro.build.version.release)
    SDK=$(prop ro.build.version.sdk)
    FINGERPRINT=$(prop ro.build.fingerprint)
    BOARD=$(prop ro.board.platform)
    MODEL=${MODEL:-unknown}
    DEVICE=${DEVICE:-unknown}
    PRODUCT=${PRODUCT:-unknown}
    RELEASE=${RELEASE:-unknown}
    SDK=${SDK:-unknown}
    FINGERPRINT=${FINGERPRINT:-unknown}
    BOARD=${BOARD:-unknown}
    ANDROID_RELEASE="$RELEASE"
    ANDROID_SDK="$SDK"
    ANDROID_FINGERPRINT="$FINGERPRINT"
else
    SOURCE_OS="linux"
    MODEL=$(run_sh \
        'for p in /proc/device-tree/model /sys/firmware/devicetree/base/model; do if [ -r "$p" ]; then tr -d "\000\r\n" < "$p"; break; fi; done' \
        2>/dev/null | tr -d '\r' || true)
    DEVICE=$(run_sh \
        'for p in /proc/device-tree/compatible /sys/firmware/devicetree/base/compatible; do if [ -r "$p" ]; then tr "\000" "," < "$p" | tr -d "\r\n"; break; fi; done' \
        2>/dev/null | tr -d '\r' || true)
    PRODUCT=$(run_sh 'cat /etc/hostname 2>/dev/null || hostname 2>/dev/null' | tr -d '\r\n' || true)
    RELEASE=$(run_sh 'uname -r' 2>/dev/null | tr -d '\r\n' || true)
    SDK=$(run_sh 'uname -s' 2>/dev/null | tr -d '\r\n' || true)
    FINGERPRINT=$(run_sh 'uname -v' 2>/dev/null | tr -d '\r\n' || true)
    BOARD=$(run_sh 'uname -m' 2>/dev/null | tr -d '\r\n' || true)
    LINUX_OS_NAME=$(run_sh '. /etc/os-release 2>/dev/null; printf "%s" "${NAME:-Linux}"' 2>/dev/null | tr -d '\r' || true)
    LINUX_OS_VERSION=$(run_sh '. /etc/os-release 2>/dev/null; printf "%s" "${VERSION:-}"' 2>/dev/null | tr -d '\r' || true)
    MODEL=${MODEL:-unknown}
    DEVICE=${DEVICE:-unknown}
    PRODUCT=${PRODUCT:-unknown}
    RELEASE=${RELEASE:-unknown}
    SDK=${SDK:-unknown}
    FINGERPRINT=${FINGERPRINT:-unknown}
    BOARD=${BOARD:-unknown}
fi

KERNEL=$(run_sh 'uname -r' 2>/dev/null | tr -d '\r\n' || true)

find_goodix_i2c() {
    run_sh \
        'for d in /sys/bus/i2c/devices/*-*; do [ -r "$d/name" ] || continue; n=$(tr "A-Z" "a-z" < "$d/name" 2>/dev/null); case "$n" in gt9*|goodix*) basename "$d";; esac; done' \
        2>/dev/null | tr -d '\r' | awk 'NF' | sort -u
}

I2C_MATCHES=$(find_goodix_i2c || true)
I2C_COUNT=$(printf '%s\n' "$I2C_MATCHES" | awk 'NF { n++ } END { print n + 0 }')
[[ "$I2C_COUNT" -eq 1 ]] \
    || die "expected exactly one gt9xx Goodix I2C device, found $I2C_COUNT"

I2C_NAME=$(printf '%s\n' "$I2C_MATCHES" | awk 'NF { print; exit }')
BUS="${I2C_NAME%%-*}"
ADDR_RAW="${I2C_NAME#*-}"
[[ "$BUS" =~ ^[0-9]+$ ]] || die "invalid I2C bus from sysfs: $I2C_NAME"
[[ "$ADDR_RAW" =~ ^[0-9A-Fa-f]{4}$ ]] || die "invalid I2C address from sysfs: $I2C_NAME"
ADDR_NUM=$((16#$ADDR_RAW))
ADDR_HEX=$(printf '0x%02x' "$ADDR_NUM")

read_i2c_hex() {
    local length="$1"
    local reg_hi="$2"
    local reg_lo="$3"
    local out

    if ! out=$(run_priv \
        "i2ctransfer -f -y $BUS w2@$ADDR_HEX $reg_hi $reg_lo r${length}@$ADDR_HEX 2>/dev/null" \
        2>/dev/null | tr -d '\r\n'); then
        die "I2C read failed on bus $BUS, address $ADDR_HEX"
    fi
    printf '%s' "$out"
}

normalize_hex() {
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
            || die "$name contains an invalid byte token: $token"
    done
    printf '%s' "$normalized"
}

hex_le16() {
    local lo=${1#0x}
    local hi=${2#0x}
    printf '%d' $((16#$lo | (16#$hi << 8)))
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

INFO_HEX=$(normalize_hex "product-info" 11 "$(read_i2c_hex 11 0x81 0x40)")
IFS=' ' read -r -a INFO_BYTES <<< "$INFO_HEX"

[[ "${INFO_BYTES[0]}" == "0x39" && "${INFO_BYTES[1]}" == "0x31" \
   && "${INFO_BYTES[2]}" == "0x31" && "${INFO_BYTES[3]}" == "0x30" ]] \
    || die "chip does not report product ID 9110 (bytes: ${INFO_HEX})"

CFG_HEX=$(normalize_hex "config" 186 "$(read_i2c_hex 186 0x80 0x47)")
IFS=' ' read -r -a CFG_BYTES <<< "$CFG_HEX"

SUM=0
for ((i = 0; i < 184; i++)); do
    SUM=$(((SUM + 16#${CFG_BYTES[i]#0x}) & 255))
done
CALC_CHECKSUM=$(((~SUM + 1) & 255))
STORED_CHECKSUM=$((16#${CFG_BYTES[184]#0x}))
CONFIG_FRESH=$((16#${CFG_BYTES[185]#0x}))

[[ "$STORED_CHECKSUM" -eq "$CALC_CHECKSUM" ]] \
    || die "config checksum mismatch: stored=0x$(printf '%02X' "$STORED_CHECKSUM"), calculated=0x$(printf '%02X' "$CALC_CHECKSUM")"

X_MAX=$(hex_le16 "${CFG_BYTES[1]}" "${CFG_BYTES[2]}")
Y_MAX=$(hex_le16 "${CFG_BYTES[3]}" "${CFG_BYTES[4]}")
SWITCH1=$((16#${CFG_BYTES[6]#0x}))
X2Y=$(((SWITCH1 >> 3) & 1))
BYTE27=$((16#${CFG_BYTES[27]#0x}))
BYTE28=$((16#${CFG_BYTES[28]#0x}))
BYTE29=$((16#${CFG_BYTES[29]#0x}))
DRIVERS=$(((BYTE27 & 31) + (BYTE28 & 31)))
SENSORS=$(((BYTE29 & 15) + ((BYTE29 >> 4) & 15)))

VALIDATION="CLEAN_FACTORY_CANDIDATE"
REASONS=()

case "$SOURCE_OS" in
    android)
        if [[ "$RELEASE" != 12* ]]; then
            VALIDATION="NOT_SAFE_AS_DONOR"
            REASONS+=("Android release is '$RELEASE', expected factory Android 12")
        fi
        case "${MODEL}:${DEVICE}" in
            22011211C:*|TVI2340R:*|rk3588_really:*|rk3588_s:*)
                ;;
            *)
                VALIDATION="NOT_SAFE_AS_DONOR"
                REASONS+=("unexpected Android product identity: model='$MODEL' device='$DEVICE'")
                ;;
        esac
        ;;
    linux)
        MODEL_LC=$(printf '%s' "$MODEL" | tr 'A-Z' 'a-z')
        DEVICE_LC=$(printf '%s' "$DEVICE" | tr 'A-Z' 'a-z')
        if [[ "$MODEL_LC" != *tvi2340r* && "$DEVICE_LC" != *tvi2340r* ]]; then
            VALIDATION="NOT_SAFE_AS_DONOR"
            REASONS+=("Linux device tree does not identify TVI2340R: model='$MODEL' compatible='$DEVICE'")
        fi
        ;;
    *)
        VALIDATION="NOT_SAFE_AS_DONOR"
        REASONS+=("unable to identify source OS")
        ;;
esac

if [[ "$X_MAX" -ne 1080 || "$Y_MAX" -ne 1920 ]]; then
    VALIDATION="NOT_SAFE_AS_DONOR"
    REASONS+=("config output range is ${X_MAX}x${Y_MAX}, expected 1080x1920 (likely overwritten by a generic config)")
fi

if [[ "$CONFIG_FRESH" -ne 0 ]]; then
    VALIDATION="NOT_SAFE_AS_DONOR"
    REASONS+=("Config_Fresh is 0x$(printf '%02X' "$CONFIG_FRESH"), expected 0x00 on an idle stock unit")
fi

CONFIG_CANONICAL_SHA256=$(printf '%s' "$CFG_HEX" | sha256_stdin)
KNOWN_RECONSTRUCTED_SHA256="1b8e0652ede819a8948ff800003fb716945c64d35ea5e33d5b9b0f74e42320cc"
if [[ "$CONFIG_CANONICAL_SHA256" == "$KNOWN_RECONSTRUCTED_SHA256" ]]; then
    VALIDATION="NOT_SAFE_AS_DONOR"
    REASONS+=("configuration matches the project's reconstructed config, not an original factory config")
fi

mkdir -p "$OUTPUT_ROOT"
SAFE_LABEL=$(printf '%s' "$TARGET_LABEL" | sed 's/[^A-Za-z0-9._-]/_/g')
EXPORT_DIR="$OUTPUT_ROOT/gt9110-export-${SAFE_LABEL}-$(date +%Y%m%d-%H%M%S)"
[[ ! -e "$EXPORT_DIR" ]] || die "output directory already exists: $EXPORT_DIR"
mkdir -p "$EXPORT_DIR"
chmod 700 "$EXPORT_DIR"

printf '%s\n' "$INFO_HEX" > "$EXPORT_DIR/gt9110-product-info.hex"
printf '%s\n' "$CFG_HEX" > "$EXPORT_DIR/gt9110-config.hex"

if [[ "$SOURCE_OS" == "android" ]]; then
    run_sh 'dumpsys input' 2>/dev/null | tr -d '\r' | \
        awk '/goodix-ts/ { show=1; lines=0 } show { print; lines++ } lines >= 70 { show=0 }' \
        > "$EXPORT_DIR/source-input-goodix.txt" || true
else
    run_sh 'grep -A5 -i goodix /proc/bus/input/devices 2>/dev/null' \
        > "$EXPORT_DIR/source-input-goodix.txt" 2>/dev/null || true
fi

CONFIG_SHA256=$(sha256_file "$EXPORT_DIR/gt9110-config.hex")
INFO_SHA256=$(sha256_file "$EXPORT_DIR/gt9110-product-info.hex")
REASON_TEXT="none"
if ((${#REASONS[@]})); then
    REASON_TEXT=$(IFS=';'; printf '%s' "${REASONS[*]}")
fi

{
    printf 'FORMAT=really-gt9110-export-v2\n'
    printf 'EXPORT_MODE=READ_ONLY\n'
    printf 'TIMESTAMP_UTC=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'TRANSPORT=%s\n' "$TRANSPORT"
    printf 'SOURCE_OS=%s\n' "$SOURCE_OS"
    printf 'MODEL=%s\n' "$MODEL"
    printf 'DEVICE=%s\n' "$DEVICE"
    printf 'PRODUCT=%s\n' "$PRODUCT"
    printf 'RELEASE=%s\n' "$RELEASE"
    printf 'SDK_OR_UNAME=%s\n' "$SDK"
    printf 'BUILD_OR_VERSION=%s\n' "$FINGERPRINT"
    printf 'BOARD_PLATFORM=%s\n' "$BOARD"
    printf 'KERNEL_RELEASE=%s\n' "$KERNEL"
    if [[ "$SOURCE_OS" == "android" ]]; then
        printf 'ANDROID_RELEASE=%s\n' "$ANDROID_RELEASE"
        printf 'ANDROID_SDK=%s\n' "$ANDROID_SDK"
        printf 'ANDROID_BUILD_FINGERPRINT=%s\n' "$ANDROID_FINGERPRINT"
    else
        printf 'LINUX_OS_NAME=%s\n' "$LINUX_OS_NAME"
        printf 'LINUX_OS_VERSION=%s\n' "$LINUX_OS_VERSION"
    fi
    printf 'I2C_DEVICE=%s\n' "$I2C_NAME"
    printf 'I2C_BUS=%s\n' "$BUS"
    printf 'I2C_ADDRESS=%s\n' "$ADDR_HEX"
    printf 'CHIP_PRODUCT_ID=9110\n'
    printf 'PRODUCT_INFO_HEX=%s\n' "$INFO_HEX"
    printf 'CONFIG_BYTES=186\n'
    printf 'CONFIG_X_OUTPUT_MAX=%s\n' "$X_MAX"
    printf 'CONFIG_Y_OUTPUT_MAX=%s\n' "$Y_MAX"
    printf 'CONFIG_MODULE_SWITCH1=0x%02X\n' "$SWITCH1"
    printf 'CONFIG_X2Y=%s\n' "$X2Y"
    printf 'CONFIG_DRIVER_CHANNELS=%s\n' "$DRIVERS"
    printf 'CONFIG_SENSOR_CHANNELS=%s\n' "$SENSORS"
    printf 'CONFIG_CHECKSUM=0x%02X\n' "$STORED_CHECKSUM"
    printf 'CONFIG_FRESH=0x%02X\n' "$CONFIG_FRESH"
    printf 'CONFIG_SHA256=%s\n' "$CONFIG_SHA256"
    printf 'CONFIG_CANONICAL_SHA256=%s\n' "$CONFIG_CANONICAL_SHA256"
    printf 'PRODUCT_INFO_SHA256=%s\n' "$INFO_SHA256"
    printf 'VALIDATION=%s\n' "$VALIDATION"
    printf 'VALIDATION_REASONS=%s\n' "$REASON_TEXT"
} > "$EXPORT_DIR/metadata.txt"

{
    printf '%s  gt9110-config.hex\n' "$CONFIG_SHA256"
    printf '%s  gt9110-product-info.hex\n' "$INFO_SHA256"
} > "$EXPORT_DIR/SHA256SUMS"

cat > "$EXPORT_DIR/README.txt" <<'EOF'
READ-ONLY GT9110 EXPORT

This bundle was created without writing to the touch controller.

Send these files together to the receiving maintainer:
  - metadata.txt
  - gt9110-config.hex
  - SHA256SUMS

Only a bundle whose metadata says:
  VALIDATION=CLEAN_FACTORY_CANDIDATE
may be considered as a donor for restoring another TVI2340R.

The source may be factory Android 12 or Armbian/Linux, provided the hardware
is confirmed as TVI2340R. Do not use a bundle from a device that has run the
Android 16 test image, whose config matches the reconstructed project config,
or whose config reports 1920x1200 / 1920x1080.
EOF

note "EXPORT_DIR=$EXPORT_DIR"
note "SOURCE_OS=$SOURCE_OS TRANSPORT=$TRANSPORT"
note "VALIDATION=$VALIDATION"
note "REASON=$REASON_TEXT"
note "CONFIG=186 bytes ${X_MAX}x${Y_MAX} drivers=${DRIVERS} sensors=${SENSORS} checksum=0x$(printf '%02X' "$STORED_CHECKSUM")"
note "CONFIG_SHA256=$CONFIG_SHA256"
note "READ-ONLY EXPORT COMPLETE: no configuration bytes were written to the chip."

if [[ "$VALIDATION" != "CLEAN_FACTORY_CANDIDATE" ]]; then
    exit 2
fi
