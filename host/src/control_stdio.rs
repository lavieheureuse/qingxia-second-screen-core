//! 青匣：`--control-stdio` 控制模式。轻匣插件以管道启动主机，stdin/stdout
//! 各自每行一个 JSON：stdin 收命令（[`Command`]），stdout 只发协议事件
//! （[`Event`]），日志全部走 stderr（见 `main.rs`）。
//!
//! 线程：[`start`] 先同步发出 `ready` 与首个 `pairing`（保证它们是 stdout
//! 最先的行，即便 `shutdown` 已在 stdin 里等着），再起读线程与写线程。
//! 读线程逐行解析命令；`shutdown` 或 stdin EOF（插件进程已退出）置
//! `shutdown` 标志，由 `main.rs` 的无界面循环走原有的干净退出流程
//! （mDNS goodbye、关闭虚拟显示、有界等待 supervisor）。写线程每秒发
//! `status`，并轮询 `Pairing::code()`，换码时发 `pairing`（不改上游
//! `rotate_code`，换码到上报最多延迟 1 秒）。

use std::io::{BufRead, Write};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use serde::{Deserialize, Serialize, Serializer};
use tracing::{info, warn};

use crate::control::GuiControl;
use crate::transport::link::LinkId;

/// 命令行参数：带上它即进入控制模式。
pub const FLAG: &str = "--control-stdio";

/// 进程参数中是否有 [`FLAG`]。
pub fn requested() -> bool {
    std::env::args_os().skip(1).any(|arg| arg == FLAG)
}

/// 设置项合法取值。
const FPS_CHOICES: [u32; 2] = [60, 120];
const BITRATE_RANGE: std::ops::RangeInclusive<u32> = 4..=50;

/// stdin 命令。
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(tag = "type", rename_all = "kebab-case")]
pub enum Command {
    #[serde(rename_all = "camelCase")]
    SetConfig {
        fps: u32,
        hevc: bool,
        max_bitrate_mbps: u32,
    },
    Disconnect,
    Shutdown,
}

/// stdout 事件。
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "type", rename_all = "kebab-case")]
pub enum Event {
    Ready {
        version: String,
        gpu: String,
        encoder: String,
        port: u16,
    },
    Pairing {
        #[serde(serialize_with = "six_digits")]
        code: u32,
    },
    #[serde(rename_all = "camelCase")]
    Status {
        connected: bool,
        peer: Option<String>,
        link: Option<&'static str>,
        width: u32,
        height: u32,
        fps: f64,
        bitrate_mbps: f64,
        software_encoder: bool,
        usb_available: bool,
        apple_devices_installed: bool,
    },
    Error {
        code: &'static str,
        message: String,
    },
}

fn six_digits<S: Serializer>(code: &u32, serializer: S) -> Result<S::Ok, S::Error> {
    serializer.serialize_str(&format!("{code:06}"))
}

/// 解析一行 stdin 命令，并校验取值范围。
pub fn parse_command(line: &str) -> Result<Command, String> {
    let command: Command = serde_json::from_str(line.trim()).map_err(|e| e.to_string())?;
    if let Command::SetConfig {
        fps,
        max_bitrate_mbps,
        ..
    } = command
    {
        if !FPS_CHOICES.contains(&fps) {
            return Err(format!("fps must be 60 or 120, got {fps}"));
        }
        if !BITRATE_RANGE.contains(&max_bitrate_mbps) {
            return Err(format!(
                "maxBitrateMbps must be 4..=50, got {max_bitrate_mbps}"
            ));
        }
    }
    Ok(command)
}

/// 把事件编码为一行 JSON（不含换行：serde_json 会转义字符串里的换行）。
pub fn encode_event(event: &Event) -> String {
    serde_json::to_string(event).unwrap_or_else(|_| {
        r#"{"type":"error","code":"FATAL","message":"event encoding failed"}"#.to_string()
    })
}

/// 向 stdout 写一行事件。整行在 stdout 锁内写完并 flush，多线程不会交错。
/// 写失败（插件已退出）忽略：stdin EOF 会触发退出。
pub fn emit(event: &Event) {
    let line = encode_event(event);
    let mut out = std::io::stdout().lock();
    let _ = writeln!(out, "{line}");
    let _ = out.flush();
}

/// 有限值，否则 0（NaN/inf 在 JSON 里会变成 null）。
fn finite(value: f64) -> f64 {
    if value.is_finite() {
        value
    } else {
        0.0
    }
}

/// 当前状态快照。是否连接取自会话（`client_connected`）；对端与链路取自
/// `shared.target_addr`：其 `LinkId` 直接说明当前客户端走 UDP（Wi-Fi/局域网）
/// 还是 USB，比 `usb_link_state` 文案可靠。未连接时 peer/link 为 null，
/// 分辨率/帧率/码率为 0（统计值在断开后不一定清零）。
pub fn status(control: &GuiControl) -> Event {
    let shared = &control.shared;
    let connected = shared.client_connected();
    let (peer, link) = if connected {
        let target = *shared.target_addr.lock();
        match target.link {
            LinkId::Udp => (target.addr.map(|addr| addr.ip().to_string()), Some("wifi")),
            LinkId::Usb { .. } => (Some(target.to_string()), Some("usb")),
        }
    } else {
        (None, None)
    };
    let stats = crate::stats::PIPELINE_STATS.lock();
    let (width, height) = if connected {
        stats.capture_resolution
    } else {
        (0, 0)
    };
    Event::Status {
        connected,
        peer,
        link,
        width,
        height,
        fps: if connected {
            finite(stats.encode_fps)
        } else {
            0.0
        },
        bitrate_mbps: if connected {
            finite(stats.bandwidth_mbps)
        } else {
            0.0
        },
        software_encoder: stats.using_software_fallback,
        usb_available: stats.usb_service_reachable,
        apple_devices_installed: stats.apple_devices_installed,
    }
}

