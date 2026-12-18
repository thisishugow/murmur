use crate::i18n::Message as Msg;
use crate::mute::{Guard, Mute};
use bytes::Bytes;
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use std::{
    io::Cursor,
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc, Arc, Mutex,
    },
    time::{Duration, Instant},
};
use tokio::sync::oneshot;
use zeroize::Zeroizing;

pub const MAX_SECONDS: u32 = 120;
const MAX_SAMPLES: usize = 11_999_000;
const START_TIMEOUT: Duration = Duration::from_secs(5);
const POLL_INTERVAL: Duration = Duration::from_millis(100);

pub struct Recording(mpsc::Sender<bool>);

pub struct Capture {
    ready: oneshot::Receiver<()>,
    result: oneshot::Receiver<Result<Audio, Msg>>,
    deadline: Instant,
}

pub struct Audio {
    pub wav: Bytes,
    pub seconds: f64,
}

fn max_samples(rate: u32) -> usize {
    (rate as usize * MAX_SECONDS as usize).min(MAX_SAMPLES)
}

pub fn devices() -> Result<Vec<String>, Msg> {
    cpal::default_host()
        .input_devices()
        .map_err(|_| Msg::MicList)?
        .map(|d| d.name().map_err(|_| Msg::MicName))
        .collect()
}
impl Recording {
    pub fn start(device_name: &str, mute: Option<Arc<Mute>>) -> Result<(Self, Capture), Msg> {
        let name = device_name.to_owned();
        let (stop, stop_rx) = mpsc::channel();
        let (result_tx, result) = oneshot::channel();
        let (ready_tx, ready) = oneshot::channel();
        let deadline = Instant::now() + START_TIMEOUT;
        std::thread::Builder::new()
            .name("murmur-audio".into())
            .spawn(move || {
                let output = record(&name, stop_rx, ready_tx, deadline, mute);
                let _ = result_tx.send(output);
            })
            .map_err(|_| Msg::MicThread)?;
        Ok((
            Self(stop),
            Capture {
                ready,
                result,
                deadline,
            },
        ))
    }

    pub fn stop(&self) {
        let _ = self.0.send(true);
    }
}

impl Drop for Recording {
    fn drop(&mut self) {
        let _ = self.0.send(false);
    }
}

impl Capture {
    pub async fn wait(mut self, mut elapsed: impl FnMut(u32)) -> Result<Audio, Msg> {
        let ready = tokio::time::timeout_at(self.deadline.into(), &mut self.ready)
            .await
            .map_err(|_| Msg::MicTimeout)?;
        if ready.is_ok() {
            let started = Instant::now();
            loop {
                match tokio::time::timeout(Duration::from_secs(1), &mut self.result).await {
                    Ok(result) => return result.map_err(|_| Msg::AudioInterrupted)?,
                    Err(_) => elapsed((started.elapsed().as_secs() as u32).min(MAX_SECONDS)),
                }
            }
        }
        self.result.await.map_err(|_| Msg::AudioInterrupted)?
    }
}

fn record(
    name: &str,
    stop: mpsc::Receiver<bool>,
    ready: oneshot::Sender<()>,
    start_deadline: Instant,
    mute: Option<Arc<Mute>>,
) -> Result<Audio, Msg> {
    let (stream, samples, fault, rate) = prepare(name)?;
    if Instant::now() >= start_deadline || ready.is_closed() {
        return Err(Msg::MicTimeout);
    }
    match stop.try_recv() {
        Ok(true) => return Err(Msg::AudioShort),
        Ok(false) | Err(mpsc::TryRecvError::Disconnected) => return Err(Msg::Cancelled),
        Err(mpsc::TryRecvError::Empty) => {}
    }
    stream.play().map_err(|_| Msg::MicStart)?;
    ready.send(()).map_err(|_| Msg::Cancelled)?;
    let deadline = Instant::now() + Duration::from_secs(MAX_SECONDS.into());
    // 錄音真正開始後才靜音；任何結束路徑都在取樣停止當下恢復，不等編碼與轉錄。
    let guard = mute.and_then(|mute| mute.engage());
    let outcome = wait_then_release(guard, &stop, &fault, deadline);
    drop(stream);
    outcome?;
    let data = samples.lock().unwrap();
    encode(&data, rate)
}

