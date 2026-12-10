"""Exercise the actual standalone BAT in isolated directories on Windows."""
import hashlib
import os
import re
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SYSTEM32 = Path(os.environ["SystemRoot"]) / "System32"
BAT = (ROOT / "mediatoolbox.bat").read_bytes()


def executable(name):
    local = ROOT / name
    if local.is_file():
        return local
    found = shutil.which(name)
    if not found:
        raise RuntimeError(f"{name} is required beside the BAT or on PATH")
    return Path(found)


def run_bat(folder, paths, responses, env, timeout=45):
    with subprocess.Popen(
        [str(SYSTEM32 / "cmd.exe"), "/d", "/c", "mediatoolbox.bat", *map(str, paths)],
        cwd=folder, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        encoding="utf-8", errors="replace",
    ) as process:
        try:
            log, _ = process.communicate(responses, timeout=timeout)
        except subprocess.TimeoutExpired as exc:
            subprocess.run(
                [str(SYSTEM32 / "taskkill.exe"), "/pid", str(process.pid), "/t", "/f"],
                capture_output=True, timeout=10, check=False,
            )
            process.kill()
            process.communicate()
            raise AssertionError("Standalone BAT did not exit within the test deadline") from exc
        return process.returncode, log


def check(condition, message, log=""):
    if not condition:
        raise AssertionError(f"{message}\n{log}")
    print(f"PASS: {message}", flush=True)


