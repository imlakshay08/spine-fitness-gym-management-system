# Biometric bridge — gym laptop setup

The scripts here run on the gym's Windows laptop. They talk to the ZKTeco
device over the local network and to the Rails app over HTTPS.

## No real values live in this folder

Device IP, device serial, the Rails URL and the API token used to be written
directly into these files, which put the gym's hardware details in a public
repository. They now come from `config_local.py`, which is gitignored.

## First-time setup on the laptop

```bash
cd biometric_bridge
pip install -r requirements.txt
copy config.example.py config_local.py     # then edit it
```

Fill in `config_local.py`:

| Setting | Value |
|---|---|
| `DEVICE_IP` | the biometric device's address on the gym LAN |
| `DEVICE_SN` | the device serial (`conn.get_serialnumber()`) |
| `RAILS_API_BASE` | `https://spine-fitness.com` |
| `COMP_CODE` | `SF` |
| `BIOMETRIC_API_TOKEN` | the same value as `BIOMETRIC_API_TOKEN` in Railway |

Every setting can also come from an environment variable of the same name,
which takes precedence — useful if the bridge is ever run from a service
manager or a scheduled task instead of the startup shortcut.

## Checking it works

```bash
python check_rails.py     # can we reach Rails, and is the token accepted?
python test_access.py     # can we reach the device, and who is enrolled?
python bridge.py          # the real thing
```

`bridge.py` refuses to start with settings missing, and prints a warning if
`BIOMETRIC_API_TOKEN` is blank — that only works while Rails is still in
soft-enforce mode.

## The token

Every request to Rails now sends `Authorization: Bearer <BIOMETRIC_API_TOKEN>`.

Rails enforces it: `BIOMETRIC_AUTH_ENFORCE=true` has been on since
2026-12-19, so a laptop without the right token is refused (401).

## How it runs on the gym laptop

The live copy is `C:\Users\Admin\Desktop\biometric_bridge_v2`. Nobody should
need to touch it; it is meant to recover on its own.

| Piece | What it does |
|---|---|
| `start_bridge.vbs` (Startup folder) | starts `bridge.py` and `enroll_api.py` hidden when someone logs in |
| `SpineBridge_Watchdog` scheduled task | runs `watchdog.ps1` one minute after power-on **before anyone logs in** (S4U logon, no stored password) and every 2 minutes after |
| `watchdog.ps1` | starts `bridge.py` / `enroll_api.py` **only if missing**. Never stops a running one (a kill mid-sync could leave the device locked) and never talks to the device. A program that keeps dying is retried after 2, 5, 10, then 15 minutes. Log: `logs\watchdog.log` |
| one-copy guard | `bridge.py` holds `127.0.0.1:5059` while it runs, so a second copy exits at once; `enroll_api.py` can't take port 5000 twice |
| `logs\bridge.log`, `logs\enroll_api.log` | rotating logs (5 MB × 5) |

`bridge.py` exits when it loses the device connection; the watchdog is what
brings it back. After a restart it replays today's punches, so live entries
lag for a couple of minutes.

Windows settings on that laptop (set 2026-12-19): sleep / hibernate never,
lid close does nothing, unattended-sleep timeout off, Windows Update active
hours 05:00–23:00 (it only restarts outside gym hours), Wi-Fi adapter not
allowed to power off. The gym Wi-Fi profile is for all users and connects at
the login screen.

Known and accepted: the once-a-minute sync and a finger enrolment don't
coordinate, so an enrolment that overlaps a sync may need to be retried.

Remote access for maintenance: SSH (key only, LAN only) — `ssh Admin@<laptop LAN address>`.
