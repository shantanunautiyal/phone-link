//! `phonelink-mcp` — an MCP (Model Context Protocol) server over the Phone Link engine.
//!
//! Speaks MCP over stdio (Content-Length framed JSON-RPC 2.0). It drives the same engine the macOS
//! app links, with file-backed stand-ins for the OS edges (mirroring the `phonelink` CLI), so an AI
//! agent (Claude, Codex, Cursor, …) can read the phone's state and act on it: notifications, SMS,
//! calls, contacts, photos, device status and phone controls.
//!
//! Run it with the agent's MCP client, for example:
//!
//! ```text
//! claude mcp add --transport stdio phonelink -- engine/target/debug/phonelink-mcp [--state-dir …] [--data-dir …]
//! ```
//!
//! The server needs a signed-in, provisioned account and a selected phone in its state directory
//! (the app's own stores live in the Keychain; the CLI's and this server's live in files — see the
//! `phonelink` CLI). To start with a fresh state, sign in through the app, or run
//! `phonelink --state-dir <dir> enroll` once the app's web sign-in has stored a session.

mod store;

use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use serde_json::{Value, json};

use phonelink_engine::api::engine::Engine;
use phonelink_engine::api::events::{EngineEvent, EventSink};
use phonelink_engine::api::messaging::MessageTarget;
use phonelink_engine::edge::standins::{FixedLock, FixedReachability};
use phonelink_engine::edge::{HostInfo, LockState, SecureStore};
use phonelink_engine::engine::standins::{FixedPcStatus, PcState, RefusingPowerControl};
use phonelink_engine::engine::{FeatureEdges, StoreLocation, SystemNotification, SystemNotifier};

/// The MCP protocol version this server implements.
const MCP_VERSION: &str = "2025-03-26";

// ------------------------------------------------------------------------------------------------
// Edges
// ------------------------------------------------------------------------------------------------

/// The host name; the engine cuts it before its first `.`.
struct ProcessHost;

impl HostInfo for ProcessHost {
    fn host_name(&self) -> String {
        std::process::Command::new("hostname")
            .output()
            .ok()
            .and_then(|o| String::from_utf8(o.stdout).ok())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "phonelink-mcp".into())
    }

    fn region_code(&self) -> Option<String> {
        ["LC_ALL", "LANG"].iter().find_map(|var| {
            let value = std::env::var(var).ok()?;
            let region = value.split('.').next()?.split('_').nth(1)?;
            (region.len() == 2 && region.chars().all(|c| c.is_ascii_alphabetic())).then(|| region.to_ascii_uppercase())
        })
    }
}

/// Prints events to stderr; a web sign-in needs the app's web view and refuses here.
struct StderrEvents;

impl EventSink for StderrEvents {
    fn on_event(&self, event: EngineEvent) {
        match event {
            EngineEvent::WebSignInRequested { request_id, request } => {
                eprintln!("web sign-in requested ({request_id}): {} — needs the app's web view", request.url);
            }
            other => eprintln!("[event] {other:?}"),
        }
    }
}

/// The stand-in that prints the phone's system notifications to stderr.
struct StderrNotifier;

impl SystemNotifier for StderrNotifier {
    fn post(&self, n: SystemNotification) -> Result<(), phonelink_engine::edge::EdgeError> {
        let mode = if n.alert { "alert" } else { "silent" };
        let subtitle = n.subtitle.as_deref().map(|s| format!(" — {s}")).unwrap_or_default();
        eprintln!("[notify {mode}] {}: {}{} | {}", n.id, n.title, subtitle, n.body);
        Ok(())
    }

    fn withdraw(&self, ids: Vec<String>) -> Result<(), phonelink_engine::edge::EdgeError> {
        for id in ids {
            eprintln!("[notify withdraw] {id}");
        }
        Ok(())
    }

    fn is_authorized(&self) -> bool {
        true
    }
}

// ------------------------------------------------------------------------------------------------
// The server
// ------------------------------------------------------------------------------------------------

struct Server {
    engine: Arc<Engine>,
    store: Arc<store::FileStore>,
    started: AtomicBool,
}

