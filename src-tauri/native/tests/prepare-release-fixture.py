"""在臨時副本替換錄音與網路資料來源，保留正式發行的快捷鍵、HUD 與回填流程。"""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description="編譯隔離的 Murmur Release 測試副本。")
parser.add_argument("--prepare-general", action="store_true", help="編譯真貼上的測試入口，僅編譯，不存取剪貼簿。")
parser.add_argument("--general-once-record", type=Path, help="編入一次性消耗記錄的絕對路徑，勿在重跑時更換。")
options = parser.parse_args()
if options.prepare_general != (options.general_once_record is not None):
    parser.error("--prepare-general and --general-once-record are required together")
if options.general_once_record and not (options.general_once_record.is_absolute() and options.general_once_record.parent.is_dir()):
    parser.error("The one-shot record needs an absolute path in an existing private temporary directory")

repo = Path(__file__).resolve().parents[3]
directory = Path(tempfile.mkdtemp(prefix="murmur-release-fixture-"))
crate = directory / "src-tauri"
shutil.copytree(repo / "src-tauri", crate, ignore=shutil.ignore_patterns("target", "gen"))
shutil.copytree(repo / "dist", directory / "dist")

config = crate / "tauri.conf.json"
data = json.loads(config.read_text())
data["identifier"] = "com.colosscious.murmur.pipeline-fixture"
data["bundle"]["active"] = False
config.write_text(json.dumps(data, indent=2))


def change(path, before, after):
    text = path.read_text()
    assert text.count(before) == 1, (path, before)
    path.write_text(text.replace(before, after))


audio = crate / "src/audio.rs"
text = audio.read_text()
start = text.index("fn record(\n")
end = text.index("\nfn wait_for_stop", start)
audio.write_text(text[:start] + '''
fn record(
    _name: &str, stop: mpsc::Receiver<bool>, ready: oneshot::Sender<()>, _deadline: Instant,
) -> Result<Audio, Msg> {
    ready.send(()).map_err(|_| Msg::Cancelled)?;
    if stop.recv_timeout(Duration::from_secs(5)) != Ok(true) {
        return Err(Msg::Cancelled);
    }
    Ok(Audio { wav: Bytes::new(), seconds: 0.0 })
}
''' + text[end:])

lib = crate / "src/lib.rs"
text = lib.read_text()
start = text.index("async fn process(")
end = text.index("\nfn pipeline(", start)
lib.write_text(text[:start] + '''
async fn process(_app: &App, _epoch: u64, _session: &mut Session) -> Result<String, Msg> {
    tokio::time::sleep(Duration::from_millis(800)).await;
    Ok(if std::env::var("MURMUR_FIXTURE_CASE").as_deref() == Ok("native-paste") {
        "Murmur 貼上測試"
    } else {
        "合成回填🙂"
    }.into())
}
''' + text[end:])
change(lib, "if native::mic_permission() != 3 {", "if false {")
change(lib, "let key_presence = native::key_presence();", "let key_presence = native::KeyPresence::Present;")
change(lib, 'let path = app.path().app_data_dir()?.join("settings.json");',
       'let path = PathBuf::from(std::env::var_os("MURMUR_FIXTURE_DIRECTORY").unwrap()).join("settings.json");')
start = lib.read_text()
begin = start.index("    let activation = stored\n")
end = start.index("    if activation.is_none()", begin)
lib.write_text(start[:begin] + '''
    // 直接驅動相同的 Pressed / Released handler，不向系統註冊正式快捷鍵。
    let activation = Some("Ctrl+Alt+Shift+F8".parse::<Shortcut>()?);
''' + start[end:])
change(lib, '    if !is_autostart(std::env::args_os()) {\n        show_main(app.handle());\n    }',
       '''    let fixture = app.handle().clone();
    tauri::async_runtime::spawn(async move {
        let dir = std::env::var_os("MURMUR_FIXTURE_DIRECTORY").unwrap();
        let go = PathBuf::from(dir).join("go");
        for _ in 0..100 {
            if go.is_file() { break; }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        if !go.is_file() { fixture.exit(91); return; }
        let mode = std::env::var("MURMUR_FIXTURE_CASE").unwrap();
        let expected_pid: i32 = std::env::var("MURMUR_FIXTURE_PID").unwrap().parse().unwrap();
        if std::env::var("MURMUR_FIXTURE_PREFLIGHT_ONLY").as_deref() == Ok("1") {
            let main = fixture.clone();
            let _ = fixture.run_on_main_thread(move || {
                unsafe extern "C" { fn murmur_fixture_prepare(pid: i32) -> i32; }
                main.exit(if unsafe { murmur_fixture_prepare(expected_pid) } != 0 { 0 } else { 90 });
            });
            return;
        }
        let key = activation.unwrap();
        let main = fixture.clone();
        let _ = fixture.run_on_main_thread(move || {
            unsafe extern "C" { fn murmur_fixture_prepare(pid: i32) -> i32; }
            if unsafe { murmur_fixture_prepare(expected_pid) } == 0 { main.exit(90); return; }
            shortcut(&main, key, true);
            println!("fixture-pressed");
        });
        tokio::time::sleep(Duration::from_millis(320)).await;
        let main = fixture.clone();
        let _ = fixture.run_on_main_thread(move || {
            shortcut(&main, key, false);
            println!("fixture-released");
            if mode == "cancel" { cancel_inner(&main); }
        });
        tokio::time::sleep(Duration::from_millis(4300)).await;
        fixture.exit(0);
    });''')
change(lib, "    native::release();\n    data.task = None;\n    data.stored.usage.characters",
       '''    println!("fixture-finished {:?} clipboard={}", insertion, native::result_on_clipboard());
    unsafe extern "C" { fn murmur_fixture_check_clipboard(); }
    unsafe { murmur_fixture_check_clipboard() };
    native::release();
    data.task = None;
    data.stored.usage.characters''')

# 只有這份臨時編譯的版本具備測試入口。正式原始碼和 bundle 不加入該檔。
native = crate / "native/macos.m"
fixture_header = (repo / "src-tauri/native/tests/release-fixture-native.h").read_text()
general_opt_in = (
    '#define MURMUR_FIXTURE_REAL_PASTE 1\n#define MURMUR_FIXTURE_ONCE_PATH '
    + json.dumps(str(options.general_once_record)) + '\n'
) if options.prepare_general else ""
native.write_text(general_opt_in + fixture_header + "\n" + native.read_text())
target = directory / "target"
cached = repo / "src-tauri/target/release"
if cached.is_dir():
    target.mkdir()
    subprocess.run(["/bin/cp", "-cR", str(cached), str(target / "release")], check=True)
env = os.environ | {"CARGO_TARGET_DIR": str(target)}
print("fixture-directory=" + str(directory), flush=True)
subprocess.run(["/opt/homebrew/bin/cargo", "build", "--release", "--locked", "--manifest-path", str(crate / "Cargo.toml")],
               env=env, check=True)
print("fixture-executable=" + str(target / "release/murmur"), flush=True)