fn wait_then_release(
    guard: Option<Guard>,
    stop: &mpsc::Receiver<bool>,
    fault: &AtomicBool,
    deadline: Instant,
) -> Result<(), Msg> {
    let outcome = wait_for_stop(stop, fault, deadline);
    drop(guard);
    outcome
}

fn wait_for_stop(
    stop: &mpsc::Receiver<bool>,
    fault: &AtomicBool,
    deadline: Instant,
) -> Result<(), Msg> {
    loop {
        if fault.load(Ordering::Relaxed) {
            return Err(Msg::MicDisconnected);
        }
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return Ok(());
        }
        match stop.recv_timeout(remaining.min(POLL_INTERVAL)) {
            Ok(true) if !fault.load(Ordering::Relaxed) => return Ok(()),
            Ok(true) => return Err(Msg::MicDisconnected),
            Ok(false) | Err(mpsc::RecvTimeoutError::Disconnected) => return Err(Msg::Cancelled),
            Err(mpsc::RecvTimeoutError::Timeout) => {}
        }
    }
}

type Samples = Arc<Mutex<Zeroizing<Vec<f32>>>>;
type Fault = Arc<AtomicBool>;
type Prepared = (cpal::Stream, Samples, Fault, u32);
fn prepare(name: &str) -> Result<Prepared, Msg> {
    let host = cpal::default_host();
    let device = if name.is_empty() {
        host.default_input_device()
    } else {
        host.input_devices()
            .map_err(|_| Msg::MicRead)?
            .find(|d| d.name().is_ok_and(|n| n == name))
    }
    .ok_or(Msg::MicNotFound)?;
    let supported = device.default_input_config().map_err(|_| Msg::MicConfig)?;
    let format = supported.sample_format();
    let config: cpal::StreamConfig = supported.into();
    let capacity = max_samples(config.sample_rate.0);
    if capacity == 0 || config.channels == 0 {
        return Err(Msg::MicChannels);
    }
    let samples = Arc::new(Mutex::new(Zeroizing::new(Vec::with_capacity(capacity))));
    let fault = Arc::new(AtomicBool::new(false));
    let stream = match format {
        cpal::SampleFormat::F32 => input::<f32>(&device, &config, samples.clone(), fault.clone()),
        cpal::SampleFormat::I16 => input::<i16>(&device, &config, samples.clone(), fault.clone()),
        cpal::SampleFormat::U16 => input::<u16>(&device, &config, samples.clone(), fault.clone()),
        _ => return Err(Msg::MicFormat),
    }
    .map_err(|_| Msg::MicAccess)?;
    Ok((stream, samples, fault, config.sample_rate.0))
}
fn input<T>(
    device: &cpal::Device,
    config: &cpal::StreamConfig,
    samples: Samples,
    fault: Fault,
) -> Result<cpal::Stream, cpal::BuildStreamError>
where
    T: cpal::SizedSample,
    f32: cpal::FromSample<T>,
{
    let channels = config.channels as usize;
    let limit = max_samples(config.sample_rate.0);
    device.build_input_stream(
        config,
        move |data: &[T], _| {
            let mut output = samples.lock().unwrap();
            for frame in data.chunks_exact(channels) {
                if output.len() >= limit {
                    break;
                }
                output.push(
                    frame
                        .iter()
                        .map(|v| <f32 as cpal::FromSample<T>>::from_sample_(*v))
                        .sum::<f32>()
                        / channels as f32,
                );
            }
        },
        move |_| {
            fault.store(true, Ordering::Relaxed);
        },
        None,
    )
}
pub fn encode(samples: &[f32], rate: u32) -> Result<Audio, Msg> {
    if rate == 0 || samples.len() > max_samples(rate) {
        return Err(Msg::AudioSize);
    }
    let seconds = samples.len() as f64 / rate as f64;
    if seconds < 0.25 {
        return Err(Msg::AudioShort);
    }
    let rms =
        (samples.iter().map(|v| (*v as f64).powi(2)).sum::<f64>() / samples.len() as f64).sqrt();
    if rms < 0.001 {
        return Err(Msg::AudioSilent);
    }
    let mut cursor = Cursor::new(Vec::with_capacity(44 + samples.len() * 2));
    {
        let mut writer = hound::WavWriter::new(
            &mut cursor,
            hound::WavSpec {
                channels: 1,
                sample_rate: rate,
                bits_per_sample: 16,
                sample_format: hound::SampleFormat::Int,
            },
        )
        .map_err(|_| Msg::AudioEncode)?;
        for sample in samples {
            writer
                .write_sample((sample.clamp(-1.0, 1.0) * i16::MAX as f32) as i16)
                .map_err(|_| Msg::AudioEncode)?;
        }
        writer.finalize().map_err(|_| Msg::AudioEncode)?;
    }
    if cursor.get_ref().len() > 24_000_000 {
        return Err(Msg::AudioApiSize);
    }
    Ok(Audio {
        wav: Bytes::from_owner(Zeroizing::new(cursor.into_inner())),
        seconds,
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn native_worker_handles_deadline_device_failure_and_cancel() {
        let (send, receive) = mpsc::channel();
        let fault = AtomicBool::new(false);
        let expired = Instant::now();
        let future = Instant::now() + Duration::from_secs(1);

        assert_eq!(wait_for_stop(&receive, &fault, expired), Ok(()));
        fault.store(true, Ordering::Relaxed);
        assert!(wait_for_stop(&receive, &fault, future).is_err());
        fault.store(false, Ordering::Relaxed);
        send.send(false).unwrap();
        assert_eq!(wait_for_stop(&receive, &fault, future), Err(Msg::Cancelled));
        send.send(true).unwrap();
        assert_eq!(wait_for_stop(&receive, &fault, future), Ok(()));
    }

    #[test]
    fn every_end_path_restores_output_exactly_once() {
        use crate::mute::tests::Fake;
        use crate::mute::{Mute, State};
        let future = || Instant::now() + Duration::from_secs(1);
        // 路徑：放開／切換停止、Esc 取消、錄音錯誤、120 秒上限（以到期代表）、控制端消失。
        type Trigger = fn(&mpsc::Sender<bool>, &AtomicBool);
        let paths: [(&str, Trigger); 5] = [
            ("stop", |s, _| s.send(true).unwrap()),
            ("cancel", |s, _| s.send(false).unwrap()),
            ("fault", |_, f| f.store(true, Ordering::Relaxed)),
            ("deadline", |_, _| {}),
            ("disconnected", |_, _| {}),
        ];
        for (name, trigger) in paths {
            let fake = Fake::with(&[("speaker", State::Muted(false))], "speaker");
            let dir = tempfile::tempdir().unwrap();
            let mute = Mute::new(Box::new(fake.clone()), dir.path());
            let (send, receive) = mpsc::channel();
            let fault = AtomicBool::new(false);
            trigger(&send, &fault);
            let deadline = if name == "deadline" {
                Instant::now()
            } else {
                future()
            };
            if name == "disconnected" {
                drop(send);
            }
            let guard = mute.engage();
            assert_eq!(fake.state_of("speaker"), State::Muted(true), "{name}");
            let _ = wait_then_release(guard, &receive, &fault, deadline);
            assert_eq!(
                fake.writes(),
                vec![("speaker".into(), true), ("speaker".into(), false)],
                "{name}"
            );
        }
    }

    #[test]
    fn rejects_empty_short_and_silent_audio() {
        assert!(encode(&[], 16000).is_err());
        assert!(encode(&[0.1; 100], 16000).is_err());
        assert!(encode(&[0.0; 16000], 16000).is_err());
    }
    #[test]
    fn encodes_mono_pcm_in_memory_with_clipping() {
        let audio = encode(&[2.0; 16000], 16000).unwrap();
        let mut wav = hound::WavReader::new(Cursor::new(audio.wav.clone())).unwrap();
        assert_eq!(wav.spec().sample_rate, 16000);
        assert_eq!(wav.spec().channels, 1);
        assert_eq!(wav.samples::<i16>().next().unwrap().unwrap(), i16::MAX);
        assert_eq!(audio.seconds, 1.0);
    }
}