impl Server {
    fn new(state_dir: PathBuf, data_dir: PathBuf) -> Result<Self, String> {
        let store = Arc::new(store::FileStore::open(&state_dir).map_err(|e| e.to_string())?);

        let mut features = FeatureEdges::stand_ins(StoreLocation::Directory(data_dir), Arc::new(StderrNotifier));
        features.pc_status = FixedPcStatus::new(PcState { failing: true, ..PcState::default() });
        features.pc_power = Arc::new(RefusingPowerControl);

        // `Engine::production` wires the event-driven web sign-in: the EventSink prints the URL,
        // and `web_sign_in_complete` resolves it with the JSON the sign-in page posts.
        let engine = Engine::production(
            store.clone(),
            Arc::new(FixedLock::new(LockState::Unlocked)),
            Arc::new(ProcessHost),
            Arc::new(FixedReachability::online()),
            Arc::new(StderrEvents),
            features,
        );

        Ok(Self { engine, store, started: AtomicBool::new(false) })
    }

    /// Ensures the engine is started (the full start sequence: relay, wake, connect).
    async fn ensure_started(&self) -> Result<Value, String> {
        if self.started.load(Ordering::Acquire) {
            return Ok(json!(null));
        }
        match self.engine.start().await {
            Ok(status) => {
                self.started.store(true, Ordering::Release);
                Ok(json!({
                    "own_device_id": status.own_device_id,
                    "phone_id": status.phone_id,
                    "phone_connected": status.phone_connected,
                    "needs_phone_selection": status.needs_phone_selection,
                }))
            }
            Err(e) => Err(format!("starting the engine: {e}")),
        }
    }
}

// ------------------------------------------------------------------------------------------------
// Tools
// ------------------------------------------------------------------------------------------------

fn arg_str(args: &Value, key: &str) -> Option<String> {
    args.get(key).and_then(Value::as_str).map(str::to_string)
}

fn arg_i64(args: &Value, key: &str) -> Option<i64> {
    args.get(key).and_then(Value::as_i64)
}

fn arg_u32(args: &Value, key: &str, default: u32) -> u32 {
    args.get(key).and_then(Value::as_u64).map(|v| v as u32).unwrap_or(default)
}

fn arg_strings(args: &Value, key: &str) -> Vec<String> {
    args.get(key)
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(Value::as_str).map(str::to_string).collect())
        .unwrap_or_default()
}

/// `feature_api_error` → a presentable string.
fn api_err(e: impl std::fmt::Display) -> String {
    e.to_string()
}

