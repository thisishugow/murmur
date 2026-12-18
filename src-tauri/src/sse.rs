use crate::i18n::Message as Msg;
use serde_json::{Map, Value};

const MAX_BYTES: usize = 1024 * 1024;
const INVALID_EVENT: Msg = Msg::InvalidEvent;
const API_ERROR: Msg = Msg::TranscriptApiError;
const INCOMPLETE_STREAM: Msg = Msg::IncompleteStream;
const BUFFER_LIMIT: Msg = Msg::StreamBufferLimit;
const PREVIEW_LIMIT: Msg = Msg::StreamPreviewLimit;
const EVENT_AFTER_DONE: Msg = Msg::EventAfterDone;

#[derive(Debug, PartialEq, Eq)]
pub enum Event {
    Delta(String),
    Done(String),
}

#[derive(Default)]
pub struct Decoder {
    line: Vec<u8>,
    data: Vec<u8>,
    has_data: bool,
    has_read_line: bool,
    skip_lf: bool,
    preview_bytes: usize,
    received_done: bool,
    failure: Option<Msg>,
}

impl Decoder {
    pub fn feed(&mut self, chunk: &[u8]) -> Result<Vec<Event>, Msg> {
        if let Some(error) = self.failure {
            return Err(error);
        }

        self.feed_bytes(chunk).inspect_err(|&error| {
            self.failure = Some(error);
        })
    }

    pub fn finish(&self) -> Result<(), Msg> {
        if let Some(error) = self.failure {
            return Err(error);
        }

        let pending_data = data_value(&self.line).unwrap_or_default();
        if !self.received_done
            || !self.data.trim_ascii().is_empty()
            || !pending_data.trim_ascii().is_empty()
        {
            return Err(INCOMPLETE_STREAM);
        }
        Ok(())
    }

    fn feed_bytes(&mut self, chunk: &[u8]) -> Result<Vec<Event>, Msg> {
        let mut events = Vec::new();
        for &byte in chunk {
            // CR 已結束該行。後續 LF 即使落在下個區塊，也屬於同一個換行。
            if std::mem::take(&mut self.skip_lf) && byte == b'\n' {
                continue;
            }

            match byte {
                b'\r' | b'\n' => {
                    self.skip_lf = byte == b'\r';
                    if let Some(event) = self.end_line()? {
                        events.push(event);
                    }
                }
                _ => {
                    if self.line.len() + self.data.len() == MAX_BYTES {
                        return Err(BUFFER_LIMIT);
                    }
                    self.line.push(byte);
                }
            }
        }
        Ok(events)
    }

    fn end_line(&mut self) -> Result<Option<Event>, Msg> {
        let mut line = self.line.as_slice();
        if !self.has_read_line {
            self.has_read_line = true;
            line = line.strip_prefix(b"\xef\xbb\xbf").unwrap_or(line);
        }

        if line.is_empty() {
            self.line.clear();
            return self.end_event();
        }

        if let Some(value) = data_value(line) {
            if self.has_data {
                self.data.push(b'\n');
            }
            self.data.extend_from_slice(value);
            self.has_data = true;
        }
        self.line.clear();
        Ok(None)
    }

    fn end_event(&mut self) -> Result<Option<Event>, Msg> {
        let event = parse_event(&self.data);
        self.data.clear();
        self.has_data = false;
        let Some(event) = event? else {
            return Ok(None);
        };

        if self.received_done {
            return Err(EVENT_AFTER_DONE);
        }

        match &event {
            Event::Delta(delta) => {
                self.preview_bytes += delta.len();
                if self.preview_bytes > MAX_BYTES {
                    return Err(PREVIEW_LIMIT);
                }
            }
            Event::Done(_) => self.received_done = true,
        }
        Ok(Some(event))
    }
}

fn data_value(line: &[u8]) -> Option<&[u8]> {
    let mut parts = line.splitn(2, |byte| *byte == b':');
    if parts.next()? != b"data" {
        return None;
    }
    let value = parts.next().unwrap_or_default();
    Some(value.strip_prefix(b" ").unwrap_or(value))
}

