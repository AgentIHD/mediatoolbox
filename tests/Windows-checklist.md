# Standalone BAT release validation

Use **v1.0**. Extract the ZIP and put only the BAT in a scratch folder with FFmpeg and FFprobe on PATH. Work with copies of your media. Windows 10 Pro 22H2, Windows PowerShell 5.1 and FFmpeg 7.0.1 were used for the automated checks below.

## What to test manually

- [ ] **Explorer and WPF startup.** Double-click the BAT. Drag two or three files onto the BAT icon, drag them into the open window, and repeat with the multi-select file picker. Check that filenames arrive intact and that **Move up** and **Move down** set the output order. Check that the controls are reachable at your usual display scaling and after shrinking the window. If you have Windows 11, repeat startup and one queue there.
- [ ] **Output preferences and access.** Use **Browse output...** to choose a writable folder. Close and relaunch the BAT, convert a file, and verify it saves to that folder. Verify the error with a folder your account cannot write to, if you already have one available.
- [ ] **Preview clipboard.** Open **Advanced conversion > Preview command**. Select one command with the mouse or keyboard, copy it, and paste it in a scratch Windows PowerShell session. Change the paths marked `RUNTIME` to unused files in your scratch folder before running it. Check that it produces a playable staged output.
- [ ] **Playback on real media.** Try an accurate trim mid-GOP and a speed change on a clip with recognizable speech, ideally phone footage with rotation or variable FPS. Play the results and check orientation, boundaries and lip sync. Play an MKV with selected languages, styled subtitles and chapters in your usual player. Check language order, subtitle appearance and chapter navigation. Play across one normalized join boundary and listen for a gap, pop or sync jump.
- [ ] **Intel and AMD encoding, if you have access.** On each supported GPU, use Advanced H.264 conversion to MP4 and MKV and choose **Intel only** or **AMD only**. Confirm that the log identifies `h264_qsv` or `h264_amf` and that the result plays. A GTX 1650 run and the Auto CPU fallback after an unavailable QSV device have already been verified.

- [ ] **Split audio format.** Open **Split audio / video** on a clip with audio. Confirm MP3 is selected initially. Choose another supported extension and play the separate audio and video outputs.

## Already verified on Windows 10

- Byte-identical standalone rebuild, static package checks, 120 engine checks, 36 release checks and 21 isolated BAT checks.
- A BAT-only folder on PATH and a BAT with FFmpeg and FFprobe beside it under a system-only PATH. The BAT handled Unicode, brackets, a percent sign, an ampersand and an apostrophe in input paths.
- Console EOF at startup, the operation menu and Advanced conversion. Mixed queues report missing inputs and process later files. Repeat outputs use unique names.
- Real strict 19.99 MB and custom percentage limits, plus half-size compression. NVIDIA NVENC encoded H.264 in MP4 and MKV.
- WPF mid-queue cancellation and window close with real FFmpeg work in progress. Completed output survives, and active and pending jobs leave no partial output. Source hashes stayed intact.
- Generated fixtures for edits, audio fidelity, different audio tracks and attachments, chapters and tags. Unequal audio joins produce stereo at 48 kHz and the ordered image-sequence frames match the selected order.

For failures, record the Windows version, FFmpeg version, selected settings, expected result, actual result, and the relevant operation log.