#[allow(clippy::too_many_lines)]
async fn call_tool(server: &Server, name: &str, args: &Value) -> Result<Value, String> {
    match name {
        "phone_status" => {
            server.ensure_started().await?;
            let status = server.engine.status();
            let mut out = json!({
                "own_device_id": status.own_device_id,
                "phone_id": status.phone_id,
                "phone_connected": status.phone_connected,
                "needs_phone_selection": status.needs_phone_selection,
            });
            if let Ok(info) = server.engine.clone().phone().info() {
                out["phone"] = json!({
                    "id": info.id,
                    "name": info.name,
                    "manufacturer": info.manufacturer,
                    "model": info.model,
                    "os_version": info.os_version,
                    "connected": info.connected,
                    "all_features_disabled": info.all_features_disabled,
                });
            }
            Ok(out)
        }
        "phones_list" => {
            server.ensure_started().await?;
            let phones = server.engine.clone().phone().phones().map_err(api_err)?;
            Ok(json!(
                phones
                    .iter()
                    .map(|p| json!({
                        "id": p.id,
                        "name": p.name,
                        "model": p.model,
                        "last_seen": p.last_seen,
                        "selected": p.selected,
                    }))
                    .collect::<Vec<_>>()
            ))
        }
        "select_phone" => {
            let id = arg_str(args, "phone_id").ok_or("phone_id is required")?;
            // Persist the selection, then restart the engine so it picks the phone up.
            server.store.store("app/selected-phone".into(), id.clone().into_bytes()).map_err(|e| e.to_string())?;
            if server.started.swap(false, Ordering::AcqRel) {
                server.engine.stop().await.map_err(|e| e.to_string())?;
            }
            server.ensure_started().await?;
            Ok(json!({ "selected": id }))
        }
        "notifications_list" => {
            server.ensure_started().await?;
            let limit = arg_u32(args, "limit", 50) as usize;
            let items = server.engine.clone().notifications().list().map_err(api_err)?;
            Ok(json!(items.into_iter().take(limit).map(|it| json!({
                "key": it.key,
                "app": it.app_name,
                "package": it.package_name,
                "title": it.title,
                "body": it.body,
                "conversation": it.conversation.iter().map(|l| match l {
                    phonelink_engine::api::notifications::NotificationLine::Sender { name } => json!({ "sender": name }),
                    phonelink_engine::api::notifications::NotificationLine::Message { text } => json!({ "message": text }),
                }).collect::<Vec<_>>(),
                "time_ms": it.time_ms,
                "pinned": it.pinned,
                "actions": it.actions.iter().map(|a| json!({ "name": a.name, "index": a.index })).collect::<Vec<_>>(),
                "reply_index": it.reply.as_ref().map(|r| r.index),
            })).collect::<Vec<_>>()))
        }
        "notifications_reply" => {
            server.ensure_started().await?;
            let key = arg_str(args, "key").ok_or("key is required")?;
            let text = arg_str(args, "text").ok_or("text is required")?;
            let index = arg_i64(args, "action_index").unwrap_or(0) as i32;
            server.engine.clone().notifications().reply(key, index, text).map_err(api_err)?;
            Ok(json!({ "sent": true }))
        }
        "notifications_action" => {
            server.ensure_started().await?;
            let key = arg_str(args, "key").ok_or("key is required")?;
            let index = arg_i64(args, "action_index").ok_or("action_index is required")? as i32;
            server.engine.clone().notifications().press_action(key, index).map_err(api_err)?;
            Ok(json!({ "pressed": true }))
        }
        "notifications_dismiss" => {
            server.ensure_started().await?;
            let key = arg_str(args, "key").ok_or("key is required")?;
            let outcome = server.engine.clone().notifications().dismiss(key).await.map_err(api_err)?;
            Ok(json!({ "outcome": format!("{outcome:?}") }))
        }
        "notifications_clear_all" => {
            server.ensure_started().await?;
            let outcome = server.engine.clone().notifications().clear_all().await.map_err(api_err)?;
            Ok(json!({ "outcome": format!("{outcome:?}") }))
        }
        "conversations_list" => {
            server.ensure_started().await?;
            let limit = arg_u32(args, "limit", 50) as usize;
            let convs = server.engine.clone().messaging().conversations().map_err(api_err)?;
            Ok(json!(convs.into_iter().take(limit).map(|c| json!({
                "thread_id": c.thread_id,
                "recipients": c.recipients.iter().map(|r| json!({ "address": r.address, "name": r.name })).collect::<Vec<_>>(),
                "is_group": c.is_group,
                "latest_ms": c.latest_ms,
                "preview": c.preview.as_ref().map(|p| p.body.clone()),
                "unread": c.unread,
                "muted": c.muted,
                "hidden": c.hidden,
                "can_reply": c.can_reply,
            })).collect::<Vec<_>>()))
        }
        "conversation_messages" => {
            server.ensure_started().await?;
            let thread_id = arg_i64(args, "thread_id").ok_or("thread_id is required")?;
            let limit = arg_u32(args, "limit", 100) as usize;
            let msgs = server.engine.clone().messaging().messages(thread_id).map_err(api_err)?;
            Ok(json!(
                msgs.into_iter()
                    .take(limit)
                    .map(|m| json!({
                        "id": m.id,
                        "kind": format!("{:?}", m.kind),
                        "timestamp_ms": m.timestamp_ms,
                        "incoming": m.incoming,
                        "sender": m.contact.name,
                        "address": m.contact.address,
                        "body": m.body,
                        "read": m.read,
                    }))
                    .collect::<Vec<_>>()
            ))
        }
        "send_message" => {
            server.ensure_started().await?;
            let text = arg_str(args, "text").ok_or("text is required")?;
            let target = match arg_i64(args, "thread_id") {
                Some(tid) => MessageTarget::Conversation { thread_id: tid },
                None => {
                    let recipients = arg_strings(args, "recipients");
                    if recipients.is_empty() {
                        return Err("either thread_id or recipients is required".into());
                    }
                    MessageTarget::NewConversation { recipients }
                }
            };
            let result = server.engine.clone().messaging().send(target, text, vec![]).await.map_err(api_err)?;
            Ok(json!({
                "send_id": result.send_id,
                "state": format!("{:?}", result.state),
                "outcome": format!("{:?}", result.outcome),
            }))
        }
        "contacts_search" => {
            server.ensure_started().await?;
            let query = arg_str(args, "query").ok_or("query is required")?;
            let limit = arg_u32(args, "limit", 20);
            let found = server.engine.clone().contacts().suggestions(query, limit).map_err(api_err)?;
            Ok(json!(
                found
                    .iter()
                    .map(|c| json!({
                        "contact_id": c.contact_id,
                        "name": c.name,
                        "number": c.number,
                        "label": c.label,
                    }))
                    .collect::<Vec<_>>()
            ))
        }
        "contacts_list" => {
            server.ensure_started().await?;
            let limit = arg_u32(args, "limit", 100) as usize;
            let all = server.engine.clone().contacts().list().map_err(api_err)?;
            Ok(json!(
                all.into_iter()
                    .take(limit)
                    .map(|c| json!({
                        "contact_id": c.contact_id,
                        "name": c.name,
                    }))
                    .collect::<Vec<_>>()
            ))
        }
        "calls_history" => {
            server.ensure_started().await?;
            let limit = arg_u32(args, "limit", 50) as usize;
            let items = server.engine.clone().calling().history().map_err(api_err)?;
            Ok(json!(
                items
                    .into_iter()
                    .take(limit)
                    .map(|c| json!({
                        "call_id": c.call_id,
                        "number": c.number,
                        "name": c.name,
                        "kind": format!("{:?}", c.kind),
                        "start_ms": c.start_ms,
                        "duration_secs": c.duration_secs,
                        "is_read": c.is_read,
                    }))
                    .collect::<Vec<_>>()
            ))
        }
        "photos_recent" => {
            server.ensure_started().await?;
            let limit = arg_u32(args, "limit", 50) as usize;
            let gallery = server.engine.clone().photos().gallery().map_err(api_err)?;
            Ok(json!(
                gallery
                    .into_iter()
                    .take(limit)
                    .map(|p| json!({
                        "id": p.id,
                        "name": p.name,
                        "taken_ms": p.taken_ms,
                        "mime_type": p.mime_type,
                        "width": p.width,
                        "height": p.height,
                        "size": p.size,
                    }))
                    .collect::<Vec<_>>()
            ))
        }
        "device_status" => {
            server.ensure_started().await?;
            let s = server.engine.clone().device_status().status().map_err(api_err)?;
            Ok(json!({
                "live": s.live,
                "battery": format!("{:?}", s.battery),
                "cellular": format!("{:?}", s.cellular),
                "wifi": format!("{:?}", s.wifi),
                "bluetooth": format!("{:?}", s.bluetooth),
                "mobile_data": s.mobile_data,
                "metered": s.metered,
                "do_not_disturb": format!("{:?}", s.do_not_disturb),
                "ringer": format!("{:?}", s.ringer),
                "ring_my_phone": format!("{:?}", s.ring_my_phone),
            }))
        }
        "toggle_do_not_disturb" => {
            server.ensure_started().await?;
            let outcome = server.engine.clone().device_status().toggle_do_not_disturb().map_err(api_err)?;
            Ok(json!({ "outcome": format!("{outcome:?}") }))
        }
        "cycle_ringer_mode" => {
            server.ensure_started().await?;
            let outcome = server.engine.clone().device_status().cycle_ringer_mode().map_err(api_err)?;
            Ok(json!({ "outcome": format!("{outcome:?}") }))
        }
        "ring_my_phone" => {
            server.ensure_started().await?;
            let outcome = server.engine.clone().device_status().ring_my_phone().map_err(api_err)?;
            Ok(json!({ "outcome": format!("{outcome:?}") }))
        }
        "stop_ringing" => {
            server.ensure_started().await?;
            let outcome = server.engine.clone().device_status().stop_ringing().map_err(api_err)?;
            Ok(json!({ "outcome": format!("{outcome:?}") }))
        }
        "refresh" => {
            server.ensure_started().await?;
            server.engine.refresh().map_err(|e| e.to_string())?;
            Ok(json!({ "refreshed": true }))
        }
        "web_sign_in_complete" => {
            let request_id = arg_str(args, "request_id").ok_or("request_id is required")?;
            let result_json = arg_str(args, "result_json").ok_or("result_json is required")?;
            server.engine.complete_web_sign_in(request_id, result_json);
            Ok(json!({ "complete": true }))
        }
        other => Err(format!("unknown tool {other:?}")),
    }
}

