# Phone Link droplet for Droppy

A Droppy **Droplet** companion for [Phone Link for macOS](https://github.com/shantanunautiyal/phone-link):

- a **shelf widget** that shows whether Phone Link is running and opens it;
- **MCP tools** (`droplet_phonelink_status`, `droplet_phonelink_launch`) that AI apps (Claude,
  Cursor, Codex) using Droppy's MCP server can call.

Built with [DroppyKit](https://getdroppy.app/docs/droppykit). The public surface and the manifest
(`droplet.json`) agree: `shelf-widget` + `shelf-read` and `MCPToolProviding` (which asks for
`minAPI` 1.21.0).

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

**Missing assets.** `droplet.json` names `PhoneLink.icon` (an Icon Composer document) and
`Creator.png` (the creator avatar). The Store designs the icon; the scaffold's placeholders come from
`droppykit new phonelink --name "Phone Link"` — copy the generated `PhoneLink.icon` / `Creator.png`
(and `CHANGELOG.md` / `LICENSE`) into this folder before building or submitting.

## The MCP tools

| Tool | What it does |
| --- | --- |
| `droplet_phonelink_status` | Returns JSON: `{"running": bool, "bundleIdentifier": "dev.nlog.PhoneLink"}` |
| `droplet_phonelink_launch` | Opens the Phone Link app; returns `{"launched": true}` or an error |

They run inside Droppy, so nothing reaches an AI app until the user enables Droppy's MCP droplet and
approves the app (Settings › Droplet Store › MCP).

## Scope

This droplet is deliberately read-only about the phone: it tells you whether Phone Link is running and
launches it. For full phone data and actions (notifications, SMS, calls, contacts, photos, device
status), use the engine's own MCP server in this repository — `phonelink-mcp` (`engine/src/bin/
phonelink-mcp`), which drives the same engine the app links.
