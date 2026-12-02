# Phone Link droplet for Droppy

A Droppy **Droplet** companion for [Phone Link for macOS](https://github.com/shantanunautiyal/phone-link):

- a **shelf widget** that shows whether Phone Link is running and opens it;
- **phone notifications in Droppy's banner stack** — new phone notifications appear as Droppy
  notifications (with Reply/action buttons that act on the phone), while Phone Link is running;
- a **settings pane** (Droppy → Settings → Phone Link) that shows the app's status and explains the droplet's scope;
- **MCP tools** that AI apps (Claude, Cursor, Codex) using Droppy's MCP server can call:
  app/phone status, device info and status, notifications (list/reply/dismiss/action/clear),
  controls (Do Not Disturb, ringer, ring my phone, stop ringing), screen mirroring sessions, refresh.

Built with [DroppyKit](https://getdroppy.app/docs/droppykit). The manifest declares
`shelf-widget` + `settings-pane` surfaces and `shelf-read`, `network-client`, `notch-banner`
capabilities (`minAPI` 1.23.0).

## How it talks to Phone Link

The droplet connects to a small loopback **bridge** the Phone Link app runs while it is open
(`127.0.0.1`, random port, token from `/tmp/phonelink_bridge.json`). When Phone Link isn't running,
the phone-data tools answer with a clear error (the shelf widget and launch tool still work).

## Build

You need the SDK scripts on your PATH and Xcode 26 / Swift 6.2:

```bash
git clone https://gitlab.com/droppyformac1/droppykit.git
export PATH="$PWD/droppykit/Scripts:$PATH"

cd droplets/phonelink
droppykit run       # harness: the real Settings panel with this droplet
droppykit build     # produces PhoneLinkDroplet.droplet
droppykit validate
droppykit submit    # when ready: opens a Store merge request
```

The icon is the Phone Link app icon (Icon Composer document); the creator avatar is `Assets/Creator.png`.

## The MCP tools

| Tool | What it does |
| --- | --- |
| `droplet_phonelink_status` | Is Phone Link running, and is the phone connected? |
| `droplet_phonelink_app_info` | Installed? version, path, running |
| `droplet_phonelink_launch` | Opens the Phone Link app |
| `droplet_phonelink_device_info` | Linked phone: id, name, model, OS, connected |
| `droplet_phonelink_device_status` | Battery, Wi-Fi/cellular, Bluetooth, DND, ringer |
| `droplet_phonelink_notifications_list` | The phone's current notifications |
| `droplet_phonelink_notifications_reply` | Reply to a notification |
| `droplet_phonelink_notifications_dismiss` | Dismiss a notification |
| `droplet_phonelink_notifications_action` | Press a notification action button |
| `droplet_phonelink_notifications_clear` | Clear all phone notifications |
| `droplet_phonelink_control_dnd_toggle` | Toggle Do Not Disturb |
| `droplet_phonelink_control_ringer_cycle` | Cycle ringer mode |
| `droplet_phonelink_control_ring_my_phone` | Ring the phone |
| `droplet_phonelink_control_stop_ringing` | Stop ringing |
| `droplet_phonelink_mirror_status` | Screen mirroring sessions |
| `droplet_phonelink_mirror_close` | Close a mirroring session |
| `droplet_phonelink_refresh` | Ask Phone Link to refresh the session |

They run inside Droppy, so nothing reaches an AI app until the user enables Droppy's MCP droplet and
approves the app (Settings › Droplet Store › MCP).

## Scope

Phone-data tools need the Phone Link app running and its local bridge up. For a standalone MCP server
that does not need Droppy (and talks to the same engine), use `phonelink-mcp` in this repository
(`engine/src/bin/phonelink-mcp`).