/// The tools this server offers: id, description and JSON Schema arguments.
#[allow(clippy::too_many_lines)]
fn tool_definitions() -> Vec<Value> {
    vec![
        json!({
            "name": "phone_status",
            "description": "The engine status and the selected phone: connection state, name, model, OS version.",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "phones_list",
            "description": "The account's linked phones, most recently seen first. Use select_phone to choose one.",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "select_phone",
            "description": "Select the phone the engine talks to (by dcgClientId from phones_list).",
            "inputSchema": {
                "type": "object",
                "properties": { "phone_id": { "type": "string", "description": "The phone's dcgClientId." } },
                "required": ["phone_id"],
            },
        }),
        json!({
            "name": "notifications_list",
            "description": "The phone's notifications, newest first. Each carries a key, app, title, body, actions and a reply index.",
            "inputSchema": {
                "type": "object",
                "properties": { "limit": { "type": "integer", "description": "How many to return (default 50)." } },
                "required": [],
            },
        }),
        json!({
            "name": "notifications_reply",
            "description": "Reply to a notification's inline reply box (SMS or messaging apps).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "key": { "type": "string", "description": "The notification's key from notifications_list." },
                    "text": { "type": "string", "description": "The reply text." },
                    "action_index": { "type": "integer", "description": "The reply action's index (default 0)." },
                },
                "required": ["key", "text"],
            },
        }),
        json!({
            "name": "notifications_action",
            "description": "Press one of a notification's action buttons.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "key": { "type": "string" },
                    "action_index": { "type": "integer", "description": "The action's index from notifications_list." },
                },
                "required": ["key", "action_index"],
            },
        }),
        json!({
            "name": "notifications_dismiss",
            "description": "Dismiss a notification on the phone.",
            "inputSchema": {
                "type": "object",
                "properties": { "key": { "type": "string" } },
                "required": ["key"],
            },
        }),
        json!({
            "name": "notifications_clear_all",
            "description": "Clear every notification on the phone.",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "conversations_list",
            "description": "The SMS/MMS/RCS conversations, newest first, with unread counts and previews.",
            "inputSchema": {
                "type": "object",
                "properties": { "limit": { "type": "integer", "description": "How many to return (default 50)." } },
                "required": [],
            },
        }),
        json!({
            "name": "conversation_messages",
            "description": "The messages of one conversation, oldest first.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "thread_id": { "type": "integer", "description": "The conversation's thread_id from conversations_list." },
                    "limit": { "type": "integer", "description": "How many to return (default 100)." },
                },
                "required": ["thread_id"],
            },
        }),
        json!({
            "name": "send_message",
            "description": "Send an SMS/MMS/RCS message: to a conversation (thread_id) or to new recipients (list of numbers).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "thread_id": { "type": "integer", "description": "Conversation to send into (overrides recipients)." },
                    "recipients": { "type": "array", "items": { "type": "string" }, "description": "Phone numbers for a new conversation." },
                    "text": { "type": "string" },
                },
                "required": ["text"],
            },
        }),
        json!({
            "name": "contacts_search",
            "description": "Search the phone's contacts by name or number.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "query": { "type": "string" },
                    "limit": { "type": "integer", "description": "How many to return (default 20)." },
                },
                "required": ["query"],
            },
        }),
        json!({
            "name": "contacts_list",
            "description": "The phone's contacts.",
            "inputSchema": {
                "type": "object",
                "properties": { "limit": { "type": "integer", "description": "How many to return (default 100)." } },
                "required": [],
            },
        }),
        json!({
            "name": "calls_history",
            "description": "The phone's recent calls: number, name, kind, time, duration.",
            "inputSchema": {
                "type": "object",
                "properties": { "limit": { "type": "integer", "description": "How many to return (default 50)." } },
                "required": [],
            },
        }),
        json!({
            "name": "photos_recent",
            "description": "The phone's most recent photos (metadata only).",
            "inputSchema": {
                "type": "object",
                "properties": { "limit": { "type": "integer", "description": "How many to return (default 50)." } },
                "required": [],
            },
        }),
        json!({
            "name": "device_status",
            "description": "The phone's battery, signal, Wi-Fi, Bluetooth, DND and ringer state.",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "toggle_do_not_disturb",
            "description": "Toggle the phone's Do Not Disturb.",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "cycle_ringer_mode",
            "description": "Cycle the phone's ringer mode (normal → vibrate → silent).",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "ring_my_phone",
            "description": "Ring the phone (for 20 seconds).",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "stop_ringing",
            "description": "Stop the phone's ring.",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "refresh",
            "description": "Force an immediate connect/refresh of the phone session.",
            "inputSchema": { "type": "object", "properties": {}, "required": [] },
        }),
        json!({
            "name": "web_sign_in_complete",
            "description": "Finish an interactive Microsoft account sign-in: pass the request_id and the JSON the sign-in page posted (printed by the server on stderr).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "request_id": { "type": "string" },
                    "result_json": { "type": "string", "description": "The JSON payload from the final sign-in page." },
                },
                "required": ["request_id", "result_json"],
            },
        }),
    ]
}

