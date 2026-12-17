# Dashboard and API guide

Start with the [installation instructions](../README.md#run-the-dashboard). Run commands from the project root.

## Read devices

```sh
curl -X POST http://localhost:8000/discover
curl http://localhost:8000/devices
curl "http://localhost:8000/devices/$DEVICE_ID/state"
```

Set DEVICE_ID to the returned id (UPnP UDN). Discovery replaces the in-memory inventory on success. A socket failure returns 503 and retains previous entries. Restarting clears inventory. GET refreshes state and may take time for unreachable devices. Ordinary switch states are 0 (off), 1 (on), or null (unknown). Other models may report additional values. Services are advertised capabilities, not proof each action works. Treat inventory as private because it contains names, LAN addresses and serial numbers.

PUT /devices/{device_id}/state takes a JSON boolean field named `on`. It returns 403 by default. Starting the server with WEMO_ALLOW_WRITES=1 enables writes for discovered pyWeMo Switch instances. A 502 can mean a write succeeded but verification failed. Read back before retrying. Tests use mocks only.

## Troubleshooting

pyWeMo sends SSDP M-SEARCH to 239.255.255.250 UDP port 1900 and reads device descriptions and SOAP services locally. It may skip failed sockets silently. After an empty scan this POC checks whether a discovery packet can be sent. A successful send cannot guarantee replies. Check macOS Local Network permissions or Windows Firewall permissions for Python on your trusted private network. Check VPN routing and Wi-Fi isolation.

The macOS shortcut `./run-local.sh` remains available. On Windows, if PowerShell blocks activation, run `.\.venv\Scripts\python.exe` in place of `python` without activating.

For a known switch IP from the router, replace the example address below. This skips multicast and looks up setup.xml on that host. The API reads WEMO_HOST at discovery time from its startup environment.

```sh
python discover.py --host 192.0.2.1

```

## Verify the running server

With the dashboard running, activate the virtual environment in a second terminal and run

```sh
python verify.py
```

This sends POST /discover, GET /devices and a GET for each device's state. It prints the inventory with the last readings to stdout. No PUT is sent. Use the full UDN in id to distinguish identically named switches across DHCP changes. Model number comes from setup.xml, separately from model name and description. Dimmers return brightness alongside state. A stored level can be nonzero while the switch is off. Missing readings are null. Long press reflects pyWeMo class support and does not inspect or modify automations.

## Home dashboard

Open [Home](http://127.0.0.1:8000/) after starting the server. Use `python run.py` for read-only access or `python run.py --control` to allow manual physical changes. Restart after code changes. No additional packages or frontend build are needed.

The dashboard discovers switches on first load. Refresh reads the known devices and Find devices scans the LAN again. Readings are snapshots. Duplicate names include the last six UDN characters. Expand Device details for the complete identifier, address and firmware. A toggle changes power immediately. Releasing a slider sends PUT /devices/{device_id}/brightness with an integer level from 1 to 100. Only powered-on dimmers accept brightness changes. Keep the unauthenticated server on loopback.

### Shared lights

For paired wall switches, copy [pairs.example.json](../pairs.example.json) to pairs.local.json, enter the two UDNs from discovery and set a display name for each pair. Restart the backend. Only group switches that operate the same light. The first reachable member receives the command. Conflicting readings disable the toggle. Without a local file, each switch has its own card. Phone groups and desktop groups are stored separately.

### Privacy

Keep your local files private. Git ignores pairs.local.json, routines.json, .private/, ios/Signing.local.xcconfig, Xcode user settings and signing profiles. Device inventories, screenshots and build output can reveal home and signing information. Never upload the entire working folder or force-add ignored files.

## Add a spare device

Setup is optional. Leave your current switches and Apple Home pairings alone. There is no reset action in this wizard. Physical provisioning has not been tested. The [pyWeMo setup guide](https://pypi.org/project/pywemo/) describes the local setup AP and device-specific limitations.

1. Start with an unpaired device already broadcasting its temporary Wi-Fi network. Stop the previous server and run `python run.py --setup`. Open or reload http://127.0.0.1:8000/ in the same computer's browser. This launcher disables ordinary switch writes. Both normal launch modes block provisioning.
2. Join the spare's temporary network in Wi-Fi settings. Keep the dashboard open. Click **Find setup device**. This POC requires a 10.22.22.x client address and a Wemo at 10.22.22.1 with WiFiSetup. Other setup addresses and HomeKit-only setup flows are unsupported.
3. Check the physical label and enter the full serial. Choose a visible 2.4 GHz WPA2/AES network and enter its 8–63 character passphrase. Use only a trusted device and setup network. A serial check is not cryptographic authentication. Avoid browser password saving, request recording or sharing network traces.
4. **Connect device** sends credentials via localhost to pyWeMo. The app clears the password field, stores no password on disk and suppresses pyWeMo logs in setup mode. The single-use setup token expires after five minutes. If the temporary Wi-Fi vanishes before confirmation, verify before trying again.
5. Manually rejoin home Wi-Fi. Click **Verify on home network**. The dashboard checks for the same UDN via SSDP. If absent, wait for DHCP and retry. After verification restart with `python run.py --control` or `python run.py` and reload the page. Inventory is in memory and rebuilt on discovery. Wi-Fi setup does not pair the device to Apple Home.

For tests without hardware run `python -m pytest -q`. The setup tests mock the network interface, Wemo responses and home discovery.

## Scenes, schedules and timers

<img src="docs/scene.png" width="310" alt="Movie night scene editor with the den on and kitchen off">

Choose **+ Scene**, name it, and set only the lights you want to change. Saving the scene leaves the lights alone. **Run scene** applies it. For timers and schedules, keep the computer awake and the control server running. The browser can close.

Restart with `python run.py --control` and reload the dashboard. Use one server process. The controls above Lights operate on discovered Wemo wall switches and dimmers. Smart plugs are excluded. Local pairs come from pairs.local.json. Each command targets at most one switch per light. Conflicting readings or unavailable targets are reported as unconfirmed.

- **All lights off** asks for confirmation, then turns off the displayed lighting circuits. It does not cancel future timers or schedules.
- **Scene** saves a named set of on/off choices. Select **Run scene** to apply it. Unselected lights and dimmer levels are left alone.
- **Timer** starts a one-time action 1–1440 minutes from now. Cancel it from its card.
- **Schedule** runs the selected actions daily at the computer's local time, starting with the next occurrence. Delete a schedule to stop it. To change a saved routine, delete and recreate it.

The server stores plans and last results in the ignored local file routines.json. No database or cloud service is needed. The browser can close. Keep the computer awake, on the LAN and running the control server. Read-only and setup modes do not run routines. Saved routines resume on control-mode startup. A missed daily time is skipped. A timer at least one minute overdue is marked missed. The dashboard checks active routine results roughly every ten seconds. Refresh to check current device readings. No schedules are installed on the switches.
