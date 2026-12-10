# Run in Windows PowerShell 5.1 with FFmpeg and FFprobe available.
$ErrorActionPreference='Stop'
$env:BAT_DIR=Split-Path -Parent $PSScriptRoot
$source=[IO.File]::ReadAllText((Join-Path $env:BAT_DIR 'mediatoolbox.ps1')).Replace([Environment]::NewLine,[string][char]10)
$m=[regex]::Match($source,'(?ms)^\$EngineCode = @''\n(.*?)\n''@')
. ([scriptblock]::Create($m.Groups[1].Value))
function Check($condition,[string]$label) { if (-not $condition) { throw "FAIL: $label" }; Write-Host "PASS: $label" }
function Reject([scriptblock]$run,[string]$label) { $failed=$false; try { $null=& $run } catch { $failed=$true }; Check $failed $label }
function Fixture([string[]]$options) { & $ff -hide_banner -loglevel error @options; if ($LASTEXITCODE) { throw 'Fixture generation failed.' } }
function Probe([string]$file) { Read-MediaInfo $fp $file }
$ff=Resolve-Tool 'ffmpeg.exe'; $fp=Resolve-Tool 'ffprobe.exe'
if (-not ($ff -and $fp)) { throw 'FFmpeg and FFprobe are required.' }
$parent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
$temp=[IO.Path]::GetFullPath((Join-Path $parent ('mediatoolbox_release_'+[guid]::NewGuid().ToString('N'))))
if (-not $temp.StartsWith($parent,[StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid fixture directory.' }
$null=New-Item -ItemType Directory -Path $temp
try {
    $dest=Join-Path $temp 'out'; $null=New-Item -ItemType Directory -Path $dest
    $a=Join-Path $temp "clip one's amp & video.mp4"; $b=Join-Path $temp 'clip two.mp4'
    $p1=Join-Path $temp 'frame red.png'; $p2=Join-Path $temp 'frame blue.png'
    Fixture @('-f','lavfi','-i','testsrc2=size=160x120:rate=12','-f','lavfi','-i','sine=frequency=600:sample_rate=44100','-t','2','-c:v','libx264','-c:a','aac',$a)
    Fixture @('-f','lavfi','-i','testsrc2=size=192x144:rate=15','-t','1','-c:v','libx264',$b)
    Fixture @('-f','lavfi','-i','color=red:size=16x24','-frames:v','1','-update','1',$p1)
    Fixture @('-f','lavfi','-i','color=blue:size=40x16','-frames:v','1','-update','1',$p2)
    $hash=(Get-FileHash -LiteralPath $a).Hash
    $script:Ctx=New-Ctx $a $dest
    $script:Ctx.Settings.HwDecode=''
    if ($script:Ctx.Capabilities.Encoders.ContainsKey('libaom-av1')) {
        $opt=@{Video=@{Codec='libaom-av1';Quality='balanced';Speed='fast'};Audio=@{Codec='copy'}}
        $profile=Get-ConvertProfiles | Where-Object Id -eq 'mp4'
        $argsPlan=(Get-ConvertArguments $script:Ctx $profile 'x.mp4' -Settings $opt).Args -join ' '
        Check ($argsPlan -match '-cpu-used 8' -and $argsPlan -notmatch '-preset') 'AV1 uses its own CPU speed flags'
        $r=Invoke-Mode 'convert:mp4' 0 $opt
        Check ((Probe $r.Out).Video[0].codec_name -eq 'av1') 'Explicit AV1 produces an AV1 stream in MP4'
    } else { Write-Host 'SKIP: libaom AV1 encoder unavailable' }
    $opt=@{Video=@{Codec='auto';Speed='fast'};Audio=@{Codec='copy'}}
    $profile=Get-ConvertProfiles | Where-Object Id -eq 'mp4'
    $plan=Get-ConvertArguments $script:Ctx $profile 'x.mp4' -Settings $opt
    Check ($plan.VideoEncoder -eq 'libx264' -and ($plan.Args -join ' ') -match '-preset fast') 'Explicit CPU speed applies to H.264 and disables copy'
    $r=Invoke-WorkOrder @($a,$p1,$b) 'convert:avi' 0 $null $false
    Check (($r.Results.Status -join ',') -eq 'Done,Failed,Done' -and $r.Results[2].Path -eq $b) 'Mixed batch reports incompatible file and continues in order'
    $r=Invoke-WorkOrder @($b,$a) 'split' 0 @{SplitAudioExtension='wav'} $false
    Check (($r.Results.Status -join ',') -eq 'Done,Done' -and -not $r.Results[0].Second -and [IO.Path]::GetExtension($r.Results[1].Second) -eq '.wav') 'Batch split applies the chosen extension only to files containing audio'
    $r=Invoke-WorkOrder @($a,$a) 'convert:avi' 0 $null $false
    Check ($r.Results[0].Out -ne $r.Results[1].Out) 'Batch collisions allocate distinct outputs'
    $r=Invoke-WorkOrder @($a,$b) 'convert:avi' 0 $null $true
    Check ((Split-Path -Parent $r.Results[0].Out) -eq $temp) 'Batch source-folder mode places output beside input'
    $script:Ctx.CancelRequested=$true
    $r=Invoke-WorkOrder @($a,$b) 'convert:avi' 0 $null $false
    Check (($r.Results.Status -join ',') -eq 'Canceled,Canceled') 'Canceled queue marks unstarted jobs'
    $script:Ctx.CancelRequested=$false

    $r=Invoke-Mode 'edit:trim' 0 @{Start='00:00:00.5';End='1.5';Method='Accurate'}
    Check ([math]::Abs((Probe $r.Out).Duration-1) -lt 0.2) 'Accurate trim produces requested duration'
    $r=Invoke-Mode 'edit:trim' 0 @{Start='0';End='1';Method='Fast copy'}
    Check ((Probe $r.Out).Video[0].codec_name -eq 'h264') 'Fast trim preserves the video codec'
    Reject { Invoke-Mode 'edit:trim' 0 @{Start='1.8';End='1'} } 'Trim rejects reversed timestamps'
    foreach ($job in @(
        @{Mode='resize'; Options=@{Size='80x80'}; W=80; H=60}
        @{Mode='crop'; Options=@{Region='80:60:6:8'}; W=80; H=60}
        @{Mode='rotate'; Options=@{Direction='Right 90'}; W=120; H=160}
    )) {
        $r=Invoke-Mode ('edit:'+$job.Mode) 0 $job.Options
        $v=(Probe $r.Out).Video[0]
        Check ($v.width -eq $job.W -and $v.height -eq $job.H) "$($job.Mode) produces the expected dimensions"
    }
    Reject { Invoke-Mode 'edit:crop' 0 @{Region='160:120:4:4'} } 'Crop rejects out-of-bounds region'
    $r=Invoke-Mode 'edit:fps' 0 @{Fps='6'}
    Check ((Probe $r.Out).Video[0].avg_frame_rate -eq '6/1') 'Frame-rate adjustment produces requested FPS'
    $r=Invoke-Mode 'edit:speed' 0 @{Speed='2'}
    $info=Probe $r.Out
    Check ($info.Audio.Count -eq 1 -and $info.Duration -lt 1.2) 'Playback speed changes duration and retains audio'
    foreach ($mode in @('volume','normalize')) {
        $r=Invoke-Mode ('edit:'+$mode) 0 @{Gain='9'}
        Check ((Probe $r.Out).Audio.Count -eq 1) "$mode produces playable audio"
    }
    $r=Invoke-Mode 'edit:mute' 0 @{}
    $info=Probe $r.Out
    Check ($info.Audio.Count -eq 0 -and $info.Video[0].codec_name -eq 'h264') 'Mute copies video and removes audio'
    $r=Invoke-Mode 'edit:gif' 0 @{Fps='5';Width='80';Colors='16';Dither='none';Duration='1'}
    $v=(Probe $r.Out).Video[0]
    Check ($v.width -eq 80 -and $v.nb_frames -eq 5) 'Custom GIF honors width, FPS and length'
    foreach ($format in @('jpg','png','webp')) {
        if ($format -eq 'webp' -and -not $script:Ctx.Capabilities.Encoders.ContainsKey('libwebp')) { Write-Host 'SKIP: WebP encoder unavailable'; continue }
        $r=Invoke-Mode 'edit:frames' 0 @{Fps='2';Format=$format}
        Check (@(Get-ChildItem -LiteralPath $r.Out -Filter "*.$format").Count -eq 4) "Extraction writes four $format frames"
    }

    $r=Invoke-WorkOrder @($a,$a) 'edit:join' 0 @{Method='Copy'} $false
    Check ((Probe $r.Out).Duration -gt 3.8 -and $r.Note -match 'stream copy') 'Matching clips join by stream copy'
    Reject { Invoke-WorkOrder @($a,$b) 'edit:join' 0 @{Method='Copy'} $false } 'Copy join rejects mismatched clips'
    $r=Invoke-WorkOrder @($b,$a) 'edit:join' 0 @{Method='Auto';Size='160x120';Fps='12'} $false
    $info=Probe $r.Out
    Check ($info.Duration -gt 2.8 -and $info.Video[0].width -eq 160 -and $info.Audio[0].sample_rate -eq 48000) 'Join normalizes video and fills missing audio'
    $script:Ctx=New-Ctx $p2 $dest
    $r=Invoke-WorkOrder @($p2,$p1) 'edit:sequence' 0 @{Size='80x60';Fps='2';Format='mp4'} $false
    $v=(Probe $r.Out).Video[0]
    Check ($v.width -eq 80 -and $v.height -eq 60 -and $v.nb_frames -eq 2) 'Sequence normalizes mixed image dimensions'

    $sub=Join-Path $temp 'subtitle.srt'; $attachment=Join-Path $temp 'attachment.txt'; $chapters=Join-Path $temp 'chapters.txt'
    $tracks=Join-Path $temp 'tracks.mkv'
    [IO.File]::WriteAllLines($sub,@('1','00:00:00,000 --> 00:00:01,000','A subtitle',''))
    [IO.File]::WriteAllText($attachment,'Attachment content')
    [IO.File]::WriteAllLines($chapters,@(';FFMETADATA1','[CHAPTER]','TIMEBASE=1/1000','START=0','END=1000','title=Chapter one'))
    Fixture @('-i',$a,'-f','lavfi','-i','sine=frequency=440:sample_rate=48000','-i',$sub,'-f','ffmetadata','-i',$chapters,
        '-t','2','-map','0:v','-map','0:a','-map','1:a','-map','2:s','-map_chapters','3','-c:v','copy','-c:a','aac','-c:s','srt',
        '-attach',$attachment,'-metadata:s:t','mimetype=text/plain','-metadata:s:a:0','language=eng','-metadata:s:a:1','language=jpn','-metadata','title=Original title',$tracks)
    $script:Ctx=New-Ctx $tracks $dest
    $r=Invoke-Mode 'convert:mkv' 0 @{Tracks=@{Audio=@(2,1);Subtitles=@(3);Attachments=@(4);Chapters=$true;Tags=@{Title='New "title" & name'}}}
    $info=Probe $r.Out
    $outAudio=@($info.Streams | Where-Object codec_type -eq 'audio')
    Check (($outAudio.tags.language -join ',') -eq 'jpn,eng') 'Primary audio goes first and additional audio retains language'
    Check (@($info.Streams | Where-Object codec_type -eq 'attachment').Count -eq 1) 'MKV copies selected attachment'
    Check (@($info.Streams | Where-Object codec_type -eq 'subtitle').Count -eq 1) 'MKV copies selected subtitle'
    Check ($info.Chapters.Count -eq 1 -and $info.Tags.title -ceq 'New "title" & name') 'Selected chapters and edited tags survive'
    $r=Invoke-Mode 'convert:mp4' 0 @{Tracks=@{Audio=@();Subtitles=@(3);Chapters=$false;Metadata='strip'}}
    $info=Probe $r.Out
    Check ($info.Audio.Count -eq 0 -and @($info.Streams | Where-Object codec_name -eq 'mov_text').Count -eq 1) 'MP4 removes audio and converts selected text subtitle'
    Check ($info.Chapters.Count -eq 0 -and -not $info.Tags.title) 'Chapter and source tag removal applies'
    Check ((Get-FileHash -LiteralPath $a).Hash -eq $hash) 'Source hashes are preserved'
    Check (-not @(Get-ChildItem -LiteralPath $dest -Force -Filter '.mediatoolbox_*').Count) 'Completed and rejected jobs clean their stage'
} finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
