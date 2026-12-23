# Really TVI2340R GT9110 final baseline

Date: 2026-12-23

This is the current authoritative GT9110 touch baseline for Really TVI2340R
on Android 16.

## Final configuration

| Item | Value |
|---|---|
| Touch controller | Goodix GT9110P, I2C4, address `0x14` |
| Panel orientation | Portrait, `1080x1920` |
| Android kernel | `6.12.81+ #5` |
| NVRAM version / checksum | `0x49` / `0xE7` |
| Sensor channels | 23 |
| Driver channels | 41, ascending `0..25, 27..41` |
| Stretch | Off |
| Stylus priority | Off |
| Refresh rate | 5 |
| FreqA / FreqB | 25 / 22 |
| Bit frequency | 3090 |
| Tx gain | `0x01` |

The 186-byte canonical configuration is stored in:

```text
android16/touch/GT9110P_1080x1920.cfg
```

Relative to the original factory donor, only three bytes differ:

```text
byte[0]   Config_Version : 0x41 -> 0x49
byte[184] Checksum       : 0xEF -> 0xE7
byte[185] Config_Fresh   : 0x00 -> 0x01
```

The operating version is changed to `0x49` because the current controller
rejects the original `0x41` submission. The version number is not a tuning
parameter.

## Device-tree mapping

The Goodix node keeps only:

```dts
max-x = <1080>;
max-y = <1920>;
goodix,finger-only-mode;
tp-size = <9110>;
```

Remove all of these legacy compensation properties:

```text
touchscreen-inverted-x
touchscreen-inverted-y
touchscreen-swapped-x-y
touchscreen-min-x
touchscreen-min-y
touchscreen-size-x
touchscreen-size-y
```

The original 23-sensor / 41-driver matrix already outputs portrait
`1080x1920` coordinates. The old inverted-y and min/size properties were
only compensations for a reconstructed 24-sensor / reversed-driver matrix.

## Validation

Observed runtime values:

```text
ABS_MT_POSITION_X = 0..1080
ABS_MT_POSITION_Y = 0..1920
Config_Version    = 0x49
Checksum          = 0xE7
Config_Fresh      = 0x00
Sensors           = 23
Drivers           = 41
```

Continuous movement produced `19.3–19.6 ms` report intervals with no gaps of
`30 ms` or longer. Measured coverage reached approximately:

```text
X = 16..1067
Y = 33..1912
```

## Safety rules

1. Keep `CONFIG_TOUCHSCREEN_GT9XX_DRIVER_SEND_CFG` disabled.
2. Always export the current 186-byte configuration before writing.
3. Never write a generic GT9110 configuration to this controller.
4. If direction is wrong after a matrix change, fix the board DTS first.
5. Only roll back the full NVRAM matrix after proving the matrix itself is
   unusable.

For a guarded restore workflow, see `tools/gt9110-restore-config.sh`.