// ------------------------------------------------------------------------------------------------
// MCP stdio framing
// ------------------------------------------------------------------------------------------------

/// Reads one MCP message (Content-Length framed) from a blocking reader.
fn read_message_sync(reader: &mut dyn std::io::BufRead) -> Result<Option<Value>, String> {
    let mut content_length: Option<usize> = None;
    loop {
        let mut line = String::new();
        let n = reader.read_line(&mut line).map_err(|e| e.to_string())?;
        if n == 0 {
            return Ok(None); // EOF
        }
        let line = line.trim_end_matches(['\r', '\n']);
        if line.is_empty() {
            break;
        }
        if let Some(value) = line.strip_prefix("Content-Length:") {
            content_length = Some(value.trim().parse().map_err(|e| format!("bad Content-Length: {e}"))?);
        }
    }
    let len = content_length.ok_or("missing Content-Length")?;
    let mut buf = vec![0u8; len];
    reader.read_exact(&mut buf).map_err(|e| e.to_string())?;
    let msg = serde_json::from_slice(&buf).map_err(|e| format!("bad JSON: {e}"))?;
    Ok(Some(msg))
}

fn write_message_sync(writer: &mut dyn std::io::Write, msg: &Value) -> Result<(), String> {
    let body = serde_json::to_vec(msg).map_err(|e| e.to_string())?;
    let mut out = format!("Content-Length: {}\r\n\r\n", body.len()).into_bytes();
    out.extend_from_slice(&body);
    writer.write_all(&out).map_err(|e| e.to_string())?;
    writer.flush().map_err(|e| e.to_string())?;
    Ok(())
}

