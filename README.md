# Wemo Revival

Control Wemo switches and dimmers over home Wi-Fi without a Wemo account or cloud service.

- **[iPhone app](ios/README.md)** — Control lights directly from your phone. No running Mac required.
- **[Web dashboard](docs/dashboard.md)** — Add scenes, timers, daily schedules, and a local REST API.

![Dashboard with fictional switches and dimmers](docs/dashboard.png)

## Run the dashboard

From the project folder with Python 3.12 installed, choose your platform.

**macOS**

```sh
python3.12 -m venv .venv
source .venv/bin/activate
```

**Windows PowerShell** (dependency check passed on x64, runtime unverified)

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
```

**Then on either platform**

```sh
python -m pip install -r requirements.txt
python run.py
```

Open [localhost:8000](http://localhost:8000) to discover lights in **read-only mode**. To control them, stop the server with Ctrl+C and restart with `python run.py --control`.

Keep the server on loopback. Wemo uses unencrypted HTTP, so use a trusted network.

[Hardware compatibility](docs/compatibility.md) · [Dashboard guide](docs/dashboard.md) · [Experimental Wi-Fi setup](docs/dashboard.md#add-a-spare-device) · [MIT license](LICENSE)

Independent community project. Not affiliated with or endorsed by Belkin. Wemo and Belkin are trademarks of their respective owners.
