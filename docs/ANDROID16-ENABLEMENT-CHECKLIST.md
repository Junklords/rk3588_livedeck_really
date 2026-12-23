# Android 16 enablement checklist

Date: 2026-12-23

This checklist records the current bring-up state for Really TVI2340R on
Android 16. It is based on read-only runtime inspection and the current board
source. No audio was played while collecting this information.

## Device baseline

| Item | Status |
|---|---|
| Product | Really TVI2340R |
| SoC | Rockchip RK3588 |
| Android | 16, API 36 |
| Kernel | 6.12.81 #6 |
| Boot slot | `_a` |
| Boot state | `sys.boot_completed=1` |

## Hardware checklist

| Feature | Status | Evidence / notes |
|---|---|---|
| Display | Enabled | LVDS panel is active at 1920x1080, 60 Hz. HWC reports a connected `LVDS-1` and active mode 0. |
| Display composition | Enabled | SurfaceFlinger uses HWC2 and GPU composition. AFBC layers are present. |
| Touch | Enabled | GT9110 final factory baseline is active. Input range is `0..1080 × 0..1920`. |
| Touch latency | Validated | Continuous movement showed 19.3–19.6 ms report intervals with no gaps of 30 ms or longer. |
| Audio output | Enabled | ES8388 is registered as card 2. `i2s1_mclkout_to_io` is enabled at 12.288 MHz. |
| Audio playback | User-validated | User confirms normal audible output. No test tone was played while writing this checklist. |
| Audio volume | Conservative baseline | `PCM Volume=192`, `Output2 Volume=32`, default media volume 12/25. |
| PDM microphone | Registered | `rockchippdmmica` is present as card 1. Not separately validated in this checklist. |
| HDMI input | Registered | `rockchiphdmiin` is present as card 0. V4L2 exposes `stream_hdmirx`. |
| Video decode | User-validated | `vendor.codec2-rockchip` is running. Hardware decoders include H.263, AV1, AVC, AVS2, HEVC, M4V, MPEG2, VP8, and VP9. |
| Video encode | Available | Hardware encoders include AVC and HEVC. |
| GPU | Enabled | Mali GPU is active through DRM render nodes and SurfaceFlinger. |
| NPU | Enabled | RKNPU driver v0.9.8 is loaded. Runtime load is currently 0%. |
| Wi-Fi | Enabled and connected | AP6275P Wi-Fi is up; current connection is 802.11ax. |
| Bluetooth | Enabled | Adapter state is ON. No profile connection is active. |
| Ethernet | Enabled in DTS | `eth0` exists but currently has no carrier. |
| USB device mode | Enabled | USB ADB and MTP are active. |
| USB host mode | Enabled | External UVC camera is enumerated on the USB host bus. |
| Camera | Present | External QHD UVC camera is available through the external camera HAL. |
| RTC | Enabled in DTS | HYM8563 is enabled in the board tree. Runtime timekeeping was not separately validated. |
| Accelerometer | Enabled | One hardware accelerometer is registered and active. |
| Backlight | Enabled | PWM backlight is enabled. |
| Battery | Not present | This is a mains-powered live-streaming box. Battery service reports no battery. |
| Thermal | Enabled | SoC, CPU, GPU, and NPU thermal zones are present. |
| Storage | Enabled | `/data` is mounted as F2FS. Userdata remains intact. |

## Software checklist

| Feature | Status | Evidence / notes |
|---|---|---|
| Android 16 boot | Enabled | System reaches `sys.boot_completed=1`. |
| ADB | Enabled | USB ADB is connected. |
| MTP | Enabled | USB current function is MTP. |
| Codec2 service | Enabled | `vendor.codec2-rockchip` is running. |
| Software codecs | Enabled | `media.swcodec` is running. |
| Camera HAL | Enabled | External camera provider is active. |
| Wi-Fi service | Enabled | Connectivity reports a validated Wi-Fi network. |
| Bluetooth service | Enabled | Bluetooth adapter state is ON. |
| Freeform window support | Available | Android feature `android.software.freeform_window_management` is present. |
| Multi-touch | Available | Android feature `android.hardware.touchscreen.multitouch` is present. |
| Vulkan | Available | Vulkan compute and version features are reported. |
| OpenGL ES | Enabled | GLES 3.2 feature is reported. |
| Sensor service | Enabled | Accelerometer is active. |
| Secure lock screen | Available | Android feature is present. |
| File-based encryption | Enabled | Android feature is present. |

## Current observations

- Hardware video decode and audible output are both confirmed as working by
  the user.
- No audio test was performed while collecting this checklist.
- HDMI input and PDM microphone are registered but not separately validated
  in this runtime check.
- Ethernet is enabled in the device tree but no cable is currently connected.
- External camera is present but no camera application was opened during this
  inspection.

## Read-only verification commands

These commands were used to collect the current state:

```bash
adb shell getprop sys.boot_completed
adb shell cat /proc/asound/cards
adb shell dumpsys audio
adb shell dumpsys media.audio_flinger
adb shell dumpsys media.player
adb shell dumpsys SurfaceFlinger
adb shell dumpsys connectivity
adb shell dumpsys bluetooth_manager
adb shell dumpsys sensorservice
adb shell dumpsys usb
adb shell pm list features
```

The checklist intentionally avoids recording local network addresses, SSIDs,
serial numbers, or other machine-specific identifiers.
