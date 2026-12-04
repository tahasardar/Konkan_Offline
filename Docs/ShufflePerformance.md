# Shuffle performance fix — 10 November 2026

The shuffle retains its twenty paper layers, riffle/bridge poses, timing, paired card-back artwork, and path to the stock. The fix rasterizes each themed back once per display density, draws a compact curved mesh instead of 640 nested clipped card symbols per frame, caches rotation/outline data, and tiles the unchanged felt grain from one 120-point texture. Collection now uses explicit interpolated progress for its 480ms slide instead of resuming a paused animation timeline.

## Measured comparison

Actual Instruments **Animation Hitches** capture, Debug, four-player real-table probe, 1180×815pt content, 2× Retina display. Splash/menu/audio are bypassed for both runs. This is a local Mac comparison, not a promise of the same frame rate on every device.

| Stage | Before hitches | After hitches | Before hitch time | After hitch time | Before surface presentations/s | After surface presentations/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| shuffling | 68 | 0 | 1516.7 ms | 0.0 ms | 31.73 | 58.06 |
| dealing | 129 | 2 | 2183.4 ms | 33.3 ms | 50.96 | 59.18 |
| collecting | 1 | 0 | 16.7 ms | 0.0 ms | 57.95 | 58.71 |

The final collection presents continuously through 534ms of its 562ms stage, with a maximum internal presentation gap of 16.667ms. The former early freeze is gone. Main-runloop display-link callbacks remain about 60Hz through all active stages, with no callback gap over 50ms.

Surface presentations count compositor swaps, not necessarily unique visual changes. Callback delivery is a separate metric and must not be called rendered FPS. Raw traces and callback JSON were compared with aligned monotonic clocks.

Visual checks at 2× covered split, riffle, bridge, and final poses with classic and club backs. Artwork, rounded card edges, and deck bounds remain intact. Felt checks at 1×/2×/3× preserve the weave phase with only 1/255 alpha-rounding differences and no tile seams.

## Reproduce

```sh
./Scripts/benchmark-deal.sh --trace
```

Keep the probe visible on the same display, avoid concurrent builds, and compare repeated runs. Artifacts are isolated under `.build/deal-benchmark`; its separate settings domain does not change the real game's preferences. See `./Scripts/benchmark-deal.sh --help` for build-product reuse and window options.

The benchmark is macOS-only. Both the Mac and iOS Simulator targets are compiled, while real iPhone/Android device performance requires separate on-device measurement. No game rules were changed.