fn rpc_error(id: Option<Value>, code: i64, message: String) -> Value {
    let mut out = json!({ "jsonrpc": "2.0", "error": { "code": code, "message": message } });
    if let Some(id) = id {
        out["id"] = id;
    }
    out
}

#[tokio::main]
#[allow(clippy::too_many_lines)]
async fn main() -> std::process::ExitCode {
    tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .with_writer(std::io::stderr)
        .init();

    let mut state_dir = std::env::var_os("PHONELINK_STATE_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/../.local/port")));
    let mut data_dir = std::env::var_os("PHONELINK_DATA_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/../.local/port-data")));

    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--state-dir" => state_dir = PathBuf::from(args.next().expect("--state-dir needs a value")),
            "--data-dir" => data_dir = PathBuf::from(args.next().expect("--data-dir needs a value")),
            "--help" | "-h" => {
                eprintln!("usage: phonelink-mcp [--state-dir DIR] [--data-dir DIR]");
                return std::process::ExitCode::SUCCESS;
            }
            other => {
                eprintln!("unknown argument {other:?}");
                return std::process::ExitCode::FAILURE;
            }
        }
    }

    let server = match Server::new(state_dir, data_dir) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("phonelink-mcp: {e}");
            return std::process::ExitCode::FAILURE;
        }
    };

    // One blocking thread reads stdin forever; the async loop handles the messages.
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<Option<Value>>();
    tokio::task::spawn_blocking(move || {
        let mut reader = std::io::BufReader::new(std::io::stdin());
        loop {
            match read_message_sync(&mut reader) {
                Ok(Some(msg)) => {
                    if tx.send(Some(msg)).is_err() {
                        break;
                    }
                }
                Ok(None) => {
                    let _ = tx.send(None);
                    break;
                }
                Err(e) => {
                    eprintln!("phonelink-mcp: read: {e}");
                    break;
                }
            }
        }
    });

    while let Some(msg) = rx.recv().await {
        let Some(msg) = msg else { break };
        let id = msg.get("id").cloned();
        let method = msg.get("method").and_then(Value::as_str).unwrap_or("").to_string();
        let params = msg.get("params").cloned().unwrap_or(json!({}));

        let response = match method.as_str() {
            "initialize" => {
                let protocol_version = params
                    .get("protocolVersion")
                    .and_then(Value::as_str)
                    .filter(|v| *v == "2024-11-05" || *v == "2025-03-26" || *v == "2025-06-18")
                    .unwrap_or(MCP_VERSION);
                json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": {
                        "protocolVersion": protocol_version,
                        "capabilities": { "tools": { "listChanged": false } },
                        "serverInfo": { "name": "phonelink-mcp", "version": env!("CARGO_PKG_VERSION") },
                    },
                })
            }
            "notifications/initialized" | "notifications/cancelled" => continue,
            "ping" => json!({ "jsonrpc": "2.0", "id": id, "result": {} }),
            "tools/list" => json!({
                "jsonrpc": "2.0",
                "id": id,
                "result": { "tools": tool_definitions() },
            }),
            "tools/call" => {
                let name = params.get("name").and_then(Value::as_str).unwrap_or("");
                let args = params.get("arguments").cloned().unwrap_or(json!({}));
                match call_tool(&server, name, &args).await {
                    Ok(value) => json!({
                        "jsonrpc": "2.0",
                        "id": id,
                        "result": { "content": [ { "type": "text", "text": value.to_string() } ] },
                    }),
                    Err(e) => json!({
                        "jsonrpc": "2.0",
                        "id": id,
                        "result": {
                            "content": [ { "type": "text", "text": e } ],
                            "isError": true,
                        },
                    }),
                }
            }
            "shutdown" => {
                let mut out = std::io::stdout().lock();
                let _ = write_message_sync(&mut out, &json!({ "jsonrpc": "2.0", "id": id, "result": null }));
                break;
            }
            _ => rpc_error(id, -32601, format!("method not found: {method}")),
        };

        let mut out = std::io::stdout().lock();
        if let Err(e) = write_message_sync(&mut out, &response) {
            eprintln!("phonelink-mcp: write: {e}");
            break;
        }
    }

    std::process::ExitCode::SUCCESS
}
