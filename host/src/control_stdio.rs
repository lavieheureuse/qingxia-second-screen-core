//! 青匣：`--control-stdio` 控制模式（stdin/stdout 行式 JSON 协议）。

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