def main():
    ffmpeg, ffprobe = executable("ffmpeg.exe"), executable("ffprobe.exe")
    with tempfile.TemporaryDirectory(prefix="fftb isolated ") as directory:
        root = Path(directory)
        app = root / "standalone"
        app.mkdir()
        (app / "mediatoolbox.bat").write_bytes(BAT)
        env = dict(os.environ, MEDIATOOLBOX_HEADLESS="1", LOCALAPPDATA=str(root / "preferences"))
        env["PATH"] = str(ffmpeg.parent) + os.pathsep + str(ffprobe.parent) + os.pathsep + env["PATH"]
        short = root / ("test " + chr(0x4E2D) + " [a] 50% & one's.mp4")
        subprocess.run(
            [str(ffmpeg), "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i",
             "testsrc2=size=160x120:rate=12", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100",
             "-t", "1", "-c:v", "libx264", "-c:a", "aac", str(short)],
            check=True,
        )
        second = root / "second clip.mp4"
        shutil.copyfile(short, second)
        digest = hashlib.sha256(short.read_bytes()).digest()

        rc, log = run_bat(app, [short], "T\n", env)
        check(rc == 1 and "Console input ended" in log and not list(app.glob("*_converted.*")),
              "EOF at the operation menu exits with a clear error", log)
        rc, log = run_bat(app, [], "", env)
        check(rc == 1 and "Console input ended" in log, "EOF at the input path prompt exits cleanly", log)

        rc, log = run_bat(app, [short], "T\n4\ny\n", env)
        check(rc == 1 and "Console input ended" in log and not list(app.glob("*_converted.*")),
              "EOF in Advanced conversion cancels before an output is written", log)
        rc, log = run_bat(app, [short], "C\n" + str(short) + "\n", env)
        check(rc == 1 and "Output directory does not exist" in log,
              "A file selected as custom destination reports an actionable error", log)
        rc, log = run_bat(app, [short], "T\n4\n\n1\n", env)
        first = next(app.glob("*_converted.mkv"), None)
        check(rc == 0 and first and first.stat().st_size > 0,
              "Single-file console conversion succeeds with special-character paths and EOF after completion", log)
        first_hash = hashlib.sha256(first.read_bytes()).digest()

        rc, log = run_bat(app, [short], "T\n5\n\n\n", env)
        split = next(app.glob("*_audio_only.mp3"), None)
        check(rc == 0 and split and list(app.glob("*_video_only.mp4")),
              "The standalone split menu defaults to MP3 and produces a video-only file", log)
        codec = subprocess.check_output(
            [str(ffprobe), "-v", "error", "-show_entries", "stream=codec_name", "-of", "csv=p=0", str(split)],
            text=True,
        ).strip()
        check(codec == "mp3", "Split default audio probes as MP3")
        wav = re.search(r"^\s*(\d+)\) \.wav ", log, re.MULTILINE)
        check(wav is not None, "The split menu lists WAV when this input and FFmpeg support it", log)
        rc, log = run_bat(app, [short], f"T\n5\n{wav[1]}\n\n", env)
        check(rc == 0 and list(app.glob("*_audio_only.wav")) and len(list(app.glob("*_video_only*.mp4"))) == 2,
              "The standalone honors explicit WAV selection and preserves the first video output", log)
        audio_fixture = root / "silent.mp4"
        ffmpeg_path = str(ffmpeg)
        subprocess.run(
            [ffmpeg_path, "-hide_banner", "-loglevel", "error", "-i", str(short), "-an", "-c:v", "copy", str(audio_fixture)],
            check=True,
        )
        rc, log = run_bat(app, [audio_fixture], "T\n5\n\n", env)
        check(rc == 0 and (app / "silent_video_only.mp4").is_file() and "Audio output format" not in log,
              "Video-only split skips the audio format prompt", log)

        missing = root / "removed after selection.mp4"
        rc, log = run_bat(app, [short, missing, second], "T\n4\n\n1\n\n", env)
        check(rc == 1 and "2 completed, 1 failed" in log and "removed after selection.mp4" in log,
              "A mixed-validity queue reports a missing source and processes later files", log)
        check(len(list(app.glob("*_converted*.mkv"))) == 3 and hashlib.sha256(first.read_bytes()).digest() == first_hash,
              "Repeat and batch jobs allocate unique filenames without changing the old output")

        local = root / "local tools only"
        local.mkdir()
        (local / "mediatoolbox.bat").write_bytes(BAT)
        restricted = dict(env, PATH=str(SYSTEM32))
        rc, log = run_bat(local, [short], "T\n", restricted)
        check(rc == 1 and "ffmpeg.exe was not found" in log, "Missing FFmpeg is reported clearly", log)
        shutil.copy2(ffmpeg, local / "ffmpeg.exe")
        rc, log = run_bat(local, [short], "T\n", restricted)
        check(rc == 1 and "ffprobe.exe was not found" in log, "Missing FFprobe is reported clearly", log)
        shutil.copy2(ffprobe, local / "ffprobe.exe")
        rc, log = run_bat(local, [short], "T\n4\n\n1\n\n", restricted)
        check(rc == 0 and list(local.glob("*_converted.mkv")),
              "Isolated BAT discovers FFmpeg and FFprobe beside it with a system-only PATH", log)

        fixture = root / "large raw clip.avi"
        subprocess.run(
            [str(ffmpeg), "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i",
             "testsrc2=size=320x180:rate=24", "-t", "12", "-c:v", "rawvideo", "-pix_fmt", "yuv420p", str(fixture)],
            check=True,
        )
        check(fixture.stat().st_size > 19_990_000, "Generated compression fixture exceeds 19.99 MB")
        rc, log = run_bat(app, [fixture], "T\n2\n\n", env)
        out = app / "large raw clip_under20MB.avi"
        check(rc == 0 and out.is_file() and 0 < out.stat().st_size <= 19_990_000,
              "The standalone produces an actual file below its strict 19.99 MB limit", log)
        rc, log = run_bat(app, [fixture], "T\n3\n%\n5\n\n", env)
        out = app / "large raw clip_compressed.avi"
        check(rc == 0 and out.is_file() and 0 < out.stat().st_size <= fixture.stat().st_size * 5 // 100,
              "The standalone enforces an actual custom percentage limit", log)
        rc, log = run_bat(app, [fixture], "T\n1\n\n", env)
        out = app / "large raw clip_half.avi"
        check(rc == 0 and out.is_file() and 0 < out.stat().st_size < fixture.stat().st_size,
              "The standalone half-size shortcut produces a smaller file", log)
        check(hashlib.sha256(short.read_bytes()).digest() == digest, "Standalone jobs preserve the source hash")
        check(not list(app.glob(".mediatoolbox_*")) and not list(local.glob(".mediatoolbox_*")), "Standalone jobs clean up temporary output")


if __name__ == "__main__":
    main()