/// `set-config`：与设置页一致，更新共享原子量并写入 settings.json；
/// 不重启串流，帧率/HEVC/码率在下次连接时生效。
fn apply_config(control: &GuiControl, fps: u32, hevc: bool, max_bitrate_mbps: u32) {
    let shared = &control.shared;
    let bitrate_bps = max_bitrate_mbps * 1_000_000;
    shared.target_fps.store(fps, Ordering::SeqCst);
    shared.hevc_enabled.store(hevc, Ordering::SeqCst);
    shared.bitrate_bps.store(bitrate_bps, Ordering::SeqCst);
    crate::stats::PIPELINE_STATS.lock().set_bitrate(bitrate_bps);
    let mut file = crate::settings::SettingsFile::load();
    file.target_fps = fps;
    file.hevc_enabled = hevc;
    file.bitrate_mbps = max_bitrate_mbps as f32;
    if let Err(error) = file.save() {
        warn!(%error, "control-stdio: could not save settings");
    }
    info!(
        fps,
        hevc,
        max_bitrate_mbps,
        "control-stdio: settings updated, they apply at the next connection"
    );
}

/// 发出 `ready` 与首个 `pairing`，再起读写线程。`shutdown` 置位后由
/// `main.rs` 的无界面循环退出。
pub fn start(control: GuiControl, ready: Event, shutdown: &'static AtomicBool) {
    emit(&ready);
    let mut last_code = control.shared.pairing.lock().code();
    emit(&Event::Pairing { code: last_code });

    let reader = control.clone();
    let spawned = std::thread::Builder::new()
        .name("control-stdio-in".into())
        .spawn(move || {
            let stdin = std::io::stdin();
            for line in stdin.lock().lines() {
                let line = match line {
                    Ok(line) => line,
                    Err(error) => {
                        warn!(%error, "control-stdio: stdin read failed");
                        break;
                    }
                };
                if line.trim().is_empty() {
                    continue;
                }
                match parse_command(&line) {
                    Ok(Command::SetConfig {
                        fps,
                        hevc,
                        max_bitrate_mbps,
                    }) => apply_config(&reader, fps, hevc, max_bitrate_mbps),
                    Ok(Command::Disconnect) => {
                        info!("control-stdio: disconnect requested");
                        reader.request_restart_if_on();
                    }
                    Ok(Command::Shutdown) => {
                        info!("control-stdio: shutdown requested");
                        shutdown.store(true, Ordering::SeqCst);
                        return;
                    }
                    Err(error) => warn!(%error, "control-stdio: ignoring an invalid command"),
                }
            }
            info!("control-stdio: stdin closed, shutting down");
            shutdown.store(true, Ordering::SeqCst);
        });
    if let Err(error) = spawned {
        warn!(%error, "control-stdio: could not start the stdin reader");
        shutdown.store(true, Ordering::SeqCst);
    }

    let spawned = std::thread::Builder::new()
        .name("control-stdio-out".into())
        .spawn(move || {
            while !shutdown.load(Ordering::SeqCst) {
                let code = control.shared.pairing.lock().code();
                if code != last_code {
                    last_code = code;
                    emit(&Event::Pairing { code });
                }
                emit(&status(&control));
                std::thread::sleep(Duration::from_secs(1));
            }
        });
    if let Err(error) = spawned {
        warn!(%error, "control-stdio: could not start the status writer");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_set_config() {
        assert_eq!(
            parse_command(r#"{"type":"set-config","fps":120,"hevc":true,"maxBitrateMbps":30}"#),
            Ok(Command::SetConfig {
                fps: 120,
                hevc: true,
                max_bitrate_mbps: 30
            })
        );
    }

    #[test]
    fn rejects_out_of_range() {
        assert!(parse_command(
            r#"{"type":"set-config","fps":90,"hevc":false,"maxBitrateMbps":30}"#
        )
        .is_err());
        assert!(parse_command(
            r#"{"type":"set-config","fps":60,"hevc":false,"maxBitrateMbps":51}"#
        )
        .is_err());
    }

    #[test]
    fn parses_shutdown_and_rejects_garbage() {
        assert_eq!(parse_command(r#"{"type":"shutdown"}"#), Ok(Command::Shutdown));
        assert!(parse_command("not json").is_err());
    }

    #[test]
    fn pairing_code_is_zero_padded() {
        assert_eq!(
            encode_event(&Event::Pairing { code: 42 }),
            r#"{"type":"pairing","code":"000042"}"#
        );
    }

    #[test]
    fn encoded_events_are_single_line() {
        let line = encode_event(&Event::Error {
            code: "FATAL",
            message: "a\nb".into(),
        });
        assert!(!line.contains('\n'));
    }
}
