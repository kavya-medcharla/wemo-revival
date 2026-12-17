# Hardware compatibility

These are the device classes and firmware strings observed during local testing. All eight units responded to discovery and state reads. All three dimmers reported brightness.

| pyWeMo class | Units tested | Firmware | Verified readings |
| --- | ---: | --- | --- |
| `LightSwitchLongPress` | 5 | `WeMo_WW_2.00.11563.PVT-OWRT-LIGHTV2` | Power |
| `DimmerLongPress` | 1 | `WeMo_WW_2.00.11573.PVT-OWRT-Dimmer` | Power, brightness |
| `DimmerV2` | 2 | `WEMO_WW_2.00.20110904.PVT-RTOS-DimmerV2` | Power, brightness |

Manual on/off control and shared-light grouping were tested on real hardware. The table records read coverage for each family. Other firmware and retail models may behave differently. The Wi-Fi setup wizard has been tested with simulated responses only. Leave working devices paired.

## Tests

From the repository root, run the Python suite in the activated virtual environment and the Swift tests on macOS. Both use simulated devices.

```sh
python -m pytest -q
swiftc ios/Wemo.swift ios/Tests/Simulated.swift -o /tmp/revival-sim && /tmp/revival-sim
```

For a separate read-only Bonjour check on your own LAN, run

```sh
swiftc ios/Wemo.swift ios/Tests/ReadOnly.swift -o /tmp/revival-read && /tmp/revival-read
```

When reporting compatibility, share the device class, firmware and client. Remove serial numbers, device IDs, home network details and household names.
