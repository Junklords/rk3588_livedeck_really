# Really ES8388 I2S1 MCLK-to-IO fix

Date: 2026-12-23

## Root cause

The ES8388 codec is on I2C3 at address `0x11` and receives MCLK through I2S1:

```text
I2S1_8CH_MCLKOUT -> mclkout_i2s1 -> i2s1_mclkout_to_io -> ES8388 MCLK
```

The old DTS referenced only the CRU parent clock:

```dts
clocks = <&cru I2S1_8CH_MCLKOUT>;
assigned-clocks = <&cru I2S1_8CH_MCLKOUT>;
```

That configures the internal clock rate but does not enable the MCLK-to-IO
gate. When `i2s1_mclkout_to_io` is disabled, ES8388 has no external MCLK and
Android produces no sound.

## Fix

Consume the IO gate directly:

```dts
clocks = <&mclkout_i2s1>;
assigned-clocks = <&mclkout_i2s1>;
assigned-clock-rates = <12288000>;
```

This keeps `CLK_SET_RATE_PARENT` propagation while making the codec a
consumer of `i2s1_mclkout_to_io`.

## Runtime validation

```text
i2s1_mclkout_to_io = enable 1, rate 12288000
consumer           = 3-0011 (ES8388)
sound card         = card 2, rockchipes8388
```

## Conservative volume adjustment

To avoid overdriving the speaker amplifier:

```text
PCM Volume       = 192 192  (0 dB digital)
Output2 Volume   = 32 32    (about +2 dB; maximum is +6 dB)
STREAM_MUSIC     = 12/25
```

If more gain is required, test `Output2=33` or media volume 13 before using
the maximum output volume of 36.

The current mixer map is stored in:

```text
android16/audio/mixer_paths_es8388.xml
```
