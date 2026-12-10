<div align="center">

# 🎬 Media Toolbox

A standalone Windows app for converting, compressing, editing, and joining media with FFmpeg.

![Platform](https://img.shields.io/badge/platform-Windows-0078D4?style=for-the-badge&logo=windows&logoColor=white)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE?style=for-the-badge&logo=powershell&logoColor=white)
![FFmpeg](https://img.shields.io/badge/FFmpeg-powered-007808?style=for-the-badge&logo=ffmpeg&logoColor=white)
![Formats](https://img.shields.io/badge/conversion_profiles-60-315A42?style=for-the-badge)

[Get Started](#-getting-started) · [Features](#-features) · [Supported Formats](#-conversion-formats) · [How It Works](#-how-it-works) · [Troubleshooting](#-troubleshooting)

</div>

---

> [!IMPORTANT]
> **v1.0.** Use [mediatoolbox.bat](mediatoolbox.bat) with Windows PowerShell, FFmpeg and FFprobe. The BAT includes batch processing, editing, tracks and tags, and media assembly. The [Windows checklist](tests/Windows-checklist.md) covers the remaining hands-on validation.

## ✨ Features

Media Toolbox puts everyday media operations behind a compact, dark-green interface. No need to memorize FFmpeg commands, install a separate graphical frontend, or manually select codecs.

| Feature | What it does |
| :--- | :--- |
| 🔄 **Convert to-** | Dynamically offers valid candidate video, audio, image, and animation targets. |
| 📦 **Compress to half size** | Targets approximately half the original file size. |
| 📉 **Compress under 19.99 MB** | Verifies a 19.99 MB decimal limit; retries within bounded attempts or reports failure. Files already within the limit are skipped. |
| 🎚️ **Compress to custom size** | Enter decimal MB or a percentage of the original file size; verifies the resulting size before publishing. |
| 📁 **Output folder** | Save beside the toolbox, beside the source, or in a chosen directory. Remembers the choice locally. |
| 🎵 **Split audio / video** | Copies the first video stream and offers a format for the first audio stream. MP3 is preselected when available. |
| 🖼️ **Chop frames** | Extracts numbered JPG frames at a user-defined frame rate. |
| 🖱️ **Drag and drop** | Drop or browse for one or more files. The standalone launcher also accepts multiple paths. |
| **Batch queue** | Reorder files and apply an operation sequentially with per-file results. |
| **Editing** | Trim, resize, crop, rotate, adjust FPS or speed, control loudness, mute, create GIFs, and extract JPG, PNG, or WebP frames. |
| **Tracks and tags** | Select primary and additional audio, compatible subtitles and attachments, chapters, and common tags in Advanced conversion. |
| **Assembly** | Join clips or audio tracks in file order, or build MP4/MKV video from still images. |
| ⚡ **GPU-assisted compression** | Tries NVIDIA, Intel, and AMD H.264 encoders for the existing compression workflow, with CPU fallback. |
| 📊 **Live progress** | Displays FFmpeg progress, estimated time remaining when available, and a live operation log. |
| 🛑 **Cancellation** | Stop a running operation without closing the application. |
| 🖥️ **Console fallback** | Provides an interactive terminal menu when WPF is unavailable or explicitly disabled. |

> [!NOTE]
> The toolbox discovers FFmpeg and FFprobe beside the BAT or on PATH. The release package contains the app, its source, and the test files.

## 🚀 Getting started

### 1. Install FFmpeg

Download a Windows build from the [official FFmpeg download page](https://ffmpeg.org/download.html#build-windows).

Extract it and either put both `ffmpeg.exe` and `ffprobe.exe` beside the BAT or add their containing folder (usually `bin`) to Windows `PATH`. The toolbox checks beside itself first. The terminal commands below require PATH configuration or running from the binary directory.

Open a **new** Command Prompt and verify:

```bat
ffmpeg -version
ffprobe -version
```

A recent full-featured build is recommended. The exact set of available encoders, muxers, decoders, and filters depends on the build you install.

### 2. Launch the toolbox

Download `mediatoolbox.bat` from the GitHub release assets or open the [BAT in the repository](mediatoolbox.bat) and choose **Download raw file**. Double-click the downloaded BAT. Alternatively, launch it with an input already selected:

```bat
mediatoolbox.bat "C:\Videos\example.avi"
```

Windows PowerShell and WPF (PresentationFramework) provide the GUI. The default output directory is beside the BAT. Use the three output-folder buttons to change it. Preferences are stored in `%LOCALAPPDATA%\FFmpegToolbox\settings.json` when available. No settings file is required to launch the standalone BAT.

### 3. Convert something

1. Drop a video, audio file, still image, or animation onto the window.
2. Click **Convert to-**.
3. Pick an output format from the relevant category. Confirm any applicable warning.
4. Watch the progress and operation log.
5. Open the saved file or choose **New Operation** to work on the same input again.

```mermaid
flowchart TD
    A[Drop or browse for a file] --> B[FFprobe detects streams and media type]
    B --> C[Convert to-]
    C --> D[Filter target profiles by compatibility and FFmpeg capabilities]
    D --> E[Choose target format]
    E --> F{Warning required?}
    F -->|Yes| G[Confirm conversion]
    F -->|No| H[Background FFmpeg worker]
    G --> H
    H --> I[Save converted file]
    H --> J[Show error or cancel]
```

## Batch processing

Select several files in the browser, drop them together, or pass their quoted paths to the BAT. Use **Move up** and **Move down** to choose processing order. The first readable input determines the available options. Each file is checked before processing. Incompatible or unreadable files are reported in the log, and the queue continues. Cancel stops the active file and marks the remaining files canceled. In **Source folder** mode, independent jobs save beside each input. An assembly job saves one output beside the first input in that mode.

## Split audio / video

Choose an audio extension supported by the input and your FFmpeg build. MP3 is preselected when available. The video track is copied to a separate file. The selected audio format uses stream copy when compatible and re-encodes when necessary. Videos without audio produce only a video file. In batch mode, the selected extension applies to each file with audio.

## Editing and assembly

Open **Editing and assembly** for the tools available to the selected media.

| Operation | Output and behavior |
| --- | --- |
| Trim | Enter seconds or HH:MM:SS. **Accurate** re-encodes. **Fast copy** can begin near a keyframe. |
| Resize, crop, rotate or flip | Resize preserves aspect ratio. Crop takes width, height, and display-relative offsets. Visual edits produce MP4 for moving media and PNG for still images. |
| Frame rate and playback speed | FPS adjustment drops or duplicates frames. Speed changes from 0.5× to 2× can adjust video and pitch-preserving audio together. |
| Volume, normalization and mute | Gain uses a limiter. Normalization targets −16 LUFS. Mute copies the primary video to MKV. Audio-only re-encoding produces WAV. |
| Custom GIF and frame extraction | GIF accepts duration, FPS, max width, palette size and dithering. Frame extraction writes numbered JPG, PNG or WebP files to a new folder. |
| Join clips or audio | **Auto** attempts stream copy for matching inputs. Re-encoding fits video to the chosen canvas and normalizes audio to stereo at 48 kHz. Outputs are MKV or MKA. |
| Make video from images | Queue only still images. Choose FPS, canvas, and MP4 or MKV. Frames are fitted and padded to the canvas in queue order. |

Edits and normalized joins retain the first applicable audio and video tracks. The log reports stream handling. [FFmpeg filter documentation](https://ffmpeg.org/ffmpeg-filters.html) · [FFmpeg concat documentation](https://ffmpeg.org/ffmpeg-formats.html#concat)

## Advanced conversion

![Actual Windows Advanced conversion panel with a generated test clip](docs/windows-advanced.png)

1. Open **Convert to-**, check **Advanced conversion**, and choose a target. Targets marked with an asterisk use the input's own extension, including equivalent aliases such as JPEG and JPG.
2. Choose **Automatic**, **Copy original stream**, or an available encoder for each applicable stream. Selecting an encoder or setting a quality override re-encodes that stream. Automatic tries compatible copy first with the default setting. Explicit copy requires a compatible source and reports failure if copying fails.
3. Choose an encoder-specific preset or enter a whole number within the displayed range. The available controls include video CRF, AAC/Opus bitrate, MP3 VBR quality, JPEG quantizer, WebP quality, and PNG/FLAC compression level. PNG and FLAC compression levels change encoding effort and file size. [FFmpeg encoder documentation](https://ffmpeg.org/ffmpeg-codecs.html)
4. Choose **Preview command** to review and copy a PowerShell command for each planned attempt. Animated GIF includes palette generation and GIF encoding, along with software decode fallback when applicable. Names containing `RUNTIME` stand in for temporary paths. The operation log records the arguments and paths used for each attempt. [Windows command-line argument rules](https://learn.microsoft.com/en-us/cpp/c-language/parsing-c-command-line-arguments)
5. Choose **Start conversion** or **Back**. The toolbox saves a separate output with a collision-safe name and reports which streams were copied or which encoders ran.

MP4 and MKV offer H.264, H.265, and AV1 when FFmpeg includes those encoders. WebM offers VP9 or AV1 with Opus. H.264, H.265, and AV1 CPU encoding offer speed choices. MKV also supports explicit AAC, MP3, Opus, and FLAC audio. Other targets offer the applicable encoders and settings for their existing profile.

### Tracks, chapters, and tags

For a single input, open **Tracks and tags** from Advanced conversion. Choose the primary audio track to encode or copy and, on compatible targets, additional audio tracks to copy. Compatible MKV subtitles and attachments can be copied. Selected text subtitles for MP4 or MOV can be converted to mov_text, which may change styling.

Enable chapter preservation when available. Edit the title, artist, album, or comment, or clear the source's global tags. Track language and dispositions are passed through where the container supports them. Preview and confirmation report omissions. Secondary video and cover art are omitted. For edits and joins, the operation's primary-stream rules apply.

### Audio fidelity

Advanced conversion offers sample rate and channel layout choices for compatible PCM, FLAC, AAC, MP3 and Opus encoders. An explicit choice re-encodes the audio stream. The preview and log report planned resampling, remixing, and changes in sample precision.

WAV, W64, CAF, AIFF, and AU can use compatible 16-, 24-, and 32-bit integer PCM or 32- and 64-bit floating-point PCM. Advanced PCM encoding defaults to matching known source precision when an encoder is available. Advanced FLAC encoding supports a 16- or 24-bit policy and warns before converting higher-precision or floating-point samples. AU can retain multiple channels while dropping their layout labels. [FFmpeg formats documentation](https://ffmpeg.org/ffmpeg-formats.html)

### H.264 encoder device

In Advanced MP4 or MKV conversion, choose **Encode H.264** to transcode and select a device if FFmpeg advertises a compatible hardware encoder. **CPU** selects libx264. **Auto** can try available NVIDIA, Intel, or AMD encoders, followed by libx264 if available. With the video codec set to **Automatic**, compatible stream copy takes priority in Auto device mode.

Choosing a specific vendor keeps attempts on that device. Device or driver initialization happens during encoding. Hardware quality controls approximate the selected CPU quality intent, so quality and size can vary by encoder. Standard conversion and the existing compression shortcuts use their established settings.

## 🔄 Conversion formats

The conversion registry contains **60 candidate output profiles**. These are encoding configurations, not 60 guaranteed options on every installation. The menu is filtered to the selected media type and FFmpeg's reported capabilities. An available encoder or muxer does not guarantee that every input can be converted successfully.

### Compatibility matrix

| Input ↓ / Output → | Video | Audio | Still image | Animation |
| :--- | :---: | :---: | :---: | :---: |
| **Video** | ✅ | ✅¹ | — | ✅ |
| **Audio** | — | ✅ | — | — |
| **Still image** | — | — | ✅ | — |
| **Animated image** | ✅ | — | ✅² | ✅ |

¹ Requires an actual audio stream.  
² Saves only the first frame after confirmation.

Audio-only media never offers video outputs. A video's still frames are extracted through **Chop frames**, rather than the conversion menu. Basic conversion generally excludes the input's current extension and equivalent aliases. M4A codec changes and first-frame extraction are deliberate exceptions. Advanced conversion also offers compatible same-format targets.

### 🎞️ Video — 16 profiles

| Output | Default encoding when transcoding | Container |
| :--- | :--- | :--- |
| MP4 / M4V | H.264 + AAC | MP4 |
| MKV | H.264 + AAC | Matroska |
| MOV | H.264 + AAC | QuickTime |
| AVI | MPEG-4 + MP3 | AVI |
| WebM | VP9 + Opus | WebM |
| WMV / ASF | WMV2 + WMA2 | ASF |
| FLV | H.264 + AAC | FLV |
| MPEG / VOB | MPEG-2 + MP2 | MPEG program stream / VOB |
| TS | H.264 + AAC | MPEG transport stream |
| 3GP / 3G2 | H.264 + AAC | 3GPP / 3GPP2 |
| OGV | Theora + Vorbis | Ogg |
| MXF | MPEG-2 + PCM | MXF (1920×1080, 25 fps) |

Common input extensions include `mp4`, `mkv`, `avi`, `mov`, `webm`, `wmv`, `flv`, `mpeg`, `mpg`, `m4v`, `ts`, `mts`, `m2ts`, `3gp`, `3g2`, `vob`, `ogv`, `asf`, `rm`, `rmvb`, `f4v`, and `mxf`.

### 🎧 Audio — 19 profiles

| Output | Default codec / configuration |
| :--- | :--- |
| MP3 | MP3, 320 kbps |
| WAV / W64 / CAF | 16-bit PCM when transcoding |
| OGG | Vorbis, quality 5 |
| FLAC | FLAC, compression level 8 |
| AAC / M4A (AAC) | AAC, 192 kbps |
| M4A (ALAC) | Apple Lossless |
| Opus | Opus, 160 kbps |
| WMA | WMA2, 192 kbps |
| AIFF / AU | 16-bit big-endian PCM when transcoding |
| AC3 / EAC3 | Dolby Digital / Dolby Digital Plus, 384 kbps |
| MP2 | MPEG Layer II, 192 kbps |
| AMR | AMR-NB, 8 kHz mono, 12.2 kbps (requires encoder) |
| MKA | Matroska audio; FLAC fallback |
| WV | WavPack |

Common inputs include all of the above, plus `aif`, `alac`, `ape`, `dts`, `m4b`, `tak`, and `tta`, where FFmpeg supports decoding them. Converting a lossy recording to a lossless format does **not** restore discarded audio quality. PCM defaults can also reduce bit depth during transcoding; compatible PCM streams are copied where possible.

### 🖼️ Still images — 21 profiles

| Category | Outputs |
| :--- | :--- |
| Everyday | JPG, PNG, WebP, BMP, TIFF |
| Icons & graphics | GIF (single frame), ICO, TGA |
| Modern formats | AVIF, JPEG XL (JXL), JPEG 2000 (JP2, J2K), QOI |
| Specialized | DDS (encoder-dependent), EXR, HDR, PBM, PGM, PPM, PCX, SGI |

Additional candidate inputs include `jpeg`, `tif`, `heic`, `heif`, and `psd`, subject to decoder availability. Layered images, multi-image files, and specialized pixel formats are not treated as editable source documents. A still-image conversion writes one image.

### 🎞️ Animated images — 4 profiles

| Output | Encoder / behavior |
| :--- | :--- |
| GIF | Palette-based encoding; video defaults to 12 FPS and maximum width of 640 px. |
| Animated WebP | `libwebp_anim`, quality 85. |
| APNG | Animated PNG, infinite loop output. |
| Animated AVIF | AV1, AVIF muxer. |

GIF, APNG, animated WebP, and animated AVIF are recognized where supported. Some older FFmpeg builds can encode animated WebP but cannot decode it correctly. Animation timing, alpha, color, loop counts, and metadata may change across formats.

## 🧭 How it works

### Media detection

The toolbox combines the file extension with FFprobe's stream and container information. Attached album artwork is excluded from video-stream detection, so an MP3 with cover art is still treated as audio. Still images do not require a duration. Animated GIF, APNG, WebP and AVIF use available frame counts, container information, and (for WebP) the animation flag to distinguish animation from still images.

### Capability-aware conversion

FFmpeg's `-encoders` and `-muxers` listings are cached for the session. Each conversion profile specifies its output container, encoding defaults, and conservative stream-copy candidates. Profiles with unavailable required encoders or muxers are hidden unless the relevant original streams can be copied. The actual conversion is still validated by FFmpeg at runtime.

```mermaid
flowchart LR
    A[Input streams] --> B{Compatible with target?}
    B -->|Yes| C[Copy compatible streams]
    B -->|No| D[Encode with target profile]
    C --> E[Temporary output]
    C -->|Remux fails| D
    D --> E
    E --> F[Move to unique output filename]
```

Standard conversion uses CPU encoding when transcoding is necessary. Advanced MP4 and MKV conversion can use GPU encoding for H.264 with software decoding. Compression has its own GPU encoding and CPU fallback. GIF and frame extraction can try GPU decoding.

### Safe conversion outputs

Conversions are staged in a temporary file within the selected destination; legacy compression, splitting, and frame extraction use a private per-job staging directory. After FFmpeg succeeds, the toolbox moves the result to a unique filename without overwriting the source or an existing destination. Normal cancellation and errors clean up the staged conversion file; an abrupt application or system termination may leave it behind.

```text
example.avi        → example_converted.mp4
music.mp3          → music_converted.flac
photo.png          → photo_converted.webp
animation.gif      → animation_first_frame.png
music.m4a          → music_alac.m4a
example.avi        → example_half.avi
```

If a destination exists, `_1`, `_2`, and so on are appended. Repeated frame extraction writes `example_frames`, `example_frames_1`, etc., never reusing an existing directory. GPU frame-decode fallback clears partial staged frames before retrying. Normal failures and cancellation clean up staged output on a best-effort basis. Split outputs are published only after both are generated; if publishing the second output fails, an already-published first output is retained and its path is reported. Abrupt termination or filesystem errors can leave temporary files behind.

### Compression targets

**Half size** remains approximate. **19.99 MB** and **Custom size** enforce a maximum size in decimal bytes (1 MB = 1,000,000 bytes). Custom percentages must be greater than zero and below 100%. If the input already fits, no new file is created. The engine may make up to three compression rounds, each with the existing bounded GPU retries/fallback, then reports failure rather than publish an oversized result. Very small targets can be infeasible, especially when preserving audio.

## 🛠️ Console mode

The graphical interface falls back to a console menu if WPF cannot be initialized. To intentionally use console mode from Command Prompt:

```bat
set "MEDIATOOLBOX_HEADLESS=1"
mediatoolbox.bat "C:\Media\clip-1.mp4" "C:\Media\clip-2.mp4"
set "MEDIATOOLBOX_HEADLESS="
```

The terminal menu uses the same media detection and conversion registry as the GUI. After choosing **Convert to-**, press Enter at the Advanced prompt for basic conversion or enter **Y** for codec and quality controls. Compatible conversions also offer track selection, GPU device, speed, or audio fidelity settings. At the opening prompt without arguments, enter file paths separated by a pipe character. The Advanced flow shows the preview before you choose **Start**, **Back**, or **Cancel**.

## 📂 Repository structure

```text
mediatoolbox/
├── mediatoolbox.bat   # Standalone launcher + embedded PowerShell engine and GUI
├── mediatoolbox.ps1   # Authoritative readable source
├── Build-Standalone.ps1 # Reproducible BAT generator and PowerShell parser checks
├── tests/              # Static, engine, release and manual Windows checks
├── docs/               # Actual Windows interface capture
├── .github/workflows/  # Windows regression workflow
├── CHANGELOG.md        # Development changes and limitations
└── README.md
```

Only the `.bat` is required to run the toolbox (with FFmpeg/FFprobe and Windows PowerShell installed). The `.ps1` is the authoritative source. The launcher embeds a UTF-16LE, Base64-encoded copy and dot-sources a PowerShell script block locally. The launcher still uses a process-scoped ExecutionPolicy Bypass; it does not download code or permanently change system execution policy. Rebuild after each source edit:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-Standalone.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Engine.ps1 -WithFfmpeg
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Release.ps1
```

Run `python tests/verify_package.py` to verify source and payload equality and static XAML references. Run `python -u tests/test_standalone.py` for the isolated BAT checks. The bundled GitHub Actions workflow runs the Windows engine, release, and standalone suites.

### Design overview

| Component | Responsibility |
| :--- | :--- |
| `New-Ctx` / `Read-MediaInfo` | Input validation and shared media context |
| `Get-MediaType` | Video, audio, still-image, and animation classification |
| `Get-ConvertProfiles` | Central registry of target format configurations |
| `Get-FfmpegCapabilities` / `Get-ConvertFormats` | Runtime capability and compatibility filtering |
| `Get-ConvertArguments` / `Invoke-Convert` | Argument generation, stream-copy fallback, and conversion execution |
| `Show-ConvertOptions` / `Set-WindowState` | Dynamic WPF menu and window state |
| `Start-JobRun` / `Invoke-Step` | Background worker, progress reporting, and cancellation |

## 🧩 Troubleshooting

| Problem | What to try |
| :--- | :--- |
| `ffmpeg.exe` or `ffprobe.exe` not found | Place both binaries beside the BAT, or add the FFmpeg `bin` folder to PATH and open a new terminal. |
| A format is missing | Check the media category, actual streams, and installed FFmpeg encoders/muxers. |
| Animated WebP will not load | Try a newer FFmpeg build with animated WebP decoding support. |
| A conversion fails | Read the operation log; codec, dimensions, sample rate, channels, and muxer constraints can vary. |
| The GUI does not open | Try the console mode documented above. |
| No progress percentage for an image | A still image usually has no duration, so the progress bar is indeterminate. |
| Compression cannot meet the limit | Choose a larger size. The limit and custom modes refuse to publish oversized results. Half-size mode remains approximate. |

## 📋 Current scope and verification

- Windows is the intended platform; the GUI requires Windows PowerShell and WPF.
- Batch mode runs one file at a time. Hardware encoding for general conversion covers H.264 in MP4 and MKV.
- Standard conversion uses the first relevant audio and video streams. Advanced single-file conversion offers explicit track, subtitle, attachment and chapter selection when the output format supports it.
- Lossy formats may change quality. Images may lose transparency, high bit depth, HDR/color information, or metadata. First-frame extraction and selected potentially destructive transformations show a warning.
- Special formats such as MXF and AMR use fixed profiles and may change resolution, frame rate, channels, or sample rate.
- Early development verification: the standalone payload round-tripped successfully, the WPF XAML parsed as XML and control names matched, and equivalent FFmpeg commands produced output for 58 profiles on a local Linux FFmpeg build. AMR and DDS were skipped because their encoders were absent. The GIF palette pipeline was checked separately. These are command-level smoke tests, not an exhaustive media compatibility test or a Windows/WPF execution test.
- v1.0 passed 120 engine checks, 36 release checks and 21 isolated BAT checks on Windows 10 with Windows PowerShell 5.1 and FFmpeg 7.0.1. That includes NVIDIA encoding on the GTX 1650, actual compression limits, and local-only dependency discovery. WPF automation observed a live FFmpeg job cancel without publishing a partial output, including when the window closed. The manual checklist lists the remaining Explorer, player, Windows 11 and GPU checks.
- The repository does not yet include a project license; license selection requires the author's approval.

## 💚 Credits

Original toolbox by **agentihd**, with assistance from **Claude** (as credited in the original GUI). The universal conversion menu, image support, and documentation were developed with assistance from **ChatGPT**.

Powered by the incredible open-source [FFmpeg](https://ffmpeg.org/) project. For format and codec details, see the [FFmpeg formats documentation](https://ffmpeg.org/ffmpeg-formats.html), [codec documentation](https://ffmpeg.org/ffmpeg-codecs.html), and [general documentation](https://ffmpeg.org/general.html).

---

<div align="center">

</div>