fn parse_event(data: &[u8]) -> Result<Option<Event>, Msg> {
    let data = data.trim_ascii();
    if data.is_empty() || data == b"[DONE]" {
        return Ok(None);
    }

    let mut fields: Map<String, Value> = serde_json::from_slice(data).map_err(|_| INVALID_EVENT)?;
    if fields.get("error").is_some_and(|error| !error.is_null()) {
        return Err(API_ERROR);
    }

    let event = match fields.get("type").and_then(Value::as_str) {
        Some("transcript.text.delta") => Event::Delta(take_string(&mut fields, "delta")?),
        Some("transcript.text.done") => Event::Done(take_string(&mut fields, "text")?),
        Some("error") => return Err(API_ERROR),
        Some(_) => return Ok(None),
        None => return Err(INVALID_EVENT),
    };
    Ok(Some(event))
}

fn take_string(fields: &mut Map<String, Value>, field: &str) -> Result<String, Msg> {
    match fields.remove(field) {
        Some(Value::String(text)) => Ok(text),
        _ => Err(INVALID_EVENT),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DONE: &[u8] = b"data: {\"type\":\"transcript.text.done\",\"text\":\"\"}\n\n";

    #[test]
    fn handles_utf8_crlf_and_multiline_data_split_at_every_byte() {
        let stream = concat!(
            "\u{feff}event: message\r\n",
            ": 心跳\r\nid: 1\r\n",
            "data: {\"type\":\"transcript.text.delta\",\r\n",
            "data: \"delta\":\"你🙂\"}\r\n\r\n",
            "data:{\"type\":\"transcript.text.delta\",\"delta\":\" 好\"}\r\n\r\n",
            "data: {\"type\":\"transcript.text.done\",\"text\":\"你🙂 好\"}\r\n\r\n",
            "data: [DONE]\r\n\r\n",
        );

        let mut decoder = Decoder::default();
        let mut events = Vec::new();
        for byte in stream.as_bytes() {
            events.extend(decoder.feed(std::slice::from_ref(byte)).unwrap());
        }

        assert_eq!(
            events,
            [
                Event::Delta("你🙂".to_owned()),
                Event::Delta(" 好".to_owned()),
                Event::Done("你🙂 好".to_owned()),
            ]
        );
        assert_eq!(decoder.finish(), Ok(()));
    }

    #[test]
    fn emits_multiple_events_and_ignores_unknown_types_and_metadata() {
        let mut decoder = Decoder::default();
        let stream = b"event: error\rid: 5\rdata: {\"type\":\"future.event\"}\r\r\
            data: {\"type\":\"transcript.text.delta\",\"delta\":\"a\"}\r\r\
            data: {\"type\":\"future.event\",\"delta\":false}\r\r\
            data: [DONE]\r\r\
            data: {\"type\":\"transcript.text.done\",\"text\":\"\"}\r\r\
            data: {\"type\":\"future.event\"}\r\r";

        assert_eq!(
            decoder.feed(stream).unwrap(),
            [Event::Delta("a".to_owned()), Event::Done(String::new())]
        );
        assert_eq!(decoder.finish(), Ok(()));
    }

    #[test]
    fn requires_a_completed_transcript_done_event_at_eof() {
        let mut decoder = Decoder::default();
        assert!(decoder.feed(b"data: [DONE]\n\n").unwrap().is_empty());
        assert_eq!(decoder.finish(), Err(INCOMPLETE_STREAM));

        assert!(decoder.feed(&DONE[..DONE.len() - 1]).unwrap().is_empty());
        assert_eq!(decoder.finish(), Err(INCOMPLETE_STREAM));
        assert_eq!(decoder.feed(b"\n").unwrap(), [Event::Done(String::new())]);
        assert_eq!(decoder.finish(), Ok(()));
    }

    #[test]
    fn rejects_pending_nonempty_data_after_done() {
        for tail in [
            &b"data: [DONE]"[..],
            &b"data: {\"type\":\"future.event\"}\n"[..],
            &b"data: \xe4\xbd"[..],
            &b"data: left\ndata:   "[..],
        ] {
            let mut decoder = Decoder::default();
            decoder.feed(DONE).unwrap();
            assert!(decoder.feed(tail).unwrap().is_empty());
            assert_eq!(decoder.finish(), Err(INCOMPLETE_STREAM));
        }
    }

    #[test]
    fn accepts_empty_done_and_ignores_empty_pending_data() {
        let mut decoder = Decoder::default();
        assert_eq!(decoder.feed(DONE).unwrap(), [Event::Done(String::new())]);
        assert!(decoder
            .feed(b"data\ndata: \t\n\n: heartbeat\nid: 5\ndata:  \ndata:")
            .unwrap()
            .is_empty());
        assert_eq!(decoder.finish(), Ok(()));
    }

    #[test]
    fn rejects_repeated_done_and_delta_after_done() {
        let delta = b"data: {\"type\":\"transcript.text.delta\",\"delta\":\"a\"}\n\n";
        for event in [DONE, delta] {
            let mut decoder = Decoder::default();
            decoder.feed(DONE).unwrap();
            assert_eq!(decoder.feed(event), Err(EVENT_AFTER_DONE));
            assert_eq!(decoder.finish(), Err(EVENT_AFTER_DONE));
        }
    }

    #[test]
    fn validates_transcript_strings_and_json() {
        for event in [
            &b"{\"type\":\"transcript.text.delta\"}"[..],
            &b"{\"type\":\"transcript.text.delta\",\"delta\":99}"[..],
            &b"{\"type\":\"transcript.text.done\",\"text\":null}"[..],
            &b"{\"type\":\"transcript.text.done\",\"delta\":\"a\"}"[..],
            &b"{\"type\":\"transcript.text.done\",\"text\":[]}"[..],
            &b"{\"type\":\"transcript.text.done\",\"text\":\"\xff\"}"[..],
            &b"{\"type\":\"transcript.text.done\",\"text\":\"unfinished"[..],
            &b"{\"type\":false}"[..],
            &b"[]"[..],
        ] {
            let mut decoder = Decoder::default();
            decoder.feed(b"data: ").unwrap();
            decoder.feed(event).unwrap();
            assert_eq!(decoder.feed(b"\n\n"), Err(INVALID_EVENT));
        }
    }

    #[test]
    fn returns_fixed_errors_without_api_text_and_remembers_failure() {
        for event in [
            &b"data: {\"type\":\"error\",\"message\":\"private detail\"}\n\n"[..],
            &b"data: {\"error\":{\"message\":\"private detail\"}}\n\n"[..],
        ] {
            let mut decoder = Decoder::default();
            assert_eq!(decoder.feed(event), Err(API_ERROR));
            assert_eq!(decoder.feed(DONE), Err(API_ERROR));
            assert_eq!(decoder.finish(), Err(API_ERROR));
        }

        let mut decoder = Decoder::default();
        assert_eq!(
            decoder.feed(b"data: private response body\n\n"),
            Err(INVALID_EVENT)
        );
    }

    #[test]
    fn bounds_an_unterminated_line_across_chunks() {
        let mut decoder = Decoder::default();
        let chunk = vec![b'x'; MAX_BYTES / 2];
        assert!(decoder.feed(&chunk).unwrap().is_empty());
        assert!(decoder.feed(&chunk).unwrap().is_empty());
        assert_eq!(decoder.feed(b"x"), Err(BUFFER_LIMIT));
    }

    #[test]
    fn bounds_multiline_data_and_current_line_together() {
        let mut decoder = Decoder::default();
        let chunk = vec![b'x'; MAX_BYTES / 2];
        decoder.feed(b"data:").unwrap();
        decoder.feed(&chunk).unwrap();
        decoder.feed(b"\ndata:").unwrap();
        assert_eq!(decoder.feed(&chunk), Err(BUFFER_LIMIT));
    }

    #[test]
    fn bounds_cumulative_preview_by_utf8_bytes() {
        let mut decoder = Decoder::default();
        let text = "🙂".repeat(MAX_BYTES / 8);
        let delta =
            format!("data: {{\"type\":\"transcript.text.delta\",\"delta\":\"{text}\"}}\n\n");
        for _ in 0..2 {
            assert_eq!(
                decoder.feed(delta.as_bytes()).unwrap(),
                [Event::Delta(text.clone())]
            );
        }
        assert_eq!(
            decoder.feed(b"data: {\"type\":\"transcript.text.delta\",\"delta\":\"a\"}\n\n"),
            Err(PREVIEW_LIMIT)
        );
    }
}
