# Run in Windows PowerShell 5.1. No WPF or external test modules required.
param([switch]$WithFfmpeg,[ValidateSet('nvidia','intel','amd')][string]$Gpu)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=[IO.File]::ReadAllText((Join-Path $root 'mediatoolbox.ps1')).Replace("`r`n","`n")
$m=[regex]::Match($source,'(?ms)^\$EngineCode = @''\n(.*?)\n''@')
if (-not $m.Success) { throw 'Engine not found.' }
. ([scriptblock]::Create($m.Groups[1].Value))
function Assert($Condition,[string]$Message) { if (-not $Condition) { throw "FAIL: $Message" }; Write-Host "PASS: $Message" }
function Assert-Throws([scriptblock]$Action,[string]$Message) {
    $failed=$false; try { & $Action | Out-Null } catch { $failed=$true }; Assert $failed $Message
}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('mediatoolbox_test_'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $tmp
try {
    Assert ((Get-TargetMB '25' '%' 20000000) -eq 5) 'Percentage uses decimal MB'
    Assert ((Get-TargetMB '3' 'MB' 20000000) -eq 3) 'MB target'
    foreach ($bad in @('0','-1','NaN','Infinity','abc','100')) { Assert-Throws { Get-TargetMB $bad '%' 20000000 } "Reject percentage $bad" }
    $dest=Join-Path $tmp 'out'; $stage=Join-Path $tmp 'stage'
    $null=New-Item -ItemType Directory -Path $dest,$stage
    [IO.File]::WriteAllText((Join-Path $dest 'a.mp4'),'original')
    [IO.File]::WriteAllText((Join-Path $stage 'a.mp4'),'new')
    $out=Publish-StagedOutput (Join-Path $stage 'a.mp4') $dest
    Assert ((Split-Path -Leaf $out) -eq 'a_1.mp4') 'File collision receives suffix'
    Assert ([IO.File]::ReadAllText((Join-Path $dest 'a.mp4')) -eq 'original') 'Existing file unchanged'
    $null=New-Item -ItemType Directory -Path (Join-Path $dest 'frames'),(Join-Path $stage 'frames')
    [IO.File]::WriteAllText((Join-Path $dest 'frames\frame_1.jpg'),'original frame')
    [IO.File]::WriteAllText((Join-Path $stage 'frames\frame_1.jpg'),'new frame')
    $out=Publish-StagedOutput (Join-Path $stage 'frames') $dest
    Assert ((Split-Path -Leaf $out) -eq 'frames_1') 'Directory collision receives suffix'
    Assert ([IO.File]::ReadAllText((Join-Path $dest 'frames\frame_1.jpg')) -eq 'original frame') 'Existing frames unchanged'
    [IO.File]::WriteAllBytes((Join-Path $stage 'empty.mp4'),[byte[]]@())
    Assert-Throws { Publish-StagedOutput (Join-Path $stage 'empty.mp4') $dest } 'Empty output rejected'
    $mp4 = Get-ConvertProfiles | Where-Object Id -eq 'mp4'
    $mp3 = Get-ConvertProfiles | Where-Object Id -eq 'mp3'
    $webm = Get-ConvertProfiles | Where-Object Id -eq 'webm'
    $mkv = Get-ConvertProfiles | Where-Object Id -eq 'mkv'
    $mock = @{
        InputFile='source.mp4'; Ext='.mp4'; MediaType='Video'; Video=@(@{index=0;codec_name='h264'})
        Audio=@(@{index=1;codec_name='aac'}); Ffmpeg='ffmpeg.exe'; OutputDir=$dest; TempDir=$tmp
        Capabilities=@{ Encoders=@{libx264=$true;libx265=$true;aac=$true;libmp3lame=$true;libopus=$true;'libvpx-vp9'=$true;flac=$true}
                        Muxers=@{mp4=$true;mp3=$true;webm=$true;matroska=$true} }
    }
    Assert ('mp4' -notin @(Get-ConvertFormats $mock).Id -and 'mp4' -in @(Get-ConvertFormats $mock -Advanced).Id) 'MP4 is offered as a same-format target in Advanced mode'
    $splitContext = $mock.Clone()
    $splitContext.Audio = @(@{ index=1; codec_name='alac' })
    $splitContext.Capabilities = @{ Encoders=@{ flac=$true }; Muxers=@{ ipod=$true; flac=$true; mp3=$true } }
    $formats = @(Get-SplitAudioFormats $splitContext)
    Assert ($formats[0].Id -eq 'm4a' -and $formats[0].Target -eq 'alac' -and 'mp3' -notin $formats.Id) 'Split defaults to a compatible copy when MP3 encoding is unavailable'
    $splitContext.Capabilities.Muxers.Clear()
    Assert (@(Get-SplitAudioFormats $splitContext).Count -eq 0) 'Split lists no placeholder format without a supported audio muxer'
    $legacy = '-nostdin -n -i source.mp4 -map 0:0 -sn -dn -map 0:1 -c:v copy -c:a copy -movflags +faststart -f mp4 output.mp4'
    Assert (((Get-ConvertArguments $mock $mp4 'output.mp4').Args -join ' ') -ceq $legacy) 'Default MP4 remux arguments match the original defaults'
    $legacy = '-nostdin -n -i source.mp4 -map 0:1 -vn -sn -dn -c:a libmp3lame -b:a 320k -f mp3 output.mp3'
    Assert (((Get-ConvertArguments $mock $mp3 'output.mp3').Args -join ' ') -ceq $legacy) 'Default MP3 arguments match the original defaults'
    $legacy = '-nostdin -n -i source.mp4 -map 0:0 -sn -dn -map 0:1 -c:v libvpx-vp9 -c:a libopus -crf 30 -b:v 0 -pix_fmt yuv420p -b:a 160k -f webm output.webm'
    Assert (((Get-ConvertArguments $mock $webm 'output.webm').Args -join ' ') -ceq $legacy) 'Default WebM arguments match the original defaults'

    $settings = @{ Video=@{Codec='auto';Quality='28'}; Audio=@{Codec='copy';Quality=''} }
    $plans = Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings
    Assert (($plans.Attempts[0].Args -join ' ') -match '-c:v libx264 -c:a copy .* -crf 28 ' -and $plans.Attempts.Count -eq 1) 'Video quality forces encoding and explicit audio copy does not retry'
    $settings = @{ Video=@{Codec='libx265';Quality='balanced'}; Audio=@{Codec='auto';Quality=''} }
    $plans = Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings
    Assert (($plans.Attempts[0].Args -join ' ') -match '-c:v libx265 -c:a copy .* -crf 25 .*?-tag:v hvc1 ' -and
            $plans.Attempts[1].Summary -eq 'Video: libx265, Audio: aac') 'MP4 HEVC and fallback retain selected codec, options and muxer'
    $preview = Get-ConvertPreview $mock $mp4 $settings
    $stage = Join-Path $dest '.mediatoolbox_RUNTIME.mp4'
    $previewPlans = Get-ConvertJobPlans $mock $mp4 $stage $settings
    Assert ($preview.Contains((Format-ConvertPreviewCommand $mock $previewPlans.Attempts[0].Args)) -and
            $preview.Contains((Format-ConvertPreviewCommand $mock $previewPlans.Attempts[1].Args))) 'Preview shows both planned token arrays'
    $settings = @{ Video=@{Codec='copy';Quality=''}; Audio=@{Codec='auto';Quality=''} }
    Assert ((Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings).Attempts[1].Summary -eq 'Video: copy, Audio: aac') 'Fallback preserves forced copy'
    $settings.Audio = @{Codec='flac';Quality='high'}
    $opts = (Get-ConvertArguments $mock $mkv 'output.mkv' -Settings $settings).Args -join ' '
    Assert ($opts -match '-c:a flac (?:.* )?-compression_level 12' -and $opts -notmatch '-b:a') 'MKV FLAC override removes AAC bitrate'
    Assert-Throws { Get-ConvertArguments $mock $mp4 'output.mp4' -Settings $settings } 'MP4 rejects FLAC override'
    $settings.Video.Quality = 'high'
    Assert-Throws { Get-ConvertArguments $mock $mkv 'output.mkv' -Settings $settings } 'Forced copy rejects quality override'

    $settings = @{ Video=@{Codec='libx265';Quality='999'} }
    Assert-Throws { Get-ConvertArguments $mock $mp4 'output.mp4' -Settings $settings } 'Out-of-range CRF rejected'
    $settings.Video.Quality='23.5'
    Assert-Throws { Get-ConvertArguments $mock $mp4 'output.mp4' -Settings $settings } 'Non-integer CRF rejected'
    $settings = @{ Audio=@{Codec='auto';Fidelity=@{Rate='48000';Layout='mono'}} }
    $opts = (Get-ConvertArguments $mock $mp4 'output.mp4' -Settings $settings).Args -join ' '
    Assert ($opts -match '-c:a aac .*?-ar 48000 ' -and $opts -match '-ch_layout:a mono ') 'Audio fidelity override disables automatic audio copy'
    $settings.Audio.Codec = 'copy'
    Assert-Throws { Get-ConvertArguments $mock $mp4 'output.mp4' -Settings $settings } 'Forced copy rejects audio fidelity overrides'
    $settings.Audio.Codec = 'aac'; $settings.Audio.Fidelity.Rate = '192000'
    Assert-Throws { Get-ConvertArguments $mock $mp4 'output.mp4' -Settings $settings } 'AAC rejects unsupported sample rate'
    $settings.Audio.Fidelity = @{Depth='s24'}
    Assert-Throws { Get-ConvertArguments $mock $mp4 'output.mp4' -Settings $settings } 'AAC rejects PCM precision override'
    $mock.Settings = @{ GpuEncoders = @(
        @{ Name='NVIDIA'; Encoder='h264_nvenc' }
        @{ Name='Intel'; Encoder='h264_qsv' }
        @{ Name='AMD'; Encoder='h264_amf' }
    ) }
    foreach ($device in $mock.Settings.GpuEncoders) { $mock.Capabilities.Encoders[$device.Encoder]=$true }
    $settings = @{ Video=@{Codec='auto';Device='auto'}; Audio=@{Codec='copy'} }
    $plans = Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings
    Assert (($plans.Attempts.VideoEncoder -join ',') -eq 'copy,h264_nvenc,h264_qsv,h264_amf,libx264') 'Auto keeps compatible video copy first and orders hardware and CPU fallback'
    $settings.Video.Codec = 'libx264'; $settings.Video.Quality = 'balanced'
    $plans = Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings
    Assert (($plans.Attempts[0].Args -join ' ') -match '-cq 23' -and '-crf' -notin $plans.Attempts[0].Args) 'NVENC uses CQ instead of CRF'
    Assert ('-global_quality' -in $plans.Attempts[1].Args -and '-crf' -notin $plans.Attempts[1].Args) 'QSV uses its own quality option'
    Assert ('-qp_i' -in $plans.Attempts[2].Args -and '-crf' -notin $plans.Attempts[2].Args) 'AMF uses CQP options'
    $settings.Video.Device = 'cpu'
    Assert (((Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings).Attempts.VideoEncoder -join ',') -eq 'libx264') 'CPU choice never tries GPU encoders'
    $settings.Video.Device = 'nvidia'; $settings.Video.Codec = 'auto'; $settings.Video.Quality = ''
    Assert (((Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings).Attempts.VideoEncoder -join ',') -eq 'h264_nvenc') 'Explicit NVIDIA choice encodes and stays on the selected device'
    $settings.Video.Codec = 'libx265'
    Assert-Throws { Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings } 'GPU H.264 planning rejects HEVC selection'
    $settings.Video.Codec = 'libx264'; $settings.Video.Device = 'auto'
    $mock.Capabilities.Encoders.Remove('libx264')
    $plans = Get-ConvertJobPlans $mock $mp4 'output.mp4' $settings
    Assert ('libx264' -notin $plans.Attempts.VideoEncoder -and ($plans.Notes -join ' ') -match 'CPU fallback is unavailable') 'Auto can use GPU without libx264 and explains missing CPU fallback'
    $mock.Capabilities.Encoders['libx264']=$true

    $native = Format-FfmpegArguments @('C:\space folder\','a\"b','',"name's & percent%")
    Assert ($native -ceq '"C:\space folder\\" "a\\\"b" "" "name''s & percent%"') 'Windows native quoting preserves quotes, terminal backslashes, empty tokens and metacharacters'
    $settings = @{ Video=@{Codec='libx265';Quality='balanced'} }
    $mock.Capabilities.Encoders.Remove('libx265')
    Assert-Throws { Get-ConvertArguments $mock $mp4 'output.mp4' -Settings $settings } 'Unavailable HEVC encoder rejected'
    $mock.Capabilities.Encoders.Remove('libx264')
    Assert ((Get-ConvertJobPlans $mock $mp4 'output.mp4' @{}).Attempts.Count -eq 1) 'Copy-only automatic plan omits impossible fallback'
    $mock.MediaType='Audio'; $mock.Ext='.mp3'; $mock.Video=@()
    Assert ('mp4' -notin @(Get-ConvertFormats $mock -Advanced).Id) 'Audio-only inputs cannot select video targets'
    Assert-Throws { Get-ConvertArguments $mock $mp3 'output.mp3' -Settings $settings } 'Audio-only output rejects video settings'
    $img = Get-ConvertProfiles | Where-Object Id -eq 'img_jpg'
    $mock.MediaType='Image'; $mock.Ext='.jpeg'; $mock.Video=@(@{index=0;codec_name='mjpeg'}); $mock.Audio=@()
    $mock.Capabilities.Encoders['mjpeg']=$true; $mock.Capabilities.Muxers['image2']=$true
    Assert ('img_jpg' -notin @(Get-ConvertFormats $mock).Id -and 'img_jpg' -in @(Get-ConvertFormats $mock -Advanced).Id) 'Same-format JPEG alias is Advanced only'
    Assert (@(Get-ConvertStreamChoices $mock $img 'Audio').Count -eq 0) 'Image target has no audio controls'
    if ($WithFfmpeg) {
        $env:BAT_DIR=$root
        $ff=Resolve-Tool 'ffmpeg.exe'
        if (-not $ff) { throw 'FFmpeg is required for integration tests.' }
        $input=Join-Path $tmp 'source test.mp4'
        & $ff -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=160x120:rate=12' -f lavfi -i 'sine=frequency=440:sample_rate=44100' -t 3 -c:v libx264 -c:a aac $input
        if ($LASTEXITCODE -ne 0) { throw 'Could not generate fixture.' }
        $hash=(Get-FileHash -LiteralPath $input).Hash
        $script:Ctx=New-Ctx $input $dest
        $script:Ctx.Settings.HwDecode=''
        $installedGpuChoices = $script:Ctx.Settings.GpuEncoders
        $script:Ctx.Settings.GpuEncoders=@()
        Assert ($script:Ctx.MediaType -eq 'Video') 'Video detection'
        $gifProfile = Get-ConvertProfiles | Where-Object Id -eq 'anim_gif'
        $preview = Get-ConvertPreview $script:Ctx $gifProfile @{}
        $gifStage = Join-Path $dest '.mediatoolbox_RUNTIME.gif'
        $gifPalette = Join-Path $script:Ctx.TempDir 'gif_palette_RUNTIME.png'
        $gifSteps = @(Get-GifSteps $script:Ctx $gifStage $gifPalette)
        Assert ($gifSteps.Count -eq 2 -and $preview.Contains((Format-ConvertPreviewCommand $script:Ctx $gifSteps[0].Args)) -and
                $preview.Contains((Format-ConvertPreviewCommand $script:Ctx $gifSteps[1].Args))) 'GIF preview shows both actual palette steps'
        $r = Invoke-Mode 'convert:anim_gif' 0 @{}
        Assert ((Read-MediaInfo $script:Ctx.Ffprobe $r.Out).MediaType -eq 'AnimatedImage') 'Animated GIF conversion runs both planned steps'
        $a=Invoke-Mode 'frames' 2; $b=Invoke-Mode 'frames' 2
        Assert ($a.Out -ne $b.Out) 'Repeated extraction creates unique directories'
        Assert (@(Get-ChildItem -LiteralPath $a.Out -Filter '*.jpg').Count -eq 6) 'Expected first-run frame count'
        Assert (@(Get-ChildItem -LiteralPath $b.Out -Filter '*.jpg').Count -eq 6) 'Expected second-run frame count'
        $r=Invoke-Mode 'split' 0
        Assert ((Test-Path -LiteralPath $r.Out) -and (Test-Path -LiteralPath $r.Second)) 'Split outputs published'
        $fp = $script:Ctx.Ffprobe
        Assert ([IO.Path]::GetExtension($r.Second) -eq '.mp3' -and (Read-MediaInfo $fp $r.Second).Audio[0].codec_name -eq 'mp3') 'Split defaults to an actual MP3 stream'
        Assert ((Read-MediaInfo $fp $r.Out).Video[0].codec_name -eq 'h264') 'Split retains the video codec'
        $formats = @(Get-SplitAudioFormats $script:Ctx)
        Assert ($formats[0].Id -eq 'mp3' -and @($formats | Where-Object Id -eq 'm4a').Count -eq 1) 'Split preselects MP3 and offers one M4A extension'
        $r = Invoke-Mode 'split' 0 @{ SplitAudioExtension='wav' }
        Assert ([IO.Path]::GetExtension($r.Second) -eq '.wav' -and (Read-MediaInfo $fp $r.Second).Audio[0].codec_name -eq 'pcm_s16le') 'Split honors explicit WAV selection'
        $r = Invoke-Mode 'split' 0 @{ SplitAudioExtension='m4a' }
        Assert ((Read-MediaInfo $fp $r.Second).Audio[0].codec_name -eq 'aac' -and $r.Note -match 'Audio: copy') 'Split copies compatible AAC when M4A is selected'
        $videoCount = @(Get-ChildItem -LiteralPath $dest -Filter '*_video_only*.mp4').Count
        Assert-Throws { Invoke-Mode 'split' 0 @{ SplitAudioExtension='unknown' } } 'Split rejects unavailable audio extensions'
        Assert (@(Get-ChildItem -LiteralPath $dest -Filter '*_video_only*.mp4').Count -eq $videoCount) 'Rejected split publishes no video output'
        $r=Invoke-Mode 'convert:mp3' 0
        Assert ((Get-Item -LiteralPath $r.Out).Length -gt 0) 'MP3 conversion output'
        $collision = Join-Path $dest 'source test_converted.mp4'
        [IO.File]::WriteAllText($collision,'existing output')
        $settings = @{ Video=@{Codec='auto';Quality='28'}; Audio=@{Codec='copy';Quality=''} }
        $r = Invoke-Mode 'convert:mp4' 0 $settings
        $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
        Assert ($info.Video[0].codec_name -eq 'h264' -and $info.Audio[0].codec_name -eq 'aac' -and $r.Note -match 'libx264, Audio: copy') 'Same-format MP4 re-encodes video and copies audio'
        Assert ((Split-Path -Leaf $r.Out) -eq 'source test_converted_1.mp4' -and [IO.File]::ReadAllText($collision) -eq 'existing output') 'Advanced same-format output skips existing file'
        if ($script:Ctx.Capabilities.Encoders.ContainsKey('libx265')) {
            $settings.Video = @{Codec='libx265';Quality='high'}
            $r = Invoke-Mode 'convert:mp4' 0 $settings
            $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
            Assert ($info.Video[0].codec_name -eq 'hevc' -and $info.Video[0].codec_tag_string -eq 'hvc1') 'FFprobe verifies H.265 in MP4'
        } else { Write-Host 'SKIP: libx265 encoder unavailable for MP4 HEVC fixture' }
        if ($script:Ctx.Capabilities.Encoders.ContainsKey('libvpx-vp9') -and $script:Ctx.Capabilities.Encoders.ContainsKey('libopus')) {
            $settings = @{ Video=@{Codec='libvpx-vp9';Quality='balanced'}; Audio=@{Codec='libopus';Quality='96'} }
            $r = Invoke-Mode 'convert:webm' 0 $settings
            $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
            Assert ($info.Video[0].codec_name -eq 'vp9' -and $info.Audio[0].codec_name -eq 'opus') 'FFprobe verifies VP9 and Opus in WebM'
        } else { Write-Host 'SKIP: VP9 or Opus encoder unavailable for WebM fixture' }
        $settings = @{ Audio=@{Codec='libmp3lame';Quality='3'} }
        $r = Invoke-Mode 'convert:mp3' 0 $settings
        $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
        Assert ($info.Audio[0].codec_name -eq 'mp3' -and $info.Video.Count -eq 0) 'Advanced MP3 VBR extraction'
        if ($script:Ctx.Capabilities.Encoders.ContainsKey('flac')) {
            $settings = @{ Video=@{Codec='copy';Quality=''}; Audio=@{Codec='flac';Quality='high'} }
            $r = Invoke-Mode 'convert:mkv' 0 $settings
            $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
            Assert ($info.Video[0].codec_name -eq 'h264' -and $info.Audio[0].codec_name -eq 'flac') 'FFprobe verifies FLAC with copied video in MKV'
        } else { Write-Host 'SKIP: FLAC encoder unavailable for MKV fixture' }
        $settings = @{ Audio=@{Codec='aac';Quality='96'} }
        $r = Invoke-Mode 'convert:aac' 0 $settings
        $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
        Assert ($info.Audio[0].codec_name -eq 'aac') 'FFprobe verifies Advanced AAC output'
        $r=Invoke-Mode 'limit' 0
        Assert (-not $r.Out) 'Already-under-limit input skipped'
        $script:Ctx.Settings.CustomTargetMB=0.000001
        Assert-Throws { Invoke-Mode 'custom' 0 } 'Infeasible custom limit rejected'
        Assert ((Get-FileHash -LiteralPath $input).Hash -eq $hash) 'Original file unchanged'
        Assert (@(Get-ChildItem -LiteralPath $dest -Force -Filter '.mediatoolbox_job_*').Count -eq 0) 'No stage folders after integration jobs'
        if ($Gpu) {
            $script:Ctx.Settings.GpuEncoders = $installedGpuChoices
            $settings = @{ Video=@{Codec='libx264';Quality='balanced';Device=$Gpu}; Audio=@{Codec='copy'} }
            $r = Invoke-Mode 'convert:mkv' 0 $settings
            $encoder = switch ($Gpu) { 'nvidia' { 'h264_nvenc' }; 'intel' { 'h264_qsv' }; 'amd' { 'h264_amf' } }
            $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
            Assert ($info.Video[0].codec_name -eq 'h264' -and $r.Note.Contains($encoder)) "Physical $Gpu GPU produced H.264 in MKV"
            $r = Invoke-Mode 'convert:mp4' 0 $settings
            $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
            Assert ($info.Video[0].codec_name -eq 'h264' -and $r.Note.Contains($encoder)) "Physical $Gpu GPU produced H.264 in MP4"
            Assert ($r.Out -ne $input) 'GPU conversion writes a distinct file'
        }
        $picture = Join-Path $tmp 'test picture.ppm'
        [IO.File]::WriteAllText($picture, "P3" + [Environment]::NewLine + "16 16" + [Environment]::NewLine + "255" + [Environment]::NewLine + ('255 0 0 ' * 256))
        $script:Ctx = New-Ctx $picture $dest
        foreach ($target in @(
            @{ Id='img_jpg'; Encoder='mjpeg'; Codec='mjpeg'; Quality='balanced' }
            @{ Id='img_png'; Encoder='png'; Codec='png'; Quality='9' }
            @{ Id='img_webp'; Encoder='libwebp'; Codec='webp'; Quality='75' }
        )) {
            if (-not $script:Ctx.Capabilities.Encoders.ContainsKey($target.Encoder)) {
                Write-Host ('SKIP: optional image encoder unavailable: ' + $target.Encoder)
                continue
            }
            $settings = @{ Video=@{Codec=$target.Encoder;Quality=$target.Quality} }
            $r = Invoke-Mode ('convert:' + $target.Id) 0 $settings
            $info = Read-MediaInfo $script:Ctx.Ffprobe $r.Out
            Assert ($info.Video[0].codec_name -eq $target.Codec -and $info.Video[0].width -eq 16 -and $info.Video[0].height -eq 16) ('FFprobe verifies Advanced ' + $target.Codec + ' output')
        }
    }
    if ($WithFfmpeg) {
        $pcm = Join-Path $tmp 'precision 24.wav'
        & $ff -hide_banner -loglevel error -f lavfi -i 'anullsrc=r=96000:cl=5.1(side)' -t 0.15 -c:a pcm_s24le $pcm
        if ($LASTEXITCODE) { throw 'Could not generate 24-bit surround fixture.' }
        $pcmHash = (Get-FileHash -LiteralPath $pcm).Hash
        $script:Ctx = New-Ctx $pcm $dest
        foreach ($target in @('aiff','caf','w64','au','flac')) {
            $r = Invoke-Mode ('convert:' + $target) 0 @{}
            $audio = (Read-MediaInfo $script:Ctx.Ffprobe $r.Out).Audio[0]
            Assert ((Get-AudioSourcePrecision $audio) -eq 's24' -and $audio.sample_rate -eq '96000' -and $audio.channels -eq 6) "$target retains 24-bit precision, 96 kHz and six channels"
            if ($target -ne 'au') { Assert ($audio.channel_layout -eq '5.1(side)') "$target retains side-surround layout" }
        }
        $r = Invoke-Mode 'convert:aiff' 0
        $audio = (Read-MediaInfo $script:Ctx.Ffprobe $r.Out).Audio[0]
        Assert ($audio.codec_name -eq 'pcm_s16be') 'Basic AIFF conversion retains its original PCM default'

        $settings = @{ Audio=@{Codec='auto';Fidelity=@{Rate='44100';Layout='mono';Depth='s16'}} }
        $r = Invoke-Mode 'convert:wav' 0 $settings
        $audio = (Read-MediaInfo $script:Ctx.Ffprobe $r.Out).Audio[0]
        Assert ($audio.sample_rate -eq '44100' -and $audio.channels -eq 1 -and $audio.codec_name -eq 'pcm_s16le') 'WAV explicitly resamples, downmixes and reduces precision'
        Assert ((Get-FileHash -LiteralPath $pcm).Hash -eq $pcmHash) 'Audio fidelity jobs preserve the fixture source'
        Assert-Throws { Confirm-ConvertAudioOutput $script:Ctx $r.Out @{ Rate=96000; Layout='7.1'; Depth='s24' } } 'Output verification rejects mismatched fidelity'

        foreach ($depth in @('f32','f64')) {
            $float = Join-Path $tmp ("float $depth.wav")
            & $ff -hide_banner -loglevel error -f lavfi -i 'anullsrc=r=48000:cl=stereo' -t 0.15 -c:a ("pcm_$($depth)le") $float
            if ($LASTEXITCODE) { throw 'Could not generate floating-point PCM fixture.' }
            $script:Ctx = New-Ctx $float $dest
            $r = Invoke-Mode 'convert:caf' 0 @{}
            $audio = (Read-MediaInfo $script:Ctx.Ffprobe $r.Out).Audio[0]
            Assert ($audio.codec_name -eq "pcm_$($depth)le" -and $audio.channels -eq 2 -and $audio.sample_rate -eq '48000') "CAF retains $depth floating-point PCM and stereo"
        }
        $profile = Get-ConvertProfiles | Where-Object Id -eq 'flac'
        $plan = Get-ConvertArguments $script:Ctx $profile 'x.flac' -Settings @{}
        Assert (($plan.AudioNotes -join ' ') -match '64-bit float to 24-bit integer') 'FLAC plan warns about float precision conversion'
    }

    # Simulate FFmpeg failing after creating its staged file, with a valid retry plan.
    $mock.InputFile = Join-Path $tmp 'failed input.mp4'
    $mock.BaseName = 'failed input'; $mock.MediaType = 'Video'; $mock.Ext = '.mp4'
    $mock.Video = @(@{index=0;codec_name='h264'}); $mock.Audio = @(@{index=1;codec_name='aac'})
    $mock.Capabilities.Encoders['libx264']=$true
    $script:Ctx = $mock
    & {
        function Invoke-Step {
            param($Arguments,$Phase,[switch]$LogCommand)
            $script:attempts++
            Assert (-not (Test-Path -LiteralPath $Arguments[-1])) 'Each conversion attempt starts with a clean stage'
            [IO.File]::WriteAllText($Arguments[-1],'partial')
            if ($script:CancelConversion) { $script:Ctx.CancelRequested=$true; throw 'Canceled.' }
            throw 'simulated conversion failure'
        }
        $script:attempts=0; $script:CancelConversion=$false
        Assert-Throws { Invoke-Mode 'convert:mp4' 0 @{} } 'Failed fallback propagates conversion error'
        Assert ($script:attempts -eq 2) 'Automatic copy gets one fallback attempt'
        $script:attempts=0; $script:CancelConversion=$true
        Assert-Throws { Invoke-Mode 'convert:mp4' 0 @{} } 'Canceled conversion propagates cancellation'
        Assert ($script:attempts -eq 1) 'Canceled conversion never attempts fallback'
    }
    Assert (-not @(Get-ChildItem -LiteralPath $dest -Force -Filter '.mediatoolbox_*').Count) 'Failed and canceled conversions remove temporary files'
    Assert (-not (Test-Path -LiteralPath (Join-Path $dest 'failed input_converted.mp4'))) 'Failed and canceled conversions never publish'

    $mock.BaseName = 'gpu retry'; $mock.CancelRequested = $false
    $mock.Capabilities.Encoders.Remove('h264_qsv'); $mock.Capabilities.Encoders.Remove('h264_amf')
    $settings = @{ Video=@{Codec='libx264';Quality='balanced';Device='auto'}; Audio=@{Codec='copy'} }
    & {
        function Invoke-Step {
            param($Arguments,$Phase,[switch]$LogCommand)
            $encoder = $Arguments[([array]::IndexOf($Arguments,'-c:v')+1)]
            $script:attemptedEncoders += $encoder
            Assert (-not (Test-Path -LiteralPath $Arguments[-1])) 'GPU retry starts with a clean staged path'
            [IO.File]::WriteAllText($Arguments[-1],'fixture')
            if ($encoder -eq 'h264_nvenc') {
                if ($script:CancelGpu) { $script:Ctx.CancelRequested=$true }
                throw 'simulated unavailable NVIDIA device'
            }
        }
        $script:CancelGpu=$false; $script:attemptedEncoders=@()
        $r = Invoke-Mode 'convert:mp4' 0 $settings
        Assert (($script:attemptedEncoders -join ',') -eq 'h264_nvenc,libx264' -and $r.Note -match 'libx264') 'GPU runtime error falls back to the same codec on CPU'
        $script:CancelGpu=$true; $script:attemptedEncoders=@()
        Assert-Throws { Invoke-Mode 'convert:mp4' 0 $settings } 'GPU cancellation blocks output'
        Assert (($script:attemptedEncoders -join ',') -eq 'h264_nvenc') 'GPU cancellation prevents CPU fallback'
    }
    Assert (-not @(Get-ChildItem -LiteralPath $dest -Force -Filter '.mediatoolbox_*').Count) 'GPU retry and cancellation leave no staged files'

    # Mock the compression attempt to test retry policy deterministically.
    $script:Ctx=@{OutputDir=$dest; ItemLength=2000000; CancelRequested=$false; Settings=@{LimitMB=1;CustomTargetMB=1}}
    $script:attempts=0; $script:mockSize=1200000
    function Invoke-CompressAttempt {
        param($Kind,$TargetMB,$Suffix)
        $script:attempts++
        $path=Join-Path $script:Ctx.OutputDir ('mock_'+$script:attempts+'.mp4')
        $length=$script:mockSize
        if ($script:attempts -eq 2 -and $script:mockSize -eq 1200000) { $length=900000 }
        [IO.File]::WriteAllBytes($path,(New-Object byte[] $length))
        return @{Out=$path;Note='mock'}
    }
    $r=Invoke-Compress 'custom'
    Assert ($script:attempts -eq 2 -and (Get-Item -LiteralPath $r.Out).Length -le 1000000) 'Strict size retry accepts compliant result'
    Assert (-not (Test-Path -LiteralPath (Join-Path $dest 'mock_1.mp4'))) 'Oversized attempt removed'
    $script:attempts=0; $script:mockSize=1300000
    Assert-Throws { Invoke-Compress 'custom' } 'Strict size retry fails after bound'
    Assert ($script:attempts -eq 3) 'Three attempt limit'
    # Replace only the inner dispatch to test staging transaction independently.
    function Invoke-ModeCore {
        param($Mode,$Fps)
        $path=Join-Path $script:Ctx.OutputDir 'partial.mp4'
        [IO.File]::WriteAllText($path,'partial')
        if ($Mode -eq 'cancel') { $script:Ctx.CancelRequested=$true; return @{Out=$path} }
        throw 'simulated encoding failure'
    }
    Assert-Throws { Invoke-Mode 'failure' 0 } 'Worker error propagated'
    Assert-Throws { Invoke-Mode 'cancel' 0 } 'Cancellation blocks publication'
    Assert ($script:Ctx.OutputDir -eq $dest) 'Output directory restored after failure/cancellation'
    Assert (@(Get-ChildItem -LiteralPath $dest -Force -Filter '.mediatoolbox_job_*').Count -eq 0) 'Staged folders removed after failure/cancellation'
    Assert (-not (Test-Path -LiteralPath (Join-Path $dest 'partial.mp4'))) 'Partial output never published'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
