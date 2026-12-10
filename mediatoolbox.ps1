# =====================================================================
#  Media Toolbox GUI - part 1: engine (runs in any runspace)
#  All functions read shared state from $script:Ctx (a hashtable).
# =====================================================================

$EngineCode = @'
function Resolve-Tool {
    param([string]$Name)
    $base = $env:BAT_DIR
    if ($base) {
        $local = Join-Path $base $Name
        if (Test-Path -LiteralPath $local -PathType Leaf) { return $local }
    }
    $cmd = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Read-MediaInfo {
    param([string]$Ffprobe, [string]$Path)
    $raw = & $Ffprobe -v error -show_streams -show_format -show_chapters -show_data_hash sha256 -of json $Path
    if ($LASTEXITCODE -ne 0) { throw 'ffprobe could not read this file.' }
    $probe = ($raw -join "`n") | ConvertFrom-Json
    $dur = 0.0
    $null = [double]::TryParse([string]$probe.format.duration,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$dur)
    if ([double]::IsNaN($dur) -or [double]::IsInfinity($dur)) { $dur=0.0 }
    $video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' -and $_.disposition.attached_pic -ne 1 } | Select-Object -First 1)
    $audio = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' } | Select-Object -First 1)
    return @{ Duration = $dur; Video = $video; Audio = $audio; Streams = @($probe.streams); Chapters = @($probe.chapters | Where-Object { $_ }); Tags=$probe.format.tags; MediaType = (Get-MediaType $probe $video $audio $Path) }
}


# Conversion registry: id | category | extension | muxer | video encoder | audio encoder |
# safe video copy codecs | safe audio copy codecs | encoding options.
# Keep this table the single source of truth for GUI and console targets.
function Get-ConvertProfiles {
    $data = @"
mp4|Video|mp4|mp4|libx264|aac|h264,hevc|aac,mp3|-preset medium -crf 20 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 192k -movflags +faststart
mkv|Video|mkv|matroska|libx264|aac|h264,hevc,vp8,vp9,av1,mpeg4,mpeg2video|aac,mp3,opus,vorbis,flac,ac3,pcm_s16le|-preset medium -crf 20 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 192k
mov|Video|mov|mov|libx264|aac|h264,hevc|aac,alac,mp3,pcm_s16le|-preset medium -crf 20 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 192k -movflags +faststart
m4v|Video|m4v|mp4|libx264|aac|h264,hevc|aac,mp3|-preset medium -crf 20 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 192k -movflags +faststart
flv|Video|flv|flv|libx264|aac|h264|aac,mp3|-preset medium -crf 20 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 192k
ts|Video|ts|mpegts|libx264|aac|h264,hevc|aac,mp3|-preset medium -crf 20 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 192k
avi|Video|avi|avi|mpeg4|libmp3lame|mpeg4,mjpeg|mp3,pcm_s16le|-q:v 3 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 192k
webm|Video|webm|webm|libvpx-vp9|libopus|vp8,vp9,av1|opus,vorbis|-crf 30 -b:v 0 -pix_fmt yuv420p -b:a 160k
wmv|Video|wmv|asf|wmv2|wmav2|wmv2,wmv3|wmav2|-q:v 3 -b:a 192k
asf|Video|asf|asf|wmv2|wmav2|wmv2,wmv3|wmav2|-q:v 3 -b:a 192k
mpeg|Video|mpeg|mpeg|mpeg2video|mp2|mpeg2video|mp2|-q:v 3 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -r 25 -ar 48000 -b:a 192k
vob|Video|vob|vob|mpeg2video|mp2|mpeg2video|mp2|-q:v 3 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -r 25 -ar 48000 -b:a 192k
3gp|Video|3gp|3gp|libx264|aac|h264|aac|-preset medium -crf 22 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 128k
3g2|Video|3g2|3g2|libx264|aac|h264|aac|-preset medium -crf 22 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -b:a 128k
ogv|Video|ogv|ogg|libtheora|libvorbis|theora|vorbis|-q:v 7 -q:a 5 -pix_fmt yuv420p
mxf|Video|mxf|mxf|mpeg2video|pcm_s16le|||-q:v 3 -pix_fmt yuv422p -vf scale=1920:1080:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=1920:1080:(ow-iw)/2:(oh-ih)/2,setsar=1 -r 25 -ar 48000 -ac 2
mp3|Audio|mp3|mp3||libmp3lame||mp3|-b:a 320k
wav|Audio|wav|wav||pcm_s16le||pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le|
ogg|Audio|ogg|ogg||libvorbis||vorbis|-q:a 5
flac|Audio|flac|flac||flac||flac|-compression_level 8
aac|Audio|aac|adts||aac||aac|-b:a 192k
m4a|Audio|m4a|ipod||aac||aac|-b:a 192k
opus|Audio|opus|opus||libopus||opus|-b:a 160k
wma|Audio|wma|asf||wmav2||wmav2|-b:a 192k
aiff|Audio|aiff|aiff||pcm_s16be||pcm_s16be,pcm_s24be,pcm_s32be|
ac3|Audio|ac3|ac3||ac3||ac3|-b:a 384k -ar 48000
eac3|Audio|eac3|eac3||eac3||eac3|-b:a 384k -ar 48000
mp2|Audio|mp2|mp2||mp2||mp2|-b:a 192k -ar 48000 -ac 2
alac|Audio|m4a|ipod||alac||alac|
amr|Audio|amr|amr||libopencore_amrnb||amr_nb|-ar 8000 -ac 1 -b:a 12.2k
caf|Audio|caf|caf||pcm_s16le||pcm_s16le,pcm_s24le,pcm_s32le|
au|Audio|au|au||pcm_s16be||pcm_s16be|
mka|Audio|mka|matroska||flac||aac,mp3,opus,vorbis,flac,alac,ac3,pcm_s16le|
w64|Audio|w64|w64||pcm_s16le||pcm_s16le,pcm_s24le,pcm_s32le|
wv|Audio|wv|wv||wavpack||wavpack|
img_jpg|Image|jpg|image2|mjpeg||||-q:v 2
img_png|Image|png|image2|png||||
img_webp|Image|webp|webp|libwebp||||-quality 90
img_bmp|Image|bmp|image2|bmp||||
img_tiff|Image|tiff|image2|tiff||||
img_gif|Image|gif|gif|gif||||
img_ico|Image|ico|ico|png||||-vf scale=256:256:force_original_aspect_ratio=decrease -pix_fmt rgba
img_tga|Image|tga|image2|targa||||
img_avif|Image|avif|avif|libaom-av1||||-crf 18 -b:v 0 -still-picture 1 -pix_fmt yuv444p
img_jxl|Image|jxl|image2|libjxl||||-distance 0
img_jp2|Image|jp2|image2|jpeg2000||||-format jp2
img_j2k|Image|j2k|image2|jpeg2000||||-format j2k
img_dds|Image|dds|image2|dds||||
img_exr|Image|exr|image2|exr||||-pix_fmt gbrpf32le
img_hdr|Image|hdr|image2|hdr||||-pix_fmt gbrpf32le
img_qoi|Image|qoi|image2|qoi||||
img_pbm|Image|pbm|image2|pbm||||
img_pgm|Image|pgm|image2|pgm||||
img_ppm|Image|ppm|image2|ppm||||
img_pcx|Image|pcx|image2|pcx||||
img_sgi|Image|sgi|image2|sgi||||
anim_gif|AnimatedImage|gif|gif|gif||||
anim_webp|AnimatedImage|webp|webp|libwebp_anim||||-quality 85 -loop 0
anim_apng|AnimatedImage|apng|apng|apng||||-plays 0
anim_avif|AnimatedImage|avif|avif|libaom-av1||||-crf 30 -b:v 0 -pix_fmt yuv420p
"@
    foreach ($line in ($data -split '\r?\n')) {
        if (-not $line.Trim()) { continue }
        $x = $line.Split('|')
        $label = $x[2].ToUpperInvariant()
        if ($x[0] -eq 'alac') { $label = 'ALAC (M4A)' }
        if ($x[0] -eq 'm4a') { $label = 'M4A (AAC)' }
        [pscustomobject]@{ Id=$x[0]; Group=$x[1]; Ext=$x[2]; Mux=$x[3]; V=$x[4]; A=$x[5];
            CopyV=@($x[6] -split ',' | Where-Object { $_ }); CopyA=@($x[7] -split ',' | Where-Object { $_ });
            Options=@($x[8] -split ' ' | Where-Object { $_ }); Label=$label }
    }
}

function Get-FfmpegCapabilities {
    param([string]$Ffmpeg)
    if ($script:CapabilityCache -and $script:CapabilityCache.Tool -eq $Ffmpeg) { return $script:CapabilityCache }
    $enc = @{}; $mux = @{}
    foreach ($line in (& $Ffmpeg -hide_banner -encoders 2>$null)) {
        if ($line -match '^\s*[VAS][A-Z.]{5}\s+(\S+)\s') { $enc[$matches[1]] = $true }
    }
    foreach ($line in (& $Ffmpeg -hide_banner -muxers 2>$null)) {
        if ($line -match '^\s*[D.]?\s*E\s+(\S+)\s') {
            foreach ($name in ($matches[1] -split ',')) { $mux[$name] = $true }
        }
    }
    if (-not $enc.Count -or -not $mux.Count) { throw 'Could not read FFmpeg encoder/muxer capabilities.' }
    $script:CapabilityCache = @{ Tool=$Ffmpeg; Encoders=$enc; Muxers=$mux }
    return $script:CapabilityCache
}

function Get-CanonicalExtension {
    param([string]$Ext)
    switch ($Ext.TrimStart('.').ToLowerInvariant()) {
        'jpeg' { 'jpg' }; 'tif' { 'tiff' }; 'aif' { 'aiff' }; 'mpg' { 'mpeg' }
        default { $Ext.TrimStart('.').ToLowerInvariant() }
    }
}

function Get-MediaType {
    param($Probe, $Video, $Audio, [string]$Path)
    if (-not $Video.Count) {
        if ($Audio.Count) { return 'Audio' }
        throw 'No supported audio or visual stream was found.'
    }
    if ($Audio.Count) { return 'Video' }
    $ext = Get-CanonicalExtension ([IO.Path]::GetExtension($Path))
    $fmt = [string]$Probe.format.format_name
    $images = @('jpg','png','webp','bmp','tiff','gif','ico','tga','avif','heic','heif','jxl','jp2','j2k','dds','psd','exr','hdr','qoi','pbm','pgm','ppm','pcx','sgi','apng')
    $v = $Video[0]
    $imageLike = ($ext -in $images -or $Probe.format.tags.major_brand -in @('avif','avis','heic','heix','mif1','msf1') -or $fmt -match '(^|,)(image2|image2pipe|gif|apng|webp|ico)(,|$)' -or $fmt -match '_pipe$')
    if (-not $imageLike) { return 'Video' }
    if ($fmt -match '(^|,)(mov|mp4|matroska|avi|mpegts|asf|flv)(,|$)' -and $ext -notin @('avif','heic','heif') -and $Probe.format.tags.major_brand -notin @('avif','avis','heic','heix','mif1','msf1')) { return 'Video' }
    if ($fmt -match '(^|,)apng(,|$)' -or $Probe.format.tags.major_brand -eq 'avis') { return 'AnimatedImage' }
    if ($ext -in @('gif','avif','webp') -or $fmt -match '(^|,)(gif|webp)(,|$)') {
        $n = 0L
        if ([long]::TryParse([string]$v.nb_frames,[ref]$n) -and $n -gt 1) { return 'AnimatedImage' }
        if ($ext -eq 'webp' -or $fmt -match 'webp') {
            # VP8X animation bit is independent of FFprobe's often missing frame count.
            $stream = [IO.File]::OpenRead($Path)
            try {
                $bytes = New-Object byte[] 21
                $count = $stream.Read($bytes,0,21)
                if ($count -eq 21 -and [Text.Encoding]::ASCII.GetString($bytes,12,4) -eq 'VP8X' -and ($bytes[20] -band 2)) { return 'AnimatedImage' }
            } finally { $stream.Dispose() }
        }
        if ($ext -eq 'avif' -and $Probe.format.tags.major_brand -eq 'avis') { return 'AnimatedImage' }
        if ($fmt -eq 'gif' -and $n -ne 1) {
            # If the demuxer does not report a count, keep the animation rather than truncate it.
            return 'AnimatedImage'
        }
    }
    return 'Image'
}

function Get-ConvertFormats {
    param($Ctx,[switch]$Advanced)
    $caps = $Ctx.Capabilities
    $source = Get-CanonicalExtension $Ctx.Ext
    foreach ($profile in (Get-ConvertProfiles)) {
        $allowed = switch ($Ctx.MediaType) {
            'Video' { $profile.Group -in @('Video','AnimatedImage') -or ($profile.Group -eq 'Audio' -and $Ctx.Audio.Count -gt 0) }
            'Audio' { $profile.Group -eq 'Audio' }
            'Image' { $profile.Group -eq 'Image' }
            'AnimatedImage' { $profile.Group -in @('Video','AnimatedImage','Image') }
        }
        if (-not $allowed -or -not $caps.Muxers.ContainsKey($profile.Mux)) { continue }
        if ($profile.Ext -eq $source) {
            $differentM4a = ($source -eq 'm4a' -and $Ctx.Audio.Count -and (($profile.Id -eq 'alac' -and $Ctx.Audio[0].codec_name -ne 'alac') -or ($profile.Id -eq 'm4a' -and $Ctx.Audio[0].codec_name -ne 'aac')))
            $firstFrame = ($Ctx.MediaType -eq 'AnimatedImage' -and $profile.Group -eq 'Image')
            if (-not $Advanced -and -not $differentM4a -and -not $firstFrame) { continue }
        }
        # Only offer encodable profiles, or profiles that can remux the existing streams.
        $needsAudio = ($profile.Group -eq 'Audio' -or ($profile.Group -eq 'Video' -and $Ctx.Audio.Count -gt 0))
        $vCopy = ($Ctx.Video.Count -gt 0 -and $Ctx.Video[0].codec_name -in $profile.CopyV -and $Ctx.MediaType -eq 'Video')
        $aCopy = ($Ctx.Audio.Count -gt 0 -and $Ctx.Audio[0].codec_name -in $profile.CopyA)
        if ($profile.Id -eq 'anim_gif' -and (-not $caps.Encoders.ContainsKey('png') -or -not $caps.Muxers.ContainsKey('image2'))) { continue }
        if ($Advanced -and $profile.Id -ne 'anim_gif') {
            if ($profile.V -and -not @(Get-ConvertStreamChoices $Ctx $profile 'Video').Count) { continue }
            if ($needsAudio -and -not @(Get-ConvertStreamChoices $Ctx $profile 'Audio').Count) { continue }
        } else {
            if ($profile.V -and -not $caps.Encoders.ContainsKey($profile.V) -and -not $vCopy) { continue }
            if ($needsAudio -and -not $caps.Encoders.ContainsKey($profile.A) -and -not $aCopy) { continue }
        }
        $profile
    }
}

function Get-ConvertHardwareEncoders {
    param($Ctx,$Profile)
    if ($Profile.Id -notin @('mp4','mkv')) { return }
    foreach ($device in $Ctx.Settings.GpuEncoders) {
        if ($device.Encoder -in @('h264_nvenc','h264_qsv','h264_amf') -and $Ctx.Capabilities.Encoders.ContainsKey($device.Encoder)) {
            $device
        }
    }
}

function Get-ConvertDeviceChoices {
    param($Ctx,$Profile,[string]$Encoder)
    if ($Encoder -ne 'libx264') { return }
    $devices = @(Get-ConvertHardwareEncoders $Ctx $Profile)
    if (-not $devices.Count) { return }
    if ($Ctx.Capabilities.Encoders.ContainsKey('libx264')) {
        [pscustomobject]@{ Id='cpu'; Label='CPU' }
    }
    [pscustomobject]@{ Id='auto'; Label='Auto (GPU, then CPU if available)' }
    foreach ($device in $devices) {
        [pscustomobject]@{ Id=$device.Name.ToLowerInvariant(); Label=($device.Name + ' only') }
    }
}

function Get-ConvertStreamChoices {
    param($Ctx,$Profile,[string]$Stream)
    if ($Profile.Id -eq 'anim_gif') { return }
    $encoders = $Ctx.Capabilities.Encoders
    if ($Stream -eq 'Video') {
        if (-not $Profile.V) { return }
        $default = $Profile.V
        $canCopy = ($Ctx.MediaType -eq 'Video' -and $Ctx.Video[0].codec_name -in $Profile.CopyV)
        $alternates = @()
        if ($Profile.Id -in @('mp4','mkv')) { $alternates = @('libx265','libaom-av1') }
        if ($Profile.Id -eq 'webm') { $alternates = @('libaom-av1') }
    } else {
        if (-not $Profile.A -or -not $Ctx.Audio.Count) { return }
        $default = $Profile.A
        $canCopy = ($Ctx.Audio[0].codec_name -in $Profile.CopyA)
        $alternates = switch ($Profile.Id) {
            'mp4' { 'libmp3lame' }
            'mkv' { 'libmp3lame'; 'libopus'; 'flac' }
        }
    }
    $hasHardware = ($Stream -eq 'Video' -and $default -eq 'libx264' -and @(Get-ConvertHardwareEncoders $Ctx $Profile).Count -gt 0)
    if ($canCopy -or $encoders.ContainsKey($default) -or $hasHardware) {
        [pscustomobject]@{ Id='auto'; Label='Automatic'; Encoder=$default }
    }
    if ($canCopy) { [pscustomobject]@{ Id='copy'; Label='Copy original stream'; Encoder='' } }
    foreach ($encoder in (@($default) + $alternates)) {
        if (-not $encoder -or (-not $encoders.ContainsKey($encoder) -and -not ($hasHardware -and $encoder -eq $default))) { continue }
        $name = switch ($encoder) {
            'libx264' { 'H.264' }
            'libx265' { 'H.265 (HEVC)' }
            'libvpx-vp9' { 'VP9' }
            'libaom-av1' { 'AV1' }
            'libmp3lame' { 'MP3' }
            'aac' { 'AAC' }
            'libopus' { 'Opus' }
            'flac' { 'FLAC' }
            'mjpeg' { 'JPEG' }
            'png' { 'PNG' }
            'libwebp' { 'WebP' }
            default { $encoder }
        }
        [pscustomobject]@{ Id=$encoder; Label=('Encode ' + $name); Encoder=$encoder }
    }
}

function Get-ConvertQuality {
    param([string]$Encoder)
    $data = switch ($Encoder) {
        'libx264' { '-crf|CRF|1|51|18|23|28|' }
        'libx265' { '-crf|CRF|1|51|20|25|30|' }
        'libvpx-vp9' { '-crf|CRF|1|63|24|30|38|' }
        'libaom-av1' { '-crf|CRF|1|63|24|32|40|' }
        'libmp3lame' { '-q:a|VBR quality|0|9|0|3|6|' }
        'aac' { '-b:a|Bitrate (kbps)|32|320|256|192|96|k' }
        'libopus' { '-b:a|Bitrate (kbps)|32|256|192|128|64|k' }
        'flac' { '-compression_level|Compression level|0|12|12|8|2|' }
        'mjpeg' { '-q:v|Quantizer|2|31|2|4|8|' }
        'png' { '-compression_level|Compression level|0|9|9|6|1|' }
        'libwebp' { '-quality|Quality|0|100|92|80|60|' }
        default { return }
    }
    $fields = $data.Split('|')
    $labels = @('High quality','Balanced','Smaller file')
    if ($fields[0] -eq '-compression_level') { $labels = @('Maximum compression','Balanced','Fast compression') }
    [pscustomobject]@{
        Flag=$fields[0]; Label=$fields[1]; Min=[int]$fields[2]; Max=[int]$fields[3]; Suffix=$fields[7]
        Presets=@(
            [pscustomobject]@{ Id='high'; Label=$labels[0]; Value=$fields[4] }
            [pscustomobject]@{ Id='balanced'; Label=$labels[1]; Value=$fields[5] }
            [pscustomobject]@{ Id='small'; Label=$labels[2]; Value=$fields[6] }
        )
    }
}

function Get-ConvertSpeedChoices {
    param([string]$Encoder)
    if ($Encoder -notin @('libx264','libx265','libaom-av1')) { return }
    [pscustomobject]@{Id=''; Label='Default'}
    [pscustomobject]@{Id='fast'; Label='Fast'}
    [pscustomobject]@{Id='medium'; Label='Medium'}
    [pscustomobject]@{Id='slow'; Label='Slow'}
}

function Get-AudioSourcePrecision {
    param($Audio)
    if ($Audio.codec_name -notmatch '^(pcm_|flac$|alac$|wavpack$)') { return }
    if ($Audio.sample_fmt -in @('flt','fltp')) { return 'f32' }
    if ($Audio.sample_fmt -in @('dbl','dblp')) { return 'f64' }
    $bits = 0
    $null = [int]::TryParse([string]$Audio.bits_per_raw_sample,[ref]$bits)
    if (-not $bits) { $null = [int]::TryParse([string]$Audio.bits_per_sample,[ref]$bits) }
    if (-not $bits) {
        $bits = switch -Regex ($Audio.sample_fmt) { '^u8' { 8 }; '^s16' { 16 }; '^s32' { 32 } }
    }
    if ($bits -gt 24) { return 's32' }
    if ($bits -gt 16) { return 's24' }
    if ($bits -gt 0) { return 's16' }
}

function Get-ConvertPcmEndian {
    param($Profile,[string]$Encoder)
    if ($Encoder -eq 'pcm_s16le' -and $Profile.Id -in @('wav','w64','caf')) { return 'le' }
    if ($Encoder -eq 'pcm_s16be' -and $Profile.Id -in @('aiff','au')) { return 'be' }
}

function Get-AudioFidelityControls {
    param($Ctx,$Profile,[string]$Encoder)
    $endian = Get-ConvertPcmEndian $Profile $Encoder
    if (-not $endian -and $Encoder -notin @('flac','aac','libmp3lame','libopus')) { return }
    $audio = $Ctx.Audio[0]
    $common = @(8000,11025,12000,16000,22050,24000,32000,44100,48000,88200,96000,176400,192000)
    $rates = switch ($Encoder) {
        'libmp3lame' { $common | Where-Object { $_ -le 48000 } }
        'libopus' { 48000 }
        'aac' { 7350; $common | Where-Object { $_ -le 96000 }; 64000 }
        default {
            $common
            if ([int]$audio.sample_rate -ge 8000 -and [int]$audio.sample_rate -le 192000) { [int]$audio.sample_rate }
        }
    }
    $rateChoices = @([pscustomobject]@{ Id=''; Label='Default' })
    foreach ($rate in ($rates | Sort-Object -Unique)) {
        $label = "$rate Hz"
        if ($rate -eq [int]$audio.sample_rate) { $label += ' (source)' }
        $rateChoices += [pscustomobject]@{ Id=[string]$rate; Label=$label }
    }
    [pscustomobject]@{ Key='Rate'; Label='Sample rate'; Choices=$rateChoices }

    $layouts = @('mono','stereo')
    if (($endian -and $Profile.Id -ne 'au') -or $Encoder -eq 'flac') {
        $layouts += @('5.1','5.1(side)','7.1')
        if ($audio.channel_layout -match '^[0-9]+(\.[0-9]+)?(\([a-z]+\))?$') { $layouts += $audio.channel_layout }
    }
    $layoutChoices = @([pscustomobject]@{ Id=''; Label='Default' })
    foreach ($layout in ($layouts | Select-Object -Unique)) {
        $label = $layout
        if ($layout -eq $audio.channel_layout) { $label += ' (source)' }
        $layoutChoices += [pscustomobject]@{ Id=$layout; Label=$label }
    }
    [pscustomobject]@{ Key='Layout'; Label='Channel layout'; Choices=$layoutChoices }

    if ($endian -or $Encoder -eq 'flac') {
        $depthChoices = @([pscustomobject]@{ Id=''; Label='Match source when possible' })
        $depths = [ordered]@{ s16='16-bit integer'; s24='24-bit integer'; s32='32-bit integer'; f32='32-bit float'; f64='64-bit float' }
        foreach ($depth in $depths.Keys) {
            if ($endian -and -not $Ctx.Capabilities.Encoders.ContainsKey("pcm_$depth$endian")) { continue }
            if (-not $endian -and $depth -notin @('s16','s24')) { continue }
            $depthChoices += [pscustomobject]@{ Id=$depth; Label=$depths[$depth] }
        }
        [pscustomobject]@{ Key='Depth'; Label='Sample precision'; Choices=$depthChoices }
    }
}

function Get-AudioFidelityPlan {
    param($Ctx,$Profile,[string]$Encoder,$Fidelity)
    $audio = $Ctx.Audio[0]
    $controls = @(Get-AudioFidelityControls $Ctx $Profile $Encoder)
    foreach ($key in $Fidelity.Keys) {
        $control = $controls | Where-Object Key -eq $key
        if (-not $control -or [string]$Fidelity[$key] -notin $control.Choices.Id) {
            throw ("Audio " + $key.ToLowerInvariant() + " setting '$($Fidelity[$key])' is unavailable for $Encoder in $($Profile.Label).")
        }
    }
    $plan = @{ Encoder=$Encoder; Options=@{}; Expected=@{}; Notes=@() }
    $sourceDepth = Get-AudioSourcePrecision $audio
    $endian = Get-ConvertPcmEndian $Profile $Encoder
    if ($endian -or $Encoder -eq 'flac') {
        $depth = [string]$Fidelity.Depth
        if (-not $depth) {
            $depth = $sourceDepth
            if (-not $depth) { $depth = 's16' }
            if ($endian -and -not $Ctx.Capabilities.Encoders.ContainsKey("pcm_$depth$endian")) { $depth = 's16' }
            if (-not $endian -and $depth -notin @('s16','s24')) { $depth = 's24' }
        }
        if ($sourceDepth -and $depth -ne $sourceDepth) {
            $names = @{ s16='16-bit integer';s24='24-bit integer';s32='32-bit integer';f32='32-bit float';f64='64-bit float' }
            $plan.Notes += "Audio precision will change from $($names[$sourceDepth]) to $($names[$depth])."
        }
        if ($audio.codec_name -in @('aac','mp3','opus','vorbis','ac3','eac3','mp2','wmav2','amr_nb','amr_wb')) {
            $plan.Notes += 'Lossless output preserves the decoded audio at the chosen precision. Losses from earlier encoding remain.'
        }
        if ($endian) { $plan.Encoder = "pcm_$depth$endian" }
        elseif ($depth -eq 's24') {
            $plan.Options['-sample_fmt:a'] = 's32'
            $plan.Options['-bits_per_raw_sample'] = '24'
        } else { $plan.Options['-sample_fmt:a'] = 's16' }
        $plan.Expected.Depth = $depth
        if ([int]$audio.sample_rate) { $plan.Expected.Rate = [int]$audio.sample_rate }
        if (-not $Fidelity.Layout) {
            $plan.Expected.Channels = [int]$audio.channels
            if ($Profile.Id -ne 'au') { $plan.Expected.Layout = [string]$audio.channel_layout }
        }
        if ($Profile.Id -eq 'au' -and [int]$audio.channels -gt 2 -and -not $Fidelity.Layout) {
            $plan.Notes += 'AU retains the channel count but can lose channel layout labels.'
        }
    }
    if ($Fidelity.Rate) {
        $plan.Options['-ar'] = [string]$Fidelity.Rate
        $plan.Expected.Rate = [int]$Fidelity.Rate
    }
    if ($Fidelity.Layout) {
        $plan.Options['-ch_layout:a'] = [string]$Fidelity.Layout
        $plan.Expected.Layout = [string]$Fidelity.Layout
    }
    $rate = $plan.Options['-ar']
    $channels = $null
    if ($Encoder -eq 'libopus') { $rate = '48000' }
    for ($i=0; $i -lt $Profile.Options.Count; $i+=2) {
        if ($Profile.Options[$i] -eq '-ar' -and -not $rate) { $rate = $Profile.Options[$i+1] }
        if ($Profile.Options[$i] -eq '-ac') { $channels = $Profile.Options[$i+1] }
    }
    if ($rate -and [int]$audio.sample_rate -and [int]$rate -ne [int]$audio.sample_rate) {
        $plan.Notes += "Audio will be resampled from $($audio.sample_rate) Hz to $rate Hz."
    }
    if ($channels -and [int]$audio.channels -and [int]$channels -ne [int]$audio.channels) {
        $plan.Notes += "The format profile converts $($audio.channels) audio channels to $channels."
    }
    if ($Fidelity.Layout -and $Fidelity.Layout -ne $audio.channel_layout) {
        if ($audio.channel_layout) { $plan.Notes += "Audio will be remixed from $($audio.channel_layout) to $($Fidelity.Layout)." }
        else { $plan.Notes += "Audio will be remixed to $($Fidelity.Layout)." }
    }
    return $plan
}

function Confirm-ConvertAudioOutput {
    param($Ctx,[string]$Path,$Expected)
    $audio = (Read-MediaInfo $Ctx.Ffprobe $Path).Audio[0]
    if ($Expected.Rate -and [int]$audio.sample_rate -ne $Expected.Rate) {
        throw "The encoder produced $($audio.sample_rate) Hz instead of $($Expected.Rate) Hz."
    }
    if ($Expected.Channels -and [int]$audio.channels -ne $Expected.Channels) {
        throw "The encoder produced $($audio.channels) channels instead of $($Expected.Channels)."
    }
    if ($Expected.Depth -and (Get-AudioSourcePrecision $audio) -ne $Expected.Depth) {
        throw "The encoder did not produce the planned sample precision ($($Expected.Depth))."
    }
    if ($Expected.Layout -and $audio.channel_layout -ne $Expected.Layout) {
        # Some containers omit layout tags for conventional mono and stereo.
        $implicitLayout = @{ mono=1; stereo=2 }
        if ($audio.channel_layout -or $implicitLayout[$Expected.Layout] -ne [int]$audio.channels) {
            throw "The encoder did not produce the selected channel layout ($($Expected.Layout))."
        }
    }
}

function Resolve-ConvertStream {
    param($Ctx,$Profile,[string]$Stream,$Selection,[bool]$AllowCopy,[string]$HardwareEncoder)
    $choices = @(Get-ConvertStreamChoices $Ctx $Profile $Stream)
    $id = 'auto'; $quality = ''; $fidelity = @{}
    if ($Selection) {
        $id = [string]$Selection.Codec
        $quality = [string]$Selection.Quality
        if ($Selection.Fidelity) { $fidelity = $Selection.Fidelity }
    }
    if ($fidelity.Count -and $Stream -ne 'Audio') { throw 'Audio fidelity settings require an audio stream.' }
    if ($Selection.Device -and $Stream -ne 'Video') { throw 'Hardware encoding requires an H.264 video stream.' }
    $choice = $choices | Where-Object { $_.Id -eq $id } | Select-Object -First 1
    if (-not $choice) { throw "$Stream codec or copy mode is unavailable for this conversion." }
    $speed = [string]$Selection.Speed
    $encodeSettings = $quality -or $fidelity.Count -or $speed -or ($Selection.Device -and $Selection.Device -notin @('cpu','auto'))
    if ($id -eq 'copy' -and $encodeSettings) { throw "$Stream quality and fidelity settings require encoding. Choose Automatic or an encoder." }
    $canCopy = 'copy' -in $choices.Id
    if ($id -eq 'copy' -or ($id -eq 'auto' -and $AllowCopy -and $canCopy -and -not $encodeSettings)) {
        return @{ Encoder='copy'; AutoCopy=($id -eq 'auto'); Options=@{} }
    }
    $encoder = $choice.Encoder
    $useHardware = ($Stream -eq 'Video' -and $encoder -eq 'libx264' -and $HardwareEncoder)
    if (-not $useHardware -and -not $Ctx.Capabilities.Encoders.ContainsKey($encoder)) { throw "The $encoder encoder is unavailable in this FFmpeg build." }
    $options = @{}
    # Replacements here belong to the selected encoder. The profile retains its muxer and filters.
    if ($encoder -eq 'libx265') {
        $options = @{ '-preset'='medium'; '-crf'='25' }
        if ($Profile.Mux -eq 'mp4') { $options['-tag:v'] = 'hvc1' }
    }
    if ($encoder -eq 'libaom-av1' -and $Profile.Group -eq 'Video') {
        $options = @{ '-crf'='32'; '-b:v'='0'; '-cpu-used'='6' }
    }
    if ($speed) {
        if ($Stream -ne 'Video' -or $Profile.Group -ne 'Video' -or ($Selection.Device -and $Selection.Device -ne 'cpu') -or
            $speed -notin @(Get-ConvertSpeedChoices $encoder).Id) { throw 'Select a supported CPU encoding speed.' }
        if ($encoder -eq 'libaom-av1') { $options['-cpu-used'] = @{ fast='8'; medium='6'; slow='4' }[$speed] }
        else { $options['-preset'] = $speed }
    }
    if ($Stream -eq 'Audio' -and $encoder -ne $Profile.A) {
        switch ($encoder) {
            'libmp3lame' { $options['-b:a'] = '192k' }
            'libopus' { $options['-b:a'] = '160k' }
            'flac' { $options['-compression_level'] = '8' }
        }
    }
    if ($quality) {
        $spec = Get-ConvertQuality $encoder
        if (-not $spec) { throw "Quality settings are unavailable for $encoder." }
        $preset = $spec.Presets | Where-Object { $_.Id -eq $quality } | Select-Object -First 1
        $value = 0
        if ($preset) { $value = [int]$preset.Value }
        elseif (-not [int]::TryParse($quality,[ref]$value) -or $value -lt $spec.Min -or $value -gt $spec.Max) {
            throw ("Enter a whole number from " + $spec.Min + " to " + $spec.Max + " for " + $spec.Label + ".")
        }
        if ($encoder -eq 'libmp3lame') { $options.Remove('-b:a') }
        $options[$spec.Flag] = [string]$value + $spec.Suffix
    }
    if ($useHardware) {
        $qualityTarget = $options['-crf']
        if (-not $qualityTarget) {
            $qualityTarget = $Profile.Options[([array]::IndexOf($Profile.Options,'-crf') + 1)]
        }
        # Match the CPU quality intent using each device's own rate control.
        $options = switch ($HardwareEncoder) {
            'h264_nvenc' { @{ '-preset'='p4'; '-rc'='vbr'; '-cq'=$qualityTarget; '-b:v'='0'; '-pix_fmt'='yuv420p' } }
            'h264_qsv' { @{ '-preset'='medium'; '-global_quality'=$qualityTarget; '-pix_fmt'='nv12' } }
            'h264_amf' { @{ '-quality'='quality'; '-rc'='cqp'; '-qp_i'=$qualityTarget; '-qp_p'=$qualityTarget; '-qp_b'=$qualityTarget; '-pix_fmt'='nv12' } }
            default { throw "Unknown H.264 hardware encoder: $HardwareEncoder" }
        }
        $encoder = $HardwareEncoder
    }
    if ($Stream -eq 'Audio') {
        $audioPlan = Get-AudioFidelityPlan $Ctx $Profile $encoder $fidelity
        foreach ($key in $options.Keys) { $audioPlan.Options[$key] = $options[$key] }
        return $audioPlan
    }
    return @{ Encoder=$encoder; AutoCopy=$false; Options=$options; Hardware=[bool]$useHardware }
}

function Get-ConvertTrackCatalog {
    param($Ctx,$Profile)
    $multi = ($Profile.Mux -in @('mp4','mov','matroska','webm'))
    $tagging = ($Profile.Mux -in @('mp4','mov','matroska','webm','ipod','mp3','flac','ogg','opus'))
    $audios = @()
    if ($Profile.Group -in @('Video','Audio') -and $Profile.A) {
        $audios = @($Ctx.Streams | Where-Object codec_type -eq 'audio')
    }
    $subtitles = @()
    if ($Profile.Group -eq 'Video') {
        $subtitles = @(foreach ($stream in ($Ctx.Streams | Where-Object codec_type -eq 'subtitle')) {
            $encoder = switch ($Profile.Mux) {
                'matroska' { if ($stream.codec_name -in @('subrip','ass','ssa','webvtt','dvd_subtitle','hdmv_pgs_subtitle')) { 'copy' } }
                'webm' { if ($stream.codec_name -eq 'webvtt') { 'copy' } }
                { $_ -in @('mp4','mov') } {
                    if ($stream.codec_name -eq 'mov_text') { 'copy' }
                    elseif ($stream.codec_name -in @('subrip','ass','ssa','webvtt') -and $Ctx.Capabilities.Encoders.ContainsKey('mov_text')) { 'mov_text' }
                }
            }
            if ($encoder) { [pscustomobject]@{ Stream=$stream; Encoder=$encoder } }
        })
    }
    $attachments = @()
    if ($Profile.Mux -eq 'matroska' -and $Profile.Group -eq 'Video') {
        $attachments = @($Ctx.Streams | Where-Object codec_type -eq 'attachment')
    }
    return @{ Audio=$audios; Subtitles=$subtitles; Attachments=$attachments; Multi=$multi; Tags=$tagging
        Chapters=($Profile.Mux -in @('mp4','mov','ipod','matroska','webm')) }
}

function Get-ConvertTrackMap {
    param($Ctx,$Profile,[hashtable]$Tracks)
    $catalog = Get-ConvertTrackCatalog $Ctx $Profile
    $next = $Ctx.Clone()
    $notes = @()
    $extra = @()
    $count = 0
    $mapArgs = @()
    $metadataArgs = @()
    if ($Tracks.ContainsKey('Audio')) {
        $selected = @(foreach ($index in @($Tracks.Audio | Where-Object { $null -ne $_ })) {
            $stream = $catalog.Audio | Where-Object index -eq $index | Select-Object -First 1
            if (-not $stream) { throw "Audio stream $index is unavailable for this target." }
            $stream
        })
        if ($Profile.Group -eq 'Audio' -and -not $selected.Count) { throw 'An audio target requires at least one audio track.' }
        if ($selected.Count -gt 1 -and -not $catalog.Multi) { throw 'This container supports one audio track in the toolbox.' }
        $next.Audio = @($selected | Select-Object -First 1)
        $extra = @($selected | Select-Object -Skip 1)
        for ($i=0; $i -lt $extra.Count; $i++) {
            if ($extra[$i].codec_name -notin $Profile.CopyA) {
                throw "Audio stream $($extra[$i].index) cannot be copied to $($Profile.Label). Put that track first or choose another container."
            }
            $mapArgs += @('-map',('0:'+$extra[$i].index),('-c:a:' + ($i+1)),'copy')
        }
    }
    foreach ($index in @($Tracks.Subtitles | Where-Object { $null -ne $_ })) {
        $entry = $catalog.Subtitles | Where-Object { $_.Stream.index -eq $index } | Select-Object -First 1
        if (-not $entry) { throw "Subtitle stream $index is unavailable for $($Profile.Label)." }
        $mapArgs += @('-map',('0:'+$entry.Stream.index),("-c:s:$count"),$entry.Encoder)
        if ($entry.Encoder -ne 'copy') { $notes += "Subtitle stream $index will be converted to mov_text. Styling can change." }
        $count++
    }
    $attachmentCount = 0
    foreach ($index in @($Tracks.Attachments | Where-Object { $null -ne $_ })) {
        if ($index -notin $catalog.Attachments.index) { throw "Attachment stream $index is unavailable for $($Profile.Label)." }
        $mapArgs += @('-map',('0:'+$index))
        $attachmentCount++
    }
    if ($attachmentCount) { $mapArgs += @('-c:t','copy') }
    if ($Tracks.Metadata -notin @($null,'','keep','strip')) { throw 'Choose whether to keep or clear source tags.' }
    if ($Tracks.Metadata -eq 'strip') { $metadataArgs += @('-map_metadata','-1') }
    if ($Tracks.Tags) {
        if (-not $catalog.Tags) { throw "$($Profile.Label) does not provide editable tags." }
        foreach ($key in @('title','artist','album','comment')) {
            if (-not $Tracks.Tags.ContainsKey($key)) { continue }
            $value = [string]$Tracks.Tags[$key]
            if ($value.Length -gt 1024 -or $value.Contains([string][char]0)) { throw "The $key tag is too long or contains a null character." }
            $metadataArgs += @('-metadata',($key + '=' + $value))
        }
    }
    if ($Tracks.ContainsKey('Chapters')) {
        if ($Tracks.Chapters -and -not $catalog.Chapters) { throw "$($Profile.Label) does not preserve chapters in this conversion." }
        $chapterMap = if ($Tracks.Chapters) { '0' } else { '-1' }
        $metadataArgs += @('-map_chapters',$chapterMap)
        if (-not $Tracks.Chapters -and $Ctx.Chapters.Count) { $notes += 'Chapters will be omitted.' }
    }
    $retained = $next.Audio.Count + $extra.Count + $count + $attachmentCount
    if ($Profile.Group -ne 'Audio') { $retained++ }
    if ($retained -lt @($Ctx.Streams).Count) {
        $notes += "$(@($Ctx.Streams).Count - $retained) source stream(s) will be omitted."
        if (@($Ctx.Streams | Where-Object codec_type -eq 'video').Count -gt [int]($Profile.Group -ne 'Audio')) {
            $notes += 'Omitted video streams can include cover art and secondary video.'
        }
    }
    return @{ Ctx=$next; Args=($mapArgs + $metadataArgs); Notes=$notes; ExtraAudio=$extra.Count }
}

function Get-PrimaryAudioOption {
    param([string]$Option)
    if ($Option.EndsWith(':a')) { return $Option + ':0' }
    return $Option + ':a:0'
}

function Get-ConversionWarning {
    param($Ctx,$Profile,[hashtable]$Settings)
    $notes = @()
    $extra = @($Ctx.Streams | Where-Object { $_.codec_type -in @('subtitle','attachment','data') -or $_.disposition.attached_pic -eq 1 })
    if ($Settings -and $Settings.Tracks) {
        $notes += (Get-ConvertTrackMap $Ctx $Profile $Settings.Tracks).Notes
    } elseif ($extra.Count -or @($Ctx.Streams | Where-Object { $_.codec_type -eq 'audio' }).Count -gt 1 -or @($Ctx.Streams | Where-Object { $_.codec_type -eq 'video' -and $_.disposition.attached_pic -ne 1 }).Count -gt 1) {
        $notes += 'Additional tracks, subtitles, attachments or cover art may be omitted. Only the first applicable media streams are mapped.'
    }
    if ($Ctx.MediaType -eq 'AnimatedImage' -and $Profile.Group -eq 'Image') { $notes += 'Only the first frame will be saved.' }
    if ($Profile.Group -in @('Image','AnimatedImage') -and $Profile.Ext -in @('jpg','bmp','avif','pbm','pgm','ppm','hdr','jp2','j2k','pcx','sgi')) {
        if ($Ctx.Video.Count -and [string]$Ctx.Video[0].pix_fmt -match '^(rgba|bgra|argb|abgr|yuva|gbrap|ya|pal8)') { $notes += 'Transparency may be lost.' }
    }
    if ($Profile.Group -eq 'Video' -and $Ctx.MediaType -eq 'AnimatedImage' -and [string]$Ctx.Video[0].pix_fmt -match '^(rgba|bgra|argb|abgr|yuva|gbrap|ya|pal8)') { $notes += 'Video output may lose transparency.' }
    if ($Profile.Id -eq 'mxf') { $notes += 'MXF uses 1920x1080 video at 25 fps and 48 kHz stereo audio.' }
    if ($Profile.Id -eq 'amr' -and ([int]$Ctx.Audio[0].sample_rate -ne 8000 -or [int]$Ctx.Audio[0].channels -ne 1)) { $notes += 'AMR-NB uses 8000 Hz mono audio.' }
    return ($notes -join ' ')
}

function Get-ConvertArguments {
    param($Ctx,$Profile,[string]$Out,[bool]$AllowCopy=$true,[hashtable]$Settings,[string]$HardwareEncoder)
    $trackMap = $null
    if ($Settings -and $Settings.Tracks) {
        $trackMap = Get-ConvertTrackMap $Ctx $Profile $Settings.Tracks
        $Ctx = $trackMap.Ctx
    }
    $a = @('-nostdin','-n','-i',$Ctx.InputFile)
    $opts = $Profile.Options
    $videoCopy = $false; $audioCopy = $false
    $videoEncoder = $Profile.V; $audioEncoder = $Profile.A
    $needsAudio = ($Profile.Group -eq 'Audio' -or ($Profile.Group -eq 'Video' -and $Ctx.Audio.Count -gt 0))
    $videoPlan = $null; $audioPlan = $null
    if ($null -ne $Settings) {
        foreach ($stream in $Settings.Keys) {
            if ($stream -notin @('Video','Audio','Tracks')) { throw "Unknown conversion stream: $stream" }
        }
        if (($Settings.ContainsKey('Video') -and -not $Profile.V) -or ($Settings.ContainsKey('Audio') -and -not $needsAudio)) { throw 'These settings select a stream absent from the output.' }
        if ($Profile.Id -eq 'anim_gif') { throw 'The animated GIF palette pipeline uses fixed settings.' }
        if ($Profile.V) {
            $videoPlan = Resolve-ConvertStream $Ctx $Profile 'Video' $Settings.Video $AllowCopy $HardwareEncoder
            $videoEncoder = $videoPlan.Encoder
        }
        if ($needsAudio) {
            $audioPlan = Resolve-ConvertStream $Ctx $Profile 'Audio' $Settings.Audio $AllowCopy
            $audioEncoder = $audioPlan.Encoder
        }
    }
    if ($Profile.Group -eq 'Audio') {
        $a += @('-map',('0:' + $Ctx.Audio[0].index),'-vn','-sn','-dn')
    } else {
        $a += @('-map',('0:' + $Ctx.Video[0].index))
        if (-not $trackMap) { $a += '-sn' }
        $a += '-dn' 
        if ($Profile.Group -eq 'Video' -and $Ctx.Audio.Count) { $a += @('-map',('0:' + $Ctx.Audio[0].index)) }
        else { $a += '-an' }
    }
    if ($Profile.V) {
        $videoCopy = if ($videoPlan) { $videoEncoder -eq 'copy' } else { $AllowCopy -and $Ctx.MediaType -eq 'Video' -and $Ctx.Video[0].codec_name -in $Profile.CopyV }
        if ($videoCopy) { $videoEncoder = 'copy' }
        $a += @('-c:v',$videoEncoder)
    }
    if ($needsAudio) {
        $audioCopy = if ($audioPlan) { $audioEncoder -eq 'copy' } else { $AllowCopy -and $Ctx.Audio[0].codec_name -in $Profile.CopyA }
        if ($audioCopy) { $audioEncoder = 'copy' }
        $a += @('-c:a',$audioEncoder)
    }
    $audioFlags = @('-b:a','-q:a','-ar','-ac','-compression_level')
    for ($i=0; $i -lt $opts.Count; $i+=2) {
        $key=$opts[$i]; $value=$opts[$i+1]
        if ($key -in $audioFlags -and ($audioCopy -or -not $needsAudio)) { continue }
        if ($key -in @('-preset','-crf','-pix_fmt','-vf','-q:v','-b:v','-r') -and $videoCopy) { continue }
        if ($videoPlan -and ($videoPlan.Options.ContainsKey($key) -or ($videoPlan.Hardware -and $key -eq '-crf') -or
            ($videoPlan.Encoder -eq 'libaom-av1' -and $key -eq '-preset'))) { continue }
        if ($audioPlan -and ($audioPlan.Options.ContainsKey($key) -or
            ($key -in $audioFlags -and $audioPlan.Encoder -notin @('copy',$Profile.A) -and -not (Get-ConvertPcmEndian $Profile $Profile.A)) -or
            ($key -eq '-b:a' -and $audioPlan.Encoder -eq 'libmp3lame' -and $audioPlan.Options.ContainsKey('-q:a')))) { continue }
        if ($trackMap.ExtraAudio -and $key -in $audioFlags) { $key = Get-PrimaryAudioOption $key }
        $a += @($key,$value)
    }
    foreach ($streamPlan in @($videoPlan,$audioPlan)) {
        if (-not $streamPlan) { continue }
        foreach ($key in ($streamPlan.Options.Keys | Sort-Object)) {
            $flag = $key
            if ($trackMap.ExtraAudio -and $streamPlan -eq $audioPlan) { $flag = Get-PrimaryAudioOption $key }
            $a += @($flag,$streamPlan.Options[$key])
        }
    }
    if ($trackMap) { $a += $trackMap.Args }
    if ($Profile.Group -eq 'Image') { $a += @('-frames:v','1') }
    if ($Profile.Mux -eq 'image2') { $a += @('-update','1') }
    if ($Profile.Group -eq 'AnimatedImage' -and $Profile.Id -ne 'anim_gif') { $a += @('-fps_mode','passthrough') }
    $a += @('-f',$Profile.Mux,$Out)
    $summary = @()
    if ($Profile.V) { $summary += 'Video: ' + $videoEncoder }
    if ($needsAudio) {
        $summary += 'Audio: ' + $audioEncoder
        if ($trackMap.ExtraAudio) { $summary += "$($trackMap.ExtraAudio) additional audio track(s): copy" }
    }
    $autoVideo = if ($null -eq $Settings) { $videoCopy } else { $videoPlan.AutoCopy }
    $autoAudio = if ($null -eq $Settings) { $audioCopy } else { $audioPlan.AutoCopy }
    $encoders = $Ctx.Capabilities.Encoders
    $canRetry = (($autoVideo -or $autoAudio) -and
        (-not $autoVideo -or $HardwareEncoder -or $encoders.ContainsKey($Profile.V)) -and
        (-not $autoAudio -or $encoders.ContainsKey($Profile.A)))
    return @{ Args=$a; CanRetry=$canRetry; Summary=($summary -join ', '); VideoEncoder=$videoEncoder
        AudioNotes=$audioPlan.Notes; AudioExpected=$audioPlan.Expected; Hardware=$videoPlan.Hardware }
}

function Get-ConvertJobPlans {
    param($Ctx,$Profile,[string]$Out,[hashtable]$Settings)
    $preference = [string]$Settings.Video.Device
    if (-not $preference -or $preference -eq 'cpu') {
        $primary = Get-ConvertArguments $Ctx $Profile $Out -Settings $Settings
        $attempts = @($primary)
        if ($primary.CanRetry) { $attempts += Get-ConvertArguments $Ctx $Profile $Out $false $Settings }
        return @{ Attempts=$attempts; Notes=@() }
    }

    $codec = [string]$Settings.Video.Codec
    if ($Profile.Id -notin @('mp4','mkv') -or $codec -notin @('auto','libx264')) {
        throw 'GPU encoding requires H.264 in MP4 or MKV. Select Automatic or H.264 for video.'
    }
    $devices = @(Get-ConvertHardwareEncoders $Ctx $Profile)
    if ($preference -ne 'auto') {
        $devices = @($devices | Where-Object { $_.Name -eq $preference })
        if (-not $devices.Count) { throw "The selected $preference encoder is unavailable in this FFmpeg build." }
    }
    $hasCpu = $Ctx.Capabilities.Encoders.ContainsKey('libx264')
    $attempts = @()
    $notes = @()
    $allowCopy = $true
    if ($devices.Count) {
        $first = Get-ConvertArguments $Ctx $Profile $Out -Settings $Settings -HardwareEncoder $devices[0].Encoder
        if ($first.VideoEncoder -eq 'copy') {
            $attempts += $first
            if (-not $first.CanRetry) { return @{ Attempts=$attempts; Notes=$notes } }
            $allowCopy = $false
        }
        $notes += 'GPU encoder quality values approximate the selected CPU CRF. Image quality and file size may differ.'
        foreach ($device in $devices) {
            $attempt = Get-ConvertArguments $Ctx $Profile $Out $allowCopy $Settings $device.Encoder
            $attempts += $attempt
        }
    }
    if ($preference -eq 'auto' -and $hasCpu) {
        $cpu = Get-ConvertArguments $Ctx $Profile $Out $allowCopy $Settings
        $attempts += $cpu
        if ($cpu.CanRetry) { $attempts += Get-ConvertArguments $Ctx $Profile $Out $false $Settings }
    } elseif ($preference -eq 'auto') {
        if (-not $attempts.Count) { throw 'H.264 encoding requires libx264 or an available GPU encoder.' }
        $notes += 'CPU fallback is unavailable because this FFmpeg build lacks libx264.'
    }
    if ($preference -ne 'auto') { $notes += 'This conversion uses the selected device only.' }
    # When a GPU is the last encoder available, give compatible stream-copy failures
    # a single encoding retry on that device, without resetting explicit copy choices.
    if ($attempts[-1].Hardware -and $attempts[-1].CanRetry) {
        $attempts += Get-ConvertArguments $Ctx $Profile $Out $false $Settings $attempts[-1].VideoEncoder
    }
    return @{ Attempts=$attempts; Notes=$notes }
}

function Format-ConvertPreviewCommand {
    param($Ctx,[string[]]$Arguments)
    $progress = Join-Path $Ctx.TempDir 'ffprog_RUNTIME.txt'
    $argv = Format-FfmpegArguments (Get-FfmpegInvocationArgs $Arguments $progress)
    $executable = $Ctx.Ffmpeg.Replace("'","''")
    return ("Start-Process -FilePath '" + $executable + "' -ArgumentList '" + $argv.Replace("'","''") + "' -NoNewWindow -Wait")
}

function Get-ConvertPreview {
    param($Ctx,$Profile,[hashtable]$Settings)
    $stage = Join-Path $Ctx.OutputDir ('.mediatoolbox_RUNTIME.' + $Profile.Ext)
    $preview = @('PowerShell commands. Names containing RUNTIME stand in for unique temporary files. The toolbox publishes the final filename separately.')
    if ($Profile.Id -eq 'anim_gif') {
        $palette = Join-Path $Ctx.TempDir 'gif_palette_RUNTIME.png'
        foreach ($step in (Get-GifSteps $Ctx $stage $palette)) {
            $preview += @('', $step.Phase)
            if ($Ctx.Settings.HwDecode) {
                $preview += (Format-ConvertPreviewCommand $Ctx (Get-HwDecodeArgs $Ctx $step.Args))
                $preview += 'Software decode fallback for this step'
            }
            $preview += (Format-ConvertPreviewCommand $Ctx $step.Args)
        }
    } else {
        $job = Get-ConvertJobPlans $Ctx $Profile $stage $Settings
        $preview += $job.Notes
        if ($Settings -and $Settings.Tracks) { $preview += (Get-ConvertTrackMap $Ctx $Profile $Settings.Tracks).Notes }
        for ($i=0; $i -lt $job.Attempts.Count; $i++) {
            $attempt = $job.Attempts[$i]
            $caption = 'First attempt'
            if ($i -gt 0) { $caption = 'Fallback ' + $i + ' if the preceding attempt fails' }
            $preview += @('', $caption, $attempt.Summary) + $attempt.AudioNotes
            $preview += (Format-ConvertPreviewCommand $Ctx $attempt.Args)
        }
    }
    return ($preview -join [Environment]::NewLine)
}

function Invoke-Convert {
    param([string]$Target,[hashtable]$Settings,[string]$Suffix)
    $c = $script:Ctx
    $profile = Get-ConvertFormats $c -Advanced:($null -ne $Settings) | Where-Object { $_.Id -eq $Target } | Select-Object -First 1
    if (-not $profile) { throw 'This conversion is not available for the selected file and FFmpeg build.' }
    if (-not $Suffix) {
        $Suffix = '_converted'
        if ($profile.Id -eq 'alac') { $Suffix = '_alac' }
        if ($c.MediaType -eq 'AnimatedImage' -and $profile.Group -eq 'Image') { $Suffix = '_first_frame' }
    }
    $out = New-OutputPath -Suffix $Suffix -Extension ('.' + $profile.Ext)
    # Stage on the same filesystem, then move without overwriting any existing file.
    $tmp = Join-Path $c.OutputDir ('.mediatoolbox_' + [guid]::NewGuid().ToString('N') + '.' + $profile.Ext)
    $plan = $null
    try {
        $warning = Get-ConversionWarning $c $profile $Settings
        if ($warning) { Write-ToolLog $warning }
        $note = 'Converted to ' + $profile.Label
        if ($profile.Id -eq 'anim_gif') {
            if ($Settings -and $Settings.Count) { throw 'The animated GIF palette pipeline uses fixed settings.' }
            $gif = Invoke-Gif -Out $tmp -LogCommand
            $note += ' (' + $gif.Note + ')'
        } else {
            $job = Get-ConvertJobPlans $c $profile $tmp $Settings
            foreach ($noteText in $job.Notes) { Write-ToolLog $noteText }
            for ($i=0; $i -lt $job.Attempts.Count; $i++) {
                if ((Test-JobCanceled $c)) { throw 'Canceled.' }
                $plan = $job.Attempts[$i]
                Write-ToolLog $plan.Summary
                foreach ($noteText in $plan.AudioNotes) { if ($noteText) { Write-ToolLog $noteText } }
                try {
                    Invoke-Step -Arguments $plan.Args -Phase ('Converting to ' + $profile.Label) -LogCommand
                    break
                } catch {
                    if ((Test-JobCanceled $c) -or $_.Exception.Message -eq 'Canceled.') { throw 'Canceled.' }
                    if ($i -eq ($job.Attempts.Count - 1)) {
                        if ($plan.Hardware) { throw ("GPU conversion failed (" + $plan.VideoEncoder + "): " + $_.Exception.Message) }
                        throw
                    }
                    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction Stop }
                    Write-ToolLog ('Attempt failed: ' + $_.Exception.Message)
                    Write-ToolLog ('Retrying with ' + $job.Attempts[$i+1].Summary)
                }
            }
            $note += ' (' + $plan.Summary + ')'
        }
        if ((Test-JobCanceled $c)) { throw 'Canceled.' }
        if (-not (Test-Path -LiteralPath $tmp) -or (Get-Item -LiteralPath $tmp).Length -le 0) { throw 'FFmpeg did not produce a usable output file.' }
        if ($plan.AudioExpected.Count) { Confirm-ConvertAudioOutput $c $tmp $plan.AudioExpected }
        if ((Test-JobCanceled $c)) { throw 'Canceled.' }
        try { [IO.File]::Move($tmp,$out) } catch [System.IO.IOException] {
            if (-not (Test-Path -LiteralPath $out)) { throw }
            $out = New-OutputPath -Suffix $Suffix -Extension ('.' + $profile.Ext)
            [IO.File]::Move($tmp,$out)
        }
        return @{ Out=$out; Note=$note }
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

function Get-OperationLabel {
    param([string]$Mode,[double]$Fps)
    if ($Mode -like 'convert:*') {
        $id = $Mode.Substring(8)
        $profile = Get-ConvertProfiles | Where-Object { $_.Id -eq $id } | Select-Object -First 1
        return ('Convert to ' + $profile.Label)
    }
    if ($Mode -like 'edit:*') {
        $tool = Get-MediaTools $script:Ctx 2 | Where-Object Id -eq $Mode.Substring(5) | Select-Object -First 1
        if ($tool) { return $tool.Label }
    }
    switch ($Mode) {
        'half' { 'Compress to half size' }; 'limit' { 'Compress under 19.99 MB' }
        'custom' { 'Compress to custom size' }; 'split' { 'Split audio / video' }; 'frames' { 'Chop frames at ' + $Fps + ' fps' }
        default { $Mode }
    }
}

function Get-AvailableOperations {
    param($Ctx)
    $compress = ($Ctx.Duration -gt 0 -and (($Ctx.MediaType -eq 'Video') -or ($Ctx.MediaType -eq 'Audio' -and $Ctx.Ext -in @('.mp3','.m4a','.aac','.ogg','.opus'))))
    if ($compress) { 'half'; 'limit'; 'custom' }
    if (@(Get-ConvertFormats $Ctx).Count -or @(Get-ConvertFormats $Ctx -Advanced).Count) { 'convert' }
    if ($Ctx.MediaType -in @('Video','Audio') -and $Ctx.Duration -gt 0) { 'split' }
    if ($Ctx.MediaType -in @('Video','AnimatedImage') -and $Ctx.Duration -gt 0) { 'frames' }
}

function New-Ctx {
    param([string]$InputPath, [string]$OutputDir)
    $ff = Resolve-Tool 'ffmpeg.exe'
    $fp = Resolve-Tool 'ffprobe.exe'
    if (-not $ff) { throw 'ffmpeg.exe was not found beside the toolbox or on PATH.' }
    if (-not $fp) { throw 'ffprobe.exe was not found beside the toolbox or on PATH.' }
    $full = (Resolve-Path -LiteralPath $InputPath).Path
    $item = Get-Item -LiteralPath $full
    $info = Read-MediaInfo -Ffprobe $fp -Path $full
    $caps = Get-FfmpegCapabilities $ff
    if ($info.Video.Count -and ($info.Video[0].width -le 0 -or $info.Video[0].height -le 0)) { throw 'FFprobe could not determine visual dimensions. The file may be damaged or this FFmpeg build may not decode it.' }
    $tempDir = $env:TEMP
    if (-not $tempDir) { $tempDir = $env:TMPDIR }
    if (-not $tempDir) { $tempDir = $OutputDir }
    return [hashtable]::Synchronized(@{
        Ffmpeg      = $ff
        Ffprobe     = $fp
        InputFile   = $full
        ItemLength  = $item.Length
        Duration    = $info.Duration
        MediaType   = $info.MediaType
        Capabilities = $caps
        Video       = $info.Video
        Audio       = $info.Audio
        Streams     = $info.Streams
        Chapters    = $info.Chapters
        Tags        = $info.Tags
        Ext         = [IO.Path]::GetExtension($full).ToLowerInvariant()
        BaseName    = [IO.Path]::GetFileNameWithoutExtension($full)
        OutputDir   = $OutputDir
        TempDir     = $tempDir
        Settings    = @{
            GifFps           = 12
            GifMaxWidth      = 640
            Mp3BitrateK      = 320
            FrameJpegQuality = 2
            LimitMB          = 19.99
            CustomTargetMB   = 19.99
            # GPU decoding for GIF and frames ('' turns it off)
            HwDecode         = 'auto'
            # GPU encoders, tried in this order before the CPU
            GpuEncoders      = @(
                @{ Name = 'NVIDIA'; Encoder = 'h264_nvenc'; Decode = @('-hwaccel','cuda')
                   Options = @('-preset','p6','-tune','hq','-rc','vbr','-multipass','fullres','-pix_fmt','yuv420p') }
                @{ Name = 'Intel'; Encoder = 'h264_qsv'; Decode = @('-hwaccel','d3d11va')
                   Options = @('-preset','slower','-pix_fmt','nv12') }
                @{ Name = 'AMD'; Encoder = 'h264_amf'; Decode = @('-hwaccel','d3d11va')
                   Options = @('-quality','quality','-rc','vbr_peak','-pix_fmt','nv12') }
            )
            GpuMaxrateFactor = 1.5    # peak bitrate = target x this
            GpuBufsizeFactor = 2.0    # rate buffer = target x this
            GpuSizeRetries   = 2      # re-encodes allowed when over the size limit
            GpuRetryMargin   = 0.95   # aim this much lower on each retry
        }
        LogQueue    = $null
        ProgressState = $null
        CancelRequested = $false
        CurrentProc = $null
    })
}

function New-OutputPath {
    param([string]$Suffix, [string]$Extension)
    $c = $script:Ctx
    $p = Join-Path $c.OutputDir ($c.BaseName + $Suffix + $Extension)
    $n = 0
    while ((Test-Path -LiteralPath $p) -or [string]::Equals($p,$c.InputFile,[StringComparison]::OrdinalIgnoreCase)) {
        $n++
        $p = Join-Path $c.OutputDir ($c.BaseName + $Suffix + '_' + $n + $Extension)
    }
    return $p
}

function Format-FfmpegArguments {
    param([string[]]$Arguments)
    $quoted = foreach ($argument in $Arguments) {
        # Windows argv parsing doubles backslashes before an escaped or closing quote.
        $escaped = [regex]::Replace($argument,'(\\*)"', '$1$1\"')
        $escaped = [regex]::Replace($escaped,'(\\+)$', '$1$1')
        '"' + $escaped + '"'
    }
    return ($quoted -join ' ')
}

function Get-FfmpegInvocationArgs {
    param([string[]]$Arguments,[string]$ProgressPath)
    @('-hide_banner','-nostats','-loglevel','error','-progress',$ProgressPath) + $Arguments
}

function Test-JobCanceled {
    param($Ctx)
    $Ctx.CancelRequested -or $Ctx.BatchOwner.CancelRequested
}

function Start-FfmpegStep {
    param([string[]]$Arguments, [string]$Phase,[switch]$LogCommand)
    $c = $script:Ctx
    if ((Test-JobCanceled $c)) { throw 'Canceled.' }
    $tag = [guid]::NewGuid().ToString('N')
    $progF = Join-Path $c.TempDir ('ffprog_' + $tag + '.txt')
    $errF = Join-Path $c.TempDir ('fferr_' + $tag + '.txt')
    # ffmpeg writes machine-readable progress to its own file (-progress),
    # so no stdout redirect is needed; stderr (errors only) goes to a file.
    $full = Get-FfmpegInvocationArgs $Arguments $progF
    $quoted = Format-FfmpegArguments $full
    if ($LogCommand) { Write-ToolLog ('FFmpeg: "' + $c.Ffmpeg + '" ' + $quoted) }
    $sp = @{ FilePath = $c.Ffmpeg; ArgumentList = $quoted
             RedirectStandardError = $errF; PassThru = $true }
    $isWin = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
    # -NoNewWindow shares the parent console (which the .bat already hides),
    # and is in the same parameter set as the redirects on PS 5.1.
    # -WindowStyle would be silently ignored once redirects turn off
    # UseShellExecute, so it must not be used here.
    if ($isWin) { $sp.NoNewWindow = $true }
    try { $proc = Start-Process @sp } catch {
        Remove-Item -LiteralPath @($progF,$errF) -Force -ErrorAction SilentlyContinue
        throw
    }
    # Windows PowerShell 5.1 bug: if the process handle is not read right away,
    # ExitCode comes back empty later. Reading it here keeps the exit code.
    $null = $proc.Handle
    return @{ Proc = $proc; Prog = $progF; Err = $errF; Phase = $Phase }
}

function Get-StepProgress {
    param($Step)
    $dur = $script:Ctx.Duration
    if ($dur -le 0) { return -1.0 }
    $txt = Get-Content -LiteralPath $Step.Prog -Tail 30 -ErrorAction SilentlyContinue
    if (-not $txt) { return -1.0 }
    $us = $null
    foreach ($line in $txt) {
        if ($line -match '^out_time_us=(\d+)') { $us = [double]$matches[1] }
        elseif ($line -match '^out_time_ms=(\d+)') { $us = [double]$matches[1] }
    }
    if ($null -eq $us) { return -1.0 }
    $p = $us / 1000000.0 / $dur
    if ($p -gt 1.0) { $p = 1.0 }
    return $p
}

function Write-ToolLog {
    param([string]$Message)
    $line = '[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $Message
    try {
        $queue = $script:Ctx.LogQueue
        if ($null -ne $queue) { [void]$queue.Enqueue($line) }
        else { Write-Host $line }
    } catch {
        # Logging must never interrupt an FFmpeg operation.
    }
}

function Invoke-Step {
    param([string[]]$Arguments, [string]$Phase,[switch]$LogCommand)
    Write-ToolLog ('Starting: ' + $Phase)
    $state = $script:Ctx.ProgressState
    if ($state) {
        $state.ProgressPhase = $Phase
        $state.ProgressPct = -1.0
    }
    $step = Start-FfmpegStep -Arguments $Arguments -Phase $Phase -LogCommand:$LogCommand
    $script:Ctx.CurrentProc = $step.Proc
    try {
        $lastLoggedBucket = -1
        while (-not $step.Proc.HasExited) {
            if ((Test-JobCanceled $script:Ctx)) {
                Write-ToolLog 'Cancellation requested; stopping FFmpeg...'
                try { $step.Proc.Kill(); $step.Proc.WaitForExit() } catch {}
                throw 'Canceled.'
            }
            $p = Get-StepProgress -Step $step
            if ($state) {
                $state.ProgressPhase = $Phase
                $state.ProgressPct = $p
            }
            if ($p -ge 0) {
                $bucket = [int]([math]::Floor(($p * 100) / 10) * 10)
                if ($bucket -gt $lastLoggedBucket) {
                    $lastLoggedBucket = $bucket
                    Write-ToolLog ($Phase + ': ' + [math]::Min(100, $bucket) + '%')
                }
            }
            Start-Sleep -Milliseconds 250
        }
        $step.Proc.WaitForExit()
        if ((Test-JobCanceled $script:Ctx)) { throw 'Canceled.' }
        $code = $step.Proc.ExitCode
        $errTail = ''
        try {
            $errTail = ((Get-Content -LiteralPath $step.Err -Tail 8 -ErrorAction Stop) | Where-Object { $_.Trim() }) -join ' | '
        } catch {}
        if ($code -ne 0) {
            if ($errTail) { throw ('ffmpeg failed (exit ' + $code + '): ' + $errTail) }
            throw ('ffmpeg failed with exit code ' + $code + '.')
        }
    } finally {
        # also runs on cancel/error so %TEMP% never litters
        $script:Ctx.CurrentProc = $null
        Remove-Item -LiteralPath @($step.Prog, $step.Err) -Force -ErrorAction SilentlyContinue
    }
    if ($state) {
        $state.ProgressPhase = $Phase
        $state.ProgressPct = 1.0
    }
    Write-ToolLog ('Completed: ' + $Phase)
}

function Get-HwDecodeArgs {
    param($Ctx,[string[]]$Arguments)
    @('-hwaccel',$Ctx.Settings.HwDecode) + $Arguments
}

function Invoke-StepHw {
    # Same as Invoke-Step, but tries GPU decoding first.
    # If that fails, the step runs again on the CPU.
    param([string[]]$Arguments,[string]$Phase,[switch]$LogCommand)
    $c = $script:Ctx
    if ($c.Settings.HwDecode) {
        try {
            Invoke-Step -Phase ($Phase + ' (GPU decode if available)') -Arguments (Get-HwDecodeArgs $c $Arguments) -LogCommand:$LogCommand
            return
        } catch {
            if ((Test-JobCanceled $c) -or $_.Exception.Message -eq 'Canceled.') { throw 'Canceled.' }
            Write-ToolLog ('GPU decoding failed, retrying on CPU: ' + $_.Exception.Message)
        }
    }
    Invoke-Step -Phase $Phase -Arguments $Arguments -LogCommand:$LogCommand
}

function Invoke-GpuCompress {
    # Tries each GPU encoder in Settings.GpuEncoders, in order.
    # Returns the GPU name if one worked, or $null so the CPU path runs instead.
    param([string]$Kind, [int64]$VideoRate, [string]$Out, [double]$TargetMB = 19.99)
    $c = $script:Ctx
    $limitBytes = $TargetMB * 1000000
    foreach ($gpu in $c.Settings.GpuEncoders) {
        $rate = $VideoRate
        try {
            for ($try = 0; $try -le $c.Settings.GpuSizeRetries; $try++) {
                $maxrate = [math]::Floor($rate * $c.Settings.GpuMaxrateFactor)
                $bufsize = [math]::Floor($rate * $c.Settings.GpuBufsizeFactor)
                $enc = @('-y') + $gpu.Decode + @('-i',$c.InputFile,'-map',('0:' + $c.Video[0].index),'-map','0:a:0?','-sn','-c:v',$gpu.Encoder) + $gpu.Options
                $enc += @('-b:v',($rate.ToString() + 'k'),'-maxrate',($maxrate.ToString() + 'k'),'-bufsize',($bufsize.ToString() + 'k'))
                if ($c.Audio.Count -gt 0) { $enc += @('-c:a','copy') }
                $enc += $Out
                $phase = 'Encoding on ' + $gpu.Name + ' GPU'
                if ($try -gt 0) { $phase += ' (retry ' + $try + ')' }
                Invoke-Step -Phase $phase -Arguments $enc
                # only the size-limit mode needs to check the result
                if ($Kind -ne 'limit') { return $gpu.Name }
                $size = (Get-Item -LiteralPath $Out).Length
                if ($size -lt $limitBytes) { return $gpu.Name }
                $rate = [math]::Floor($rate * ($limitBytes / $size) * $c.Settings.GpuRetryMargin)
                if ($rate -lt 100) { break }
                Write-ToolLog ('Result was ' + [math]::Round($size / 1000000, 2) + ' MB, over the limit. Retrying at ' + $rate + ' kbps.')
            }
            Write-ToolLog ($gpu.Name + ' GPU could not get under the limit. Using CPU 2-pass instead.')
            return $null
        } catch {
            if ($_.Exception.Message -eq 'Canceled.') { throw }
            Write-ToolLog ($gpu.Name + ' GPU not usable: ' + $_.Exception.Message)
        }
    }
    Write-ToolLog 'No GPU encoder worked. Using the CPU instead.'
    return $null
}

function Invoke-CompressAttempt {
    param([string]$Kind, [double]$TargetMB = 19.99, [string]$Suffix = '_under20MB')
    $c = $script:Ctx
    if ($Kind -eq 'half') {
        $targetBitrate = [math]::Floor(($c.ItemLength * 8 / $c.Duration) * 0.5)
        $suffix = '_half'
        $label = 'half the original size'
    } else {
        $targetTotalBits = [math]::Floor($TargetMB * 1000000 * 8 * 0.97)
        $label = 'below ' + $TargetMB + ' MB'

    }
    $encodedWith = ''
    if ($c.Video.Count -gt 0) {
        $vcodec = 'libx264'
        if ($c.Ext -eq '.webm') { $vcodec = 'libvpx-vp9' }
        $audioRate = 0
        if ($c.Audio.Count -gt 0) {
            if ($c.Ext -eq '.webm') { $audioRate = 128000 }
            elseif ($c.Audio[0].bit_rate) { $audioRate = [int64]$c.Audio[0].bit_rate } else { $audioRate = 128000 }
        }
        if ($Kind -eq 'half') {
            $videoRate = [math]::Floor(($targetBitrate - $audioRate - 32000) / 1000)
        } else {
            $videoRate = [math]::Floor(($targetTotalBits / $c.Duration - $audioRate - 32000) / 1000)
        }
        if ($videoRate -lt 100) { throw ('A ' + $label + ' target would need only ' + $videoRate + ' kbps of video. Stopping to avoid unusable quality.') }
        $out = New-OutputPath -Suffix $suffix -Extension $c.Ext
        # GPU encoders here make H.264, so WebM (VP9) always uses the CPU
        if ($vcodec -eq 'libx264') { $encodedWith = Invoke-GpuCompress -Kind $Kind -VideoRate $videoRate -Out $out -TargetMB $TargetMB }
        if ($encodedWith) { $encodedWith += ' GPU' }
        else {
        $encodedWith = 'CPU'
        $passlog = Join-Path $c.TempDir ('mediatoolbox_pass_' + [guid]::NewGuid().ToString('N'))
        try {
        # Phone videos often have a changing frame rate. Both passes must see
        # the exact same frames, or pass 2 crashes ("more frames than 1st pass").
        $sameFrames = @('-fps_mode','passthrough')
        if ($vcodec -eq 'libvpx-vp9') {
            Invoke-Step -Phase 'Analyzing (pass 1 of 2)' -Arguments (@('-y','-i',$c.InputFile,'-map',('0:' + $c.Video[0].index),'-an') + $sameFrames + @('-c:v',$vcodec,'-b:v',($videoRate.ToString() + 'k'),'-pass','1','-passlogfile',$passlog,'-f','null','NUL'))
            $enc = @('-y','-i',$c.InputFile,'-map',('0:' + $c.Video[0].index),'-map','0:a:0?','-sn') + $sameFrames + @('-c:v',$vcodec,'-b:v',($videoRate.ToString() + 'k'),'-pass','2','-passlogfile',$passlog,'-row-mt','1','-deadline','good','-cpu-used','2')
            if ($c.Audio.Count -gt 0) { $enc += @('-c:a','libopus','-b:a','128k') }
        } else {
            Invoke-Step -Phase 'Analyzing (pass 1 of 2)' -Arguments (@('-y','-i',$c.InputFile,'-map',('0:' + $c.Video[0].index),'-an') + $sameFrames + @('-c:v',$vcodec,'-b:v',($videoRate.ToString() + 'k'),'-preset','slow','-pass','1','-passlogfile',$passlog,'-f','null','NUL'))
            $enc = @('-y','-i',$c.InputFile,'-map',('0:' + $c.Video[0].index),'-map','0:a:0?','-sn') + $sameFrames + @('-c:v',$vcodec,'-b:v',($videoRate.ToString() + 'k'),'-preset','slow','-pass','2','-passlogfile',$passlog)
            if ($c.Audio.Count -gt 0) { $enc += @('-c:a','copy') }
        }
        $enc += $out
        Invoke-Step -Phase 'Encoding (pass 2 of 2)' -Arguments $enc
        } finally {
            Get-ChildItem -LiteralPath $c.TempDir -Filter ([IO.Path]::GetFileName($passlog) + '*') -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        }
        }
    }
    elseif ($c.Audio.Count -gt 0) {
        if ($c.Ext -eq '.mp3') { $codec = 'libmp3lame' }
        elseif ($c.Ext -in @('.m4a','.aac')) { $codec = 'aac' }
        elseif ($c.Ext -eq '.ogg') { $codec = 'libvorbis' }
        elseif ($c.Ext -eq '.opus') { $codec = 'libopus' }
        else { throw 'Audio-only compression supports MP3, M4A, AAC, OGG and OPUS. WAV/FLAC cannot be lossy-compressed this way.' }
        if ($Kind -eq 'half') {
            $audioRate = [math]::Floor(($targetBitrate - 16000) / 1000)
        } else {
            $audioRate = [math]::Floor(($targetTotalBits / $c.Duration - 16000) / 1000)
        }
        if ($audioRate -lt 24) { throw ('A ' + $label + ' target would need only ' + $audioRate + ' kbps of audio. Stopping.') }
        $out = New-OutputPath -Suffix $suffix -Extension $c.Ext
        Invoke-Step -Phase 'Encoding audio' -Arguments @('-y','-i',$c.InputFile,'-map','0:a:0','-vn','-c:a',$codec,'-b:a',($audioRate.ToString() + 'k'),$out)
    }
    else { throw 'No audio or video stream was found in this file.' }

    $newSize = (Get-Item -LiteralPath $out).Length
    $pct = [math]::Round($newSize / $c.ItemLength * 100, 1)
    $note = [math]::Round($newSize / 1000000, 2).ToString() + ' MB (' + $pct + '% of original)'
    if ($encodedWith) { $note += ', encoded on ' + $encodedWith }
    return @{ Out = $out; Note = $note }
}

function Get-TargetMB {
    param([string]$Value, [string]$Unit, [int64]$InputBytes)
    $n = 0.0
    $parsed = [double]::TryParse($Value,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$n)
    if (-not $parsed) { $parsed = [double]::TryParse($Value,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::CurrentCulture,[ref]$n) }
    if (-not $parsed -or [double]::IsNaN($n) -or [double]::IsInfinity($n) -or $n -le 0) { throw 'Enter a positive, finite target size.' }
    if ($Unit -eq '%') {
        if ($n -ge 100) { throw 'Percentage must be greater than 0 and below 100.' }
        $n = ($InputBytes / 1000000.0) * $n / 100.0
    } elseif ($Unit -ne 'MB') { throw 'Unknown target unit.' }
    if ($n -lt 0.000001 -or $n -gt ([long]::MaxValue / 1000000.0)) { throw 'Target size is outside the supported range.' }
    return $n
}

function Invoke-Compress {
    param([string]$Kind)
    $c = $script:Ctx
    if ($Kind -eq 'half') { return Invoke-CompressAttempt 'half' }
    $target = $c.Settings.LimitMB
    $suffix = '_under20MB'
    if ($Kind -eq 'custom') { $target = $c.Settings.CustomTargetMB; $suffix = '_compressed' }
    $limit = [math]::Floor($target * 1000000.0)
    if ($limit -le 0) { throw 'Invalid compression target.' }
    if ($c.ItemLength -le $limit) { return @{ Out=''; Note=('Already within the ' + $target + ' MB limit. No output needed.') } }
    $budget = $target
    for ($attempt=0; $attempt -lt 3; $attempt++) {
        if ((Test-JobCanceled $c)) { throw 'Canceled.' }
        $r = Invoke-CompressAttempt -Kind 'limit' -TargetMB $budget -Suffix $suffix
        $size = (Get-Item -LiteralPath $r.Out).Length
        if ($size -gt 0 -and $size -le $limit) { return $r }
        if ($size -le 0) { throw 'FFmpeg produced an empty output.' }
        Remove-Item -LiteralPath $r.Out -Force -ErrorAction Stop
        $budget = $budget * ($limit / $size) * 0.92
        Write-ToolLog ('Size target missed (' + $size + ' bytes); next budget: ' + [math]::Round($budget,4) + ' MB.')
    }
    throw 'Could not meet the requested size within three compression attempts. No oversized output was published.'
}

function Invoke-Mp3 {
    $c = $script:Ctx
    if ($c.Audio.Count -eq 0) { throw 'This file has no audio stream to convert to MP3.' }
    $out = New-OutputPath -Suffix '' -Extension '.mp3'
    Invoke-Step -Phase 'Encoding MP3' -Arguments @('-y','-i',$c.InputFile,'-map','0:a:0','-vn','-c:a','libmp3lame','-b:a',($c.Settings.Mp3BitrateK.ToString() + 'k'),$out)
    return @{ Out = $out; Note = $c.Settings.Mp3BitrateK.ToString() + ' kbps MP3' }
}

function Get-GifSteps {
    param($Ctx,[string]$Out,[string]$Palette,[hashtable]$Options)
    $inputArgs = @('-i',$Ctx.InputFile)
    $paletteFilter = 'palettegen'
    $paletteUse = 'paletteuse'
    $filters = 'fps=' + $Ctx.Settings.GifFps + ',scale=min(' + $Ctx.Settings.GifMaxWidth + '\,iw):-1:flags=lanczos'
    if ($Ctx.MediaType -eq 'AnimatedImage') { $filters = 'null' }
    if ($Options) {
        $filters = 'fps=' + $Options.Fps + ',scale=min(' + $Options.Width + '\,iw):-1:flags=lanczos'
        $paletteFilter += '=max_colors=' + $Options.Colors
        $paletteUse += '=dither=' + $Options.Dither
        if ($Options.Duration) { $inputArgs = @('-t',$Options.Duration) + $inputArgs }
    }
    $map = '0:' + $Ctx.Video[0].index
    @{ Phase='Building GIF palette'; Args=@('-y') + $inputArgs + @('-map',$map,'-vf',($filters + ',' + $paletteFilter),'-frames:v','1','-update','1',$Palette) }
    @{ Phase='Writing GIF'; Args=@('-y') + $inputArgs + @('-i',$Palette,'-filter_complex',
        ('[' + $map + ']' + $filters + '[p];[p][1:v]' + $paletteUse + '[out]'),'-map','[out]','-fps_mode','passthrough',$Out) }
}

function Invoke-Gif {
    param([string]$Out,[switch]$LogCommand,[hashtable]$Options)
    $c = $script:Ctx
    if ($c.Video.Count -eq 0) { throw 'This file has no video stream to convert to GIF.' }
    if (-not $Out) { $Out = New-OutputPath -Suffix '' -Extension '.gif' }
    $pal = Join-Path $c.TempDir ('gif_palette_' + [guid]::NewGuid().ToString('N') + '.png')
    try {
        foreach ($step in (Get-GifSteps $c $Out $pal $Options)) {
            Invoke-StepHw -Phase $step.Phase -Arguments $step.Args -LogCommand:$LogCommand
        }
        $note = ($c.Settings.GifFps.ToString() + ' fps, max width ' + $c.Settings.GifMaxWidth + ' px')
        if ($c.MediaType -eq 'AnimatedImage') { $note = 'animation converted using original frame timing where supported' }
        if ($Options) { $note = "$($Options.Fps) fps, max width $($Options.Width) px, $($Options.Colors) palette colors" }
        return @{ Out = $Out; Note = $note }
    } finally { Remove-Item -LiteralPath $pal -Force -ErrorAction SilentlyContinue }
}

function Get-SplitAudioFormats {
    param($Ctx)
    if (-not $Ctx.Audio.Count) { return }
    $sourceCodec = $Ctx.Audio[0].codec_name
    $profiles = @(Get-ConvertFormats $Ctx -Advanced | Where-Object Group -eq 'Audio')
    if (-not $profiles.Count) { return }
    $choices = foreach ($extension in ($profiles.Ext | Select-Object -Unique)) {
        $extensionProfiles = @($profiles | Where-Object Ext -eq $extension)
        # AAC and ALAC share M4A. Prefer the profile that can preserve the source codec.
        $profile = $extensionProfiles | Where-Object { $sourceCodec -in $_.CopyA } | Select-Object -First 1
        $label = ".$extension (re-encode)"
        $priority = 2
        if ($profile) {
            $label = ".$extension (copy $sourceCodec when compatible)"
            $priority = 1
        } else { $profile = $extensionProfiles[0] }
        if ($extension -eq 'mp3') { $priority = 0 }
        [pscustomobject]@{ Id=$extension; Label=$label; Target=$profile.Id; Priority=$priority }
    }
    $choices | Sort-Object Priority,Id
}

function Invoke-Split {
    param([string]$AudioExtension)
    $c = $script:Ctx
    if ($c.Video.Count -eq 0 -and $c.Audio.Count -eq 0) { throw 'No audio or video stream was found in this file.' }
    $audioFormat = $null
    if ($c.Audio.Count) {
        $formats = @(Get-SplitAudioFormats $c)
        if ($AudioExtension) {
            $audioFormat = $formats | Where-Object Id -eq $AudioExtension | Select-Object -First 1
            if (-not $audioFormat) { throw "Audio output .$AudioExtension is unavailable for this input and FFmpeg build." }
        } else {
            if (-not $formats.Count) { throw 'No audio output formats are available for this input and FFmpeg build.' }
            $audioFormat = $formats[0]
        }
    }
    $result = @{ Out = ''; Note = ''; Second = '' }
    if ($c.Video.Count -gt 0) {
        $outV = New-OutputPath -Suffix '_video_only' -Extension $c.Ext
        Invoke-Step -Phase 'Copying video stream' -Arguments @('-y','-i',$c.InputFile,'-map',('0:' + $c.Video[0].index),'-c:v','copy','-an','-sn',$outV)
        $result.Out = $outV
    }
    if ($audioFormat) {
        $audio = Invoke-Convert -Target $audioFormat.Target -Settings @{} -Suffix '_audio_only'
        if (-not $result.Out) { $result.Out = $audio.Out } else { $result.Second = $audio.Out }
        $result.Note = $audio.Note
    }
    return $result
}

function Invoke-Frames {
    param([double]$Fps,[ValidateSet('jpg','png','webp')][string]$Format='jpg',[string]$Quality)
    $c = $script:Ctx
    if ($c.Video.Count -eq 0) { throw 'This file has no video stream to chop into frames.' }
    if ([double]::IsNaN($Fps) -or [double]::IsInfinity($Fps) -or $Fps -lt 0.1 -or $Fps -gt 120) { throw 'FPS must be between 0.1 and 120.' }
    $folder = Join-Path $c.OutputDir ($c.BaseName + '_frames')
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    $frameArgs = @('-y','-i',$c.InputFile,'-map',('0:' + $c.Video[0].index),'-vf',('fps=' + $fps.ToString([Globalization.CultureInfo]::InvariantCulture)))
    switch ($Format) {
        'jpg' {
            if (-not $Quality) { $Quality = [string]$c.Settings.FrameJpegQuality }
            $frameArgs += @('-q:v',$Quality)
        }
        'png' { if ($Quality) { $frameArgs += @('-compression_level',$Quality) } }
        'webp' {
            if (-not $Quality) { $Quality = '90' }
            $frameArgs += @('-c:v','libwebp','-quality',$Quality)
        }
    }
    $frameArgs += Join-Path $folder ('frame_%d.' + $Format)
    $decoded = $false
    if ($c.Settings.HwDecode) {
        try {
            Invoke-Step -Phase 'Extracting frames (GPU decode if available)' -Arguments (@('-hwaccel',$c.Settings.HwDecode) + $frameArgs)
            $decoded = $true
        } catch {
            if ((Test-JobCanceled $c) -or $_.Exception.Message -eq 'Canceled.') { throw }
            Get-ChildItem -LiteralPath $folder -Filter ('frame_*.' + $Format) -File | Remove-Item -Force -ErrorAction Stop
            Write-ToolLog 'GPU frame extraction failed; cleared partial frames before CPU retry.'
        }
    }
    if (-not $decoded) { Invoke-Step -Phase 'Extracting frames' -Arguments $frameArgs }
    $count = @(Get-ChildItem -LiteralPath $folder -Filter ('frame_*.' + $Format)).Count
    if ($count -eq 0) { throw 'No frames were extracted.' }
    return @{ Out = $folder; Note = ($count.ToString() + ' ' + $Format.ToUpperInvariant() + ' frames at ' + $fps + ' fps') }
}

function Get-MediaTools {
    param($Ctx,[int]$InputCount=1)
    $moving = ($Ctx.MediaType -in @('Video','AnimatedImage') -and $Ctx.Duration -gt 0)
    $timed = $moving -or ($Ctx.MediaType -eq 'Audio' -and $Ctx.Duration -gt 0)
    $visual = $moving -or $Ctx.MediaType -eq 'Image'
    $dims = Get-DisplayDimensions $Ctx
    $rows = @(
        @{ Id='trim'; Label='Trim'; Show=$timed; Fields=@('Start|Start (seconds or HH:MM:SS)|0','End|End (blank uses duration)|','Method|Trim method|Accurate|Accurate,Fast copy') }
        @{ Id='resize'; Label='Resize'; Show=$visual; Fields=@('Preset|Resolution preset|Custom|Custom,480p,720p,1080p,1440p,2160p','Size|Custom width x height|1280x720') }
        @{ Id='crop'; Label='Crop'; Show=$visual; Fields=@("Region|Width:height:x:y|$($dims.Width):$($dims.Height):0:0") }
        @{ Id='rotate'; Label='Rotate or flip'; Show=$visual; Fields=@('Direction|Transform|Right 90|Right 90,Left 90,180,Flip horizontal,Flip vertical') }
        @{ Id='fps'; Label='Change frame rate'; Show=$moving; Fields=@('Fps|FPS (frames dropped or duplicated)|30') }
        @{ Id='volume'; Label='Adjust volume'; Show=($timed -and $Ctx.Audio.Count -gt 0); Fields=@('Gain|Gain in dB (-30 to 24)|0') }
        @{ Id='normalize'; Label='Normalize loudness'; Show=($timed -and $Ctx.Audio.Count -gt 0); Fields=@() }
        @{ Id='mute'; Label='Mute video'; Show=($Ctx.MediaType -eq 'Video' -and $Ctx.Audio.Count -gt 0); Fields=@() }
        @{ Id='speed'; Label='Change playback speed'; Show=$timed; Fields=@('Speed|Speed multiplier (0.5-2)|1.25') }
        @{ Id='gif'; Label='Create custom GIF'; Show=$moving; Fields=@('Fps|GIF frames per second|12','Width|Maximum width in pixels|640','Colors|Palette colors|256','Dither|Dithering|sierra2_4a|sierra2_4a,bayer,none','Duration|Duration in seconds (blank uses full input)|') }
        @{ Id='frames'; Label='Extract JPG, PNG or WebP frames'; Show=$moving; Fields=@('Fps|Extraction FPS|12','Format|Image format|jpg|jpg,png,webp','Quality|Quality (blank uses format default)|') }
        @{ Id='join'; Label='Join clips or audio'; Show=($InputCount -gt 1 -and $Ctx.MediaType -in @('Video','Audio')); Fields=@('Method|Join method|Auto|Auto,Copy,Encode','Size|Video canvas for re-encoding|1280x720','Fps|Video FPS for re-encoding|30') }
        @{ Id='sequence'; Label='Make video from images'; Show=($InputCount -gt 1 -and $Ctx.MediaType -eq 'Image'); Fields=@('Fps|Images per second|12','Size|Output canvas|1280x720','Format|Output format|mp4|mp4,mkv') }
    )
    foreach ($tool in $rows) {
        if (-not $tool.Show) { continue }
        $fields = foreach ($field in $tool.Fields) {
            $parts = $field.Split('|')
            $choices = @()
            if ($parts.Count -gt 3) { $choices = $parts[3].Split(',') }
            [pscustomobject]@{ Key=$parts[0]; Label=$parts[1]; Default=$parts[2]; Choices=$choices }
        }
        [pscustomobject]@{ Id=$tool.Id; Label=$tool.Label; Fields=@($fields | Where-Object { $_ }) }
    }
}

function Get-DisplayDimensions {
    param($Ctx)
    $width = 0; $height = 0
    if ($Ctx.Video.Count) {
        $v = $Ctx.Video[0]
        $width = [int]$v.width; $height = [int]$v.height
        $rotation = @($v.side_data_list | Where-Object { $null -ne $_.rotation } | Select-Object -First 1).rotation
        if ([math]::Abs([int]$rotation % 180) -eq 90) { $width,$height = $height,$width }
    }
    return @{ Width=$width; Height=$height }
}

function Get-EditNumber {
    param([string]$Value,[double]$Min,[double]$Max,[string]$Label,[switch]$Whole)
    $parsed = 0.0
    if (-not [double]::TryParse($Value,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$parsed) -or
        [double]::IsNaN($parsed) -or $parsed -lt $Min -or $parsed -gt $Max -or ($Whole -and [math]::Floor($parsed) -ne $parsed)) {
        throw "$Label must be between $Min and $Max$(if ($Whole) { ' as a whole number' })."
    }
    $parsed.ToString('0.########',[Globalization.CultureInfo]::InvariantCulture)
}

function Get-EditTime {
    param([string]$Value,[string]$Label)
    if ($Value -match '^(\d{1,5}):([0-5]\d):([0-5]\d(?:\.\d+)?)$') {
        $Value = ([double]$Matches[1] * 3600 + [double]$Matches[2] * 60 + [double]$Matches[3]).ToString([Globalization.CultureInfo]::InvariantCulture)
    }
    Get-EditNumber $Value 0 360000000 $Label
}

function Get-EditSize {
    param([string]$Size)
    if ($Size -notmatch '^\s*(\d{1,4})\s*x\s*(\d{1,4})\s*$') { throw 'Enter width x height, for example 1280x720.' }
    @{ Width=(Get-EditNumber $Matches[1] 2 8192 'Width' -Whole); Height=(Get-EditNumber $Matches[2] 2 8192 'Height' -Whole) }
}

function Get-EditPlan {
    param($Ctx,[string]$Tool,[hashtable]$Options)
    $spec = Get-MediaTools $Ctx | Where-Object Id -eq $Tool | Select-Object -First 1
    if (-not $spec) { throw "This input does not support $Tool." }
    $settings = @{}
    foreach ($field in $spec.Fields) {
        $value = $field.Default
        if ($Options -and $Options.ContainsKey($field.Key)) { $value = [string]$Options[$field.Key] }
        if ($field.Choices.Count -and $value -notin $field.Choices) { throw "Choose a supported value for $($field.Label)." }
        $settings[$field.Key] = $value
    }
    $video = $Ctx.Video.Count -gt 0
    $image = $Ctx.MediaType -eq 'Image'
    $audio = ($Ctx.Audio.Count -gt 0 -and $Tool -ne 'mute')
    $videoFilter = @(); $audioFilter = @()
    $inputArgs = @('-i',$Ctx.InputFile)
    $editArgs = @()
    $ext = if ($image) { '.png' } elseif ($video) { '.mp4' } else { '.wav' }
    $copy = $false
    switch ($Tool) {
        'trim' {
            $start = Get-EditTime $settings.Start 'Start'
            $end = $Ctx.Duration
            if ($settings.End) { $end = [double](Get-EditTime $settings.End 'End') }
            if ([double]$start -ge $end -or $end -gt ($Ctx.Duration + 0.05)) { throw 'Use a start before the end and keep both within the input duration.' }
            $duration = ($end - [double]$start).ToString('0.########',[Globalization.CultureInfo]::InvariantCulture)
            if ($settings.Method -eq 'Fast copy') {
                if ($Ctx.Ext -notin @('.mp4','.mkv','.mov','.m4a','.mp3','.wav','.aac','.flac','.webm','.opus','.ogg','.avi')) { throw 'Fast copy is unavailable for this source container. Choose Accurate.' }
                $copy = $true; $ext = $Ctx.Ext
                $inputArgs = @('-ss',$start) + $inputArgs
                $editArgs += @('-avoid_negative_ts','make_zero')
            } else { $editArgs += @('-ss',$start) }
            $editArgs += @('-t',$duration)
        }
        'resize' {
            $dimensions = $settings.Size
            if ($settings.Preset -ne 'Custom') {
                $dimensions = @{ '480p'='854x480'; '720p'='1280x720'; '1080p'='1920x1080'; '1440p'='2560x1440'; '2160p'='3840x2160' }[$settings.Preset]
            }
            $size = Get-EditSize $dimensions
            if (-not $image -and ([int]$size.Width % 2 -or [int]$size.Height % 2)) { throw 'Use even width and height for a video resize.' }
            $filter = "scale=$($size.Width):$($size.Height):force_original_aspect_ratio=decrease"
            if (-not $image) { $filter += ':force_divisible_by=2' }
            $videoFilter += $filter
        }
        'crop' {
            if ($settings.Region -notmatch '^(\d{1,5}):(\d{1,5}):(\d{1,5}):(\d{1,5})$') { throw 'Enter crop as width:height:x:y.' }
            $w=[int]$Matches[1]; $h=[int]$Matches[2]; $x=[int]$Matches[3]; $y=[int]$Matches[4]
            $dims = Get-DisplayDimensions $Ctx
            if ($w -lt 2 -or $h -lt 2 -or $x+$w -gt $dims.Width -or $y+$h -gt $dims.Height) { throw 'The crop must fit inside the displayed image.' }
            $videoFilter += "crop=$($w):$($h):$($x):$($y):exact=1"
        }
        'rotate' {
            $videoFilter += switch ($settings.Direction) {
                'Right 90' { 'transpose=clock' }; 'Left 90' { 'transpose=cclock' }; '180' { 'hflip'; 'vflip' }
                'Flip horizontal' { 'hflip' }; 'Flip vertical' { 'vflip' }
            }
        }
        'fps' { $videoFilter += 'fps=' + (Get-EditNumber $settings.Fps 0.1 120 'FPS') }
        'volume' { $audioFilter += ('volume=' + (Get-EditNumber $settings.Gain -30 24 'Gain') + 'dB'); $audioFilter += 'alimiter=limit=0.95:level=false:latency=true' }
        'normalize' { $audioFilter += 'loudnorm=I=-16:TP=-1.5:LRA=11'; $editArgs += @('-ar','48000') }
        'mute' { $copy = $true; $ext = '.mkv' }
        'speed' {
            $speed = Get-EditNumber $settings.Speed 0.5 2 'Playback speed'
            if ($video) { $videoFilter += "setpts=(PTS-STARTPTS)/$speed" }
            if ($audio) { $audioFilter += "atempo=$speed" }
        }
        'gif' {
            $fps = Get-EditNumber $settings.Fps 1 30 'GIF FPS'
            $width = Get-EditNumber $settings.Width 16 1920 'GIF width' -Whole
            $colors = Get-EditNumber $settings.Colors 4 256 'Palette colors' -Whole
            $maxDuration = ''
            if ($settings.Duration) { $maxDuration = Get-EditNumber $settings.Duration 0.1 $Ctx.Duration 'GIF duration' }
            return @{ Special='gif'; Ext='.gif'; Gif=@{ Fps=$fps; Width=$width; Colors=$colors; Dither=$settings.Dither; Duration=$maxDuration } }
        }
        'frames' {
            $fps = Get-EditNumber $settings.Fps 0.1 120 'Extraction FPS'
            $quality = $null
            if ($settings.Quality) {
                $bounds = @{ jpg=@(2,31); png=@(0,9); webp=@(0,100) }[$settings.Format]
                $quality = Get-EditNumber $settings.Quality $bounds[0] $bounds[1] 'Image quality or compression' -Whole
            }
            return @{ Special='frames'; Fps=[double]$fps; Format=$settings.Format; Quality=$quality }
        }
    }
    $args = @('-nostdin','-n') + $inputArgs + $editArgs
    if ($video) { $args += @('-map',('0:' + $Ctx.Video[0].index)) }
    if ($audio) { $args += @('-map',('0:' + $Ctx.Audio[0].index)) }
    $args += @('-sn','-dn','-map_chapters','-1')
    if ($copy) { $args += @('-c','copy') }
    elseif ($image) {
        if ($videoFilter.Count) { $args += @('-vf',($videoFilter -join ',')) }
        $args += @('-c:v','png','-frames:v','1','-update','1')
    } else {
        if ($video) {
            $videoFilter += 'pad=ceil(iw/2)*2:ceil(ih/2)*2'
            $args += @('-vf',($videoFilter -join ','),'-c:v','libx264','-preset','medium','-crf','20','-pix_fmt','yuv420p','-movflags','+faststart')
            if ($Tool -eq 'speed') { $args += @('-fps_mode','vfr') }
        }
        if ($audioFilter.Count) { $args += @('-af',($audioFilter -join ',')) }
        if ($audio) {
            if ($video -and $Tool -ne 'trim' -and -not $audioFilter.Count -and $Ctx.Audio[0].codec_name -eq 'aac') { $args += @('-c:a','copy') }
            elseif ($video) { $args += @('-c:a','aac','-b:a','192k') }
            else { $args += @('-c:a','pcm_s24le') }
        }
    }
    $warnings = @()
    $mapCount = [int]$video + [int]$audio
    if ($Tool -eq 'mute') { $warnings += 'Only the primary video track will be saved. All audio streams will be removed.' }
    elseif (@($Ctx.Streams).Count -gt $mapCount) { $warnings += 'This edit retains the first applicable video and audio tracks. Other streams will be omitted.' }
    if ($Tool -eq 'trim' -and $copy) { $warnings += 'Fast copy starts at a nearby keyframe and can include extra frames.' }
    return @{ Args=$args; Ext=$ext; Warning=($warnings -join ' ') }
}

function Invoke-MediaEdit {
    param([string]$Tool,[hashtable]$Options)
    $c = $script:Ctx
    $plan = Get-EditPlan $c $Tool $Options
    if ($plan.Warning) { Write-ToolLog $plan.Warning }
    if ($plan.Special -eq 'frames') { return Invoke-Frames $plan.Fps $plan.Format $plan.Quality }
    $out = New-OutputPath ('_' + $Tool) $plan.Ext
    if ($plan.Special -eq 'gif') { return Invoke-Gif $out -Options $plan.Gif -LogCommand }
    Invoke-Step -Phase (Get-OperationLabel ('edit:' + $Tool) 0) -Arguments ($plan.Args + $out) -LogCommand
    return @{ Out=$out }
}

function Get-AssemblyCanvas {
    param([string]$Size)
    $dims = Get-EditSize $Size
    if ([int]$dims.Width % 2 -or [int]$dims.Height % 2) { throw 'Use even width and height for the output canvas.' }
    'scale={0}:{1}:force_original_aspect_ratio=decrease:force_divisible_by=2,pad={0}:{1}:(ow-iw)/2:(oh-ih)/2,setsar=1' -f $dims.Width,$dims.Height
}

function Get-AssemblyCopySignature {
    param($Ctx)
    if ($Ctx.Streams.Count -ne ($Ctx.Video.Count + $Ctx.Audio.Count)) { return }
    if ($Ctx.Video.Count -and $Ctx.Video[0].codec_name -notin @('h264','hevc','vp8','vp9','av1','mpeg4','mpeg2video')) { return }
    if ($Ctx.Audio.Count -and $Ctx.Audio[0].codec_name -notin @('aac','mp3','opus','vorbis','flac','pcm_s16le','pcm_s24le','ac3')) { return }
    $values = foreach ($stream in $Ctx.Streams) {
        $stream.codec_type; $stream.codec_name; $stream.profile; $stream.level; $stream.extradata_hash
        $stream.width; $stream.height; $stream.pix_fmt; $stream.sample_aspect_ratio; $stream.avg_frame_rate; $stream.time_base
        $stream.sample_rate; $stream.sample_fmt; $stream.channels; $stream.channel_layout
        foreach ($rotation in @($stream.side_data_list | Where-Object { $null -ne $_.rotation })) { $rotation.rotation }
    }
    return ($values -join '|')
}

function Invoke-MediaAssembly {
    param([string]$Tool,[hashtable]$Options)
    $c = $script:Ctx
    $paths = @($Options.Inputs)
    if ($paths.Count -lt 2) { throw 'Select at least two input files in the desired order.' }
    $inputs = foreach ($path in $paths) {
        if (Test-JobCanceled $c) { throw 'Canceled.' }
        New-Ctx $path $c.OutputDir
    }
    $fps = '12'; $size = '1280x720'
    if ($Tool -eq 'join') { $fps = '30' }
    if ($Options.Fps) { $fps = Get-EditNumber $Options.Fps 0.1 120 'FPS' }
    if ($Options.Size) { $size = $Options.Size }
    $work = Join-Path $c.OutputDir 'assembly_work'
    $null = New-Item -ItemType Directory -Path $work -ErrorAction Stop
    if ($Tool -eq 'sequence') {
        if (@($inputs | Where-Object MediaType -ne 'Image').Count) { throw 'Image sequences require still images. Remove video, audio and animated images.' }
        $canvas = Get-AssemblyCanvas $size
        $ext = 'mp4'
        if ($Options.Format) { $ext = $Options.Format.ToLowerInvariant() }
        if ($ext -notin @('mp4','mkv')) { throw 'Image sequence output must be MP4 or MKV.' }
        for ($i=0; $i -lt $inputs.Count; $i++) {
            $clipCtx = $inputs[$i]
            $frame = Join-Path $work ('frame_{0:D6}.png' -f ($i+1))
            Invoke-Step -Phase ('Preparing image ' + ($i+1) + '/' + $inputs.Count) -Arguments @(
                '-nostdin','-n','-i',$clipCtx.InputFile,'-map',('0:'+$clipCtx.Video[0].index),'-vf',($canvas + ',format=rgb24'),
                '-frames:v','1','-update','1','-c:v','png',$frame)
        }
        $out = New-OutputPath '_sequence' ('.' + $ext)
        Invoke-Step -Phase 'Encoding image sequence' -Arguments @('-nostdin','-n','-framerate',$fps,'-start_number','1','-i',(Join-Path $work 'frame_%06d.png'),
            '-an','-c:v','libx264','-preset','medium','-crf','20','-pix_fmt','yuv420p',$out) -LogCommand
        return @{ Out=$out; Note=($inputs.Count.ToString() + ' images in queue order') }
    }

    $media = $inputs[0].MediaType
    if ($media -notin @('Video','Audio') -or @($inputs | Where-Object { $_.MediaType -ne $media -or $_.Duration -le 0 }).Count) {
        throw 'Join requires either video clips or audio files with measurable durations. Keep the input types together.'
    }
    $method = 'Auto'
    if ($Options.Method) { $method = $Options.Method }
    if ($method -notin @('Auto','Copy','Encode')) { throw 'Choose Auto, Copy or Encode for joining files.' }
    $signature = Get-AssemblyCopySignature $inputs[0]
    $copy = $signature -and -not @($inputs | Where-Object { (Get-AssemblyCopySignature $_) -cne $signature }).Count
    if ($method -eq 'Copy' -and -not $copy) { throw 'Stream parameters differ or include unsupported tracks. Select Auto or Encode to normalize the clips.' }
    $video = $media -eq 'Video'
    $ext = if ($video) { '.mkv' } else { '.mka' }
    $out = New-OutputPath '_joined' $ext
    $manifest = Join-Path $work 'inputs.ffconcat'
    if ($copy -and $method -ne 'Encode') {
        try {
            Invoke-ConcatStep $inputs.InputFile $manifest $out
            return @{ Out=$out; Note='Joined in queue order using stream copy.' }
        } catch {
            if ($method -eq 'Copy' -or (Test-JobCanceled $c) -or $_.Exception.Message -eq 'Canceled.') { throw }
            if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force -ErrorAction Stop }
            Write-ToolLog ('Copy join failed. Encoding compatible clips: ' + $_.Exception.Message)
        }
    }

    $canvas = ''
    if ($video) { $canvas = Get-AssemblyCanvas $size }
    $hasAudio = @($inputs | Where-Object { $_.Audio.Count -gt 0 }).Count -gt 0
    Write-ToolLog 'Joining re-encoded clips. Only the first applicable video and audio streams are retained.'
    $normalized = for ($i=0; $i -lt $inputs.Count; $i++) {
        $clipCtx = $inputs[$i]
        $clip = Join-Path $work ('clip_{0:D6}' -f $i)
        $clip += $ext
        $args = @('-nostdin','-n','-i',$clipCtx.InputFile)
        if ($video -and $hasAudio -and -not $clipCtx.Audio.Count) { $args += @('-f','lavfi','-i','anullsrc=r=48000:cl=stereo') }
        if ($video) {
            $args += @('-map',('0:' + $clipCtx.Video[0].index),'-vf',($canvas + ',fps=' + $fps),'-c:v','libx264','-preset','medium','-crf','20','-pix_fmt','yuv420p')
        }
        if ($hasAudio) {
            $map = '1:a:0'
            if ($clipCtx.Audio.Count) { $map = '0:' + $clipCtx.Audio[0].index }
            $args += @('-map',$map,'-ar','48000','-ac','2','-c:a','pcm_s24le')
            if ($video) { $args += @('-af','apad','-shortest') }
        }
        $args += @('-map_metadata','-1','-map_chapters','-1',$clip)
        Invoke-Step -Phase ('Normalizing clip ' + ($i+1) + '/' + $inputs.Count) -Arguments $args
        $clip
    }
    Invoke-ConcatStep $normalized $manifest $out
    return @{ Out=$out; Note='Joined normalized clips in queue order.' }
}

function Invoke-ConcatStep {
    param([string[]]$Paths,[string]$Manifest,[string]$Output)
    $lines = @('ffconcat version 1.0')
    foreach ($path in $Paths) {
        # ffconcat uses a single-quoted token and an escaped apostrophe outside it.
        $escaped = [IO.Path]::GetFullPath($path).Replace('\','/').Replace("'","'\''")
        $lines += "file '$escaped'"
    }
    [IO.File]::WriteAllLines($Manifest,$lines,(New-Object Text.UTF8Encoding($false)))
    Invoke-Step -Phase 'Joining in queue order' -Arguments @('-nostdin','-n','-f','concat','-safe','0','-protocol_whitelist','file',
        '-i',$Manifest,'-map','0','-map_chapters','-1','-c','copy',$Output) -LogCommand
}

function Invoke-ModeCore {
    param([string]$Mode, [double]$Fps,[hashtable]$ConvertSettings)
    if ($Mode -like 'convert:*') { return Invoke-Convert -Target $Mode.Substring(8) -Settings $ConvertSettings }
    if ($Mode -in @('edit:join','edit:sequence')) { return Invoke-MediaAssembly $Mode.Substring(5) $ConvertSettings }
    if ($Mode -like 'edit:*') { return Invoke-MediaEdit $Mode.Substring(5) $ConvertSettings }
    if ($Mode -in @('half','limit','custom','split','frames') -and $Mode -notin @(Get-AvailableOperations $script:Ctx)) { throw 'This operation is not available for the selected file.' }
    switch ($Mode) {
        'half'   { return Invoke-Compress 'half' }
        'limit'  { return Invoke-Compress 'limit' }
        'custom' { return Invoke-Compress 'custom' }
        'mp3'    { return Invoke-Mp3 }
        'gif'    { return Invoke-Gif }
        'split'  { return Invoke-Split -AudioExtension $ConvertSettings.SplitAudioExtension }
        'frames' { return Invoke-Frames -Fps $Fps }
        default  { throw ("Unknown mode '" + $Mode + "'.") }
    }
}

function Publish-StagedOutput {
    param([string]$Path, [string]$Destination)
    $item = Get-Item -LiteralPath $Path -ErrorAction Stop
    if (-not $item.PSIsContainer -and $item.Length -le 0) { throw 'FFmpeg produced an empty output.' }
    $stem = $item.Name; $ext = ''
    if (-not $item.PSIsContainer) { $stem = $item.BaseName; $ext = $item.Extension }
    for ($i=0; $i -lt 10000; $i++) {
        $name = $stem + $ext
        if ($i -gt 0) { $name = $stem + '_' + $i + $ext }
        $final = Join-Path $Destination $name
        if (Test-Path -LiteralPath $final) { continue }
        try {
            if ($item.PSIsContainer) { [IO.Directory]::Move($Path,$final) }
            else { [IO.File]::Move($Path,$final) }
            return $final
        } catch [System.IO.IOException] {
            if (-not (Test-Path -LiteralPath $final)) { throw }
        }
    }
    throw 'Could not allocate a unique output name.'
}

function Invoke-Mode {
    param([string]$Mode,[double]$Fps,[hashtable]$ConvertSettings)
    $c = $script:Ctx
    if ((Test-JobCanceled $c)) { throw 'Canceled.' }
    if ($Mode -like 'convert:*') { return Invoke-ModeCore -Mode $Mode -Fps $Fps -ConvertSettings $ConvertSettings }
    $destination = $c.OutputDir
    $stage = Join-Path $destination ('.mediatoolbox_job_' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $stage -ErrorAction Stop
    try {
        $c.OutputDir = $stage
        $r = Invoke-ModeCore -Mode $Mode -Fps $Fps -ConvertSettings $ConvertSettings
        if ((Test-JobCanceled $c)) { throw 'Canceled.' }
        foreach ($key in @('Out','Second')) {
            if ($r[$key]) {
                $item = Get-Item -LiteralPath $r[$key] -ErrorAction Stop
                if (-not $item.PSIsContainer -and $item.Length -le 0) { throw 'FFmpeg produced an empty output.' }
            }
        }
        # Commit only after every requested output exists. Never overwrite an existing path.
        $published = @()
        try {
            foreach ($key in @('Out','Second')) {
                if ($r[$key]) { $r[$key] = Publish-StagedOutput $r[$key] $destination; $published += $r[$key] }
            }
        } catch {
            if ($published.Count) { throw ('Publishing failed. Completed output retained at: ' + ($published -join ', ') + '. ' + $_.Exception.Message) }
            throw
        }
        return $r
    } finally {
        $c.OutputDir = $destination
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-WorkOrder {
    param([string[]]$Paths,[string]$Mode,[double]$Fps,[hashtable]$Options,[bool]$BesideSource)
    if ($Mode -in @('edit:join','edit:sequence')) {
        $assembly = @{}
        if ($Options) { $assembly = $Options.Clone() }
        $assembly.Inputs = $Paths
        return Invoke-Mode $Mode $Fps $assembly
    }
    if ($Paths.Count -gt 1) { return Invoke-Queue $Paths $Mode $Fps $Options $BesideSource }
    return Invoke-Mode $Mode $Fps $Options
}

function Invoke-Queue {
    param([string[]]$Paths,[string]$Mode,[double]$Fps,[hashtable]$Options,[bool]$BesideSource)
    $owner = $script:Ctx
    $state = $owner.ProgressState
    $results = New-Object 'System.Collections.Generic.List[object]'
    $success = 0; $failed = 0; $stopped = 0
    try {
        for ($i=0; $i -lt $Paths.Count; $i++) {
            $file = $Paths[$i]
            $result = [ordered]@{ Path=$file; Status='Canceled'; Out=''; Second=''; Note='Queue stopped.' }
            if (-not (Test-JobCanceled $owner)) {
                $script:Ctx = $owner
                if ($state) { $state.BatchIndex = $i + 1; $state.ProgressPct = -1.0; $state.ProgressPhase = 'Reading input' }
                try {
                    $dest = $owner.OutputDir
                    if ($BesideSource) { $dest = Split-Path -Parent (Resolve-Path -LiteralPath $file -ErrorAction Stop).Path }
                    $c = New-Ctx $file $dest
                    $script:Ctx = $c
                    $c.BatchOwner = $owner
                    $c.LogQueue = $owner.LogQueue
                    $c.ProgressState = $state
                    $c.Settings.CustomTargetMB = $owner.Settings.CustomTargetMB
                    if ($Options -and $Options.QueueTargetUnit) {
                        $c.Settings.CustomTargetMB = Get-TargetMB $Options.QueueTargetValue $Options.QueueTargetUnit $c.ItemLength
                    }
                    Write-ToolLog ("File " + ($i+1) + '/' + $Paths.Count + ' - ' + $file)
                    $r = Invoke-Mode $Mode $Fps $Options
                    $result.Status = 'Done'
                    $result.Out = $r.Out
                    $result.Second = $r.Second
                    $result.Note = $r.Note
                    $success++
                } catch {
                    if (-not (Test-JobCanceled $owner) -and $_.Exception.Message -ne 'Canceled.') {
                        $result.Status = 'Failed'
                        $result.Note = $_.Exception.Message
                        $failed++
                    } else { $owner.CancelRequested = $true }
                }
            }
            if ($result.Status -eq 'Canceled') { $stopped++ }
            $results.Add([pscustomobject]$result)
            $detail = @($result.Out,$result.Second,$result.Note) | Where-Object { $_ }
            Write-ToolLog ($result.Status + ' - ' + $file + ' - ' + ($detail -join ' | '))
        }
        return @{ Note="$success completed, $failed failed, $stopped canceled. See the log for each file."; Results=$results.ToArray() }
    } finally { $script:Ctx = $owner }
}
'@

. ([scriptblock]::Create($EngineCode))
# =====================================================================
#  Media Toolbox GUI - part 2: UI / entry point
# =====================================================================

$ErrorActionPreference = 'Stop'

$OutputDir = $env:BAT_DIR
if (-not $OutputDir) { $OutputDir = Split-Path -Parent $PSCommandPath }
if (-not $OutputDir) { $OutputDir = (Get-Location).Path }
$OutputDir = [IO.Path]::GetFullPath($OutputDir)
$script:ToolboxDir = $OutputDir
if (-not $env:BAT_DIR) { $env:BAT_DIR = $OutputDir }
$script:OutputPreference = 'toolbox'
$script:CustomOutputDir = ''
$script:PreferencePath = $null
if ($env:LOCALAPPDATA) {
    $script:PreferencePath = Join-Path $env:LOCALAPPDATA 'MediaToolbox\settings.json'
    try {
        $settingsFile = $script:PreferencePath
        if (-not (Test-Path -LiteralPath $settingsFile)) {
            $settingsFile = Join-Path $env:LOCALAPPDATA 'FFmpegToolbox\settings.json'
        }
        if (Test-Path -LiteralPath $settingsFile) {
            $pref = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json
            if ($pref.OutputMode -in @('toolbox','source','custom')) {
                $script:OutputPreference = $pref.OutputMode
                $script:CustomOutputDir = [string]$pref.CustomPath
            }
        }
    } catch { Write-Host 'Ignoring unreadable output settings.' }
}
function Resolve-OutputDirectory {
    param([string]$InputPath,[string]$Mode,[string]$CustomPath)
    $dir = switch ($Mode) {
        'source' { Split-Path -Parent (Resolve-Path -LiteralPath $InputPath -ErrorAction Stop).Path }
        'custom' { $CustomPath }
        default { $script:ToolboxDir }
    }
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) { throw 'Output directory does not exist. Choose another folder.' }
    return (Resolve-Path -LiteralPath $dir -ErrorAction Stop).Path
}
function Test-OutputDirectory {
    param([string]$Dir)
    $test = Join-Path $Dir ('.mediatoolbox_write_' + [guid]::NewGuid().ToString('N'))
    $stream = [IO.File]::Open($test,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $stream.Dispose() } finally { [IO.File]::Delete($test) }
}
function Save-OutputPreference {
    if (-not $script:PreferencePath) { return }
    $dir = Split-Path -Parent $script:PreferencePath
    $null = New-Item -ItemType Directory -Path $dir -Force
    @{ OutputMode=$script:OutputPreference; CustomPath=$script:CustomOutputDir } | ConvertTo-Json | Set-Content -LiteralPath $script:PreferencePath -Encoding UTF8
}


$GuiAvailable = $false
if (-not ($env:MEDIATOOLBOX_HEADLESS -or $env:FFTB_HEADLESS)) {
    try {
        Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
        $GuiAvailable = $true
    } catch { $GuiAvailable = $false }
}

# UI settings
$UiSettings = @{
    HideConsole   = $true   # hide the black console window while the GUI is open
    EtaMinPct     = 0.02    # wait for this much progress before guessing time left
    EtaMinSeconds = 3       # ...and for this many seconds
    ThumbAtPct    = 0.1     # thumbnail is taken this far into the video
    ThumbWidth    = 320     # thumbnail size in pixels (shown max ThumbMaxHeight tall)
    ThumbMaxHeight = 140
    Credit        = 'By agentihd (10%) and Claude (90%)'
}

function Set-ConsoleVisible {
    # Shows or hides the black console window that the .bat opened.
    param([bool]$On)
    try {
        if (-not ('FFTB.ConsoleWin' -as [type])) {
            Add-Type -Namespace FFTB -Name ConsoleWin -MemberDefinition @"
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
"@
        }
        $hwnd = [FFTB.ConsoleWin]::GetConsoleWindow()
        if ($hwnd -eq [IntPtr]::Zero) { return }
        # 5 = show, 0 = hide
        if ($On) { [void][FFTB.ConsoleWin]::ShowWindow($hwnd, 5) } else { [void][FFTB.ConsoleWin]::ShowWindow($hwnd, 0) }
    } catch {}
}

function Get-Thumbnail {
    # Grabs one small frame from the video. Returns a WPF image, or $null.
    param($Ctx)
    if ($Ctx.Video.Count -eq 0) { return $null }
    $jpg = Join-Path $Ctx.TempDir ('mediatoolbox_thumb_' + [guid]::NewGuid().ToString('N') + '.jpg')
    $seek = [math]::Floor($Ctx.Duration * $UiSettings.ThumbAtPct)
    try {
        $grab = @('-map',('0:' + $Ctx.Video[0].index),'-frames:v','1','-update','1','-vf',('scale=' + $UiSettings.ThumbWidth + ':-2'),'-q:v','3',$jpg)
        & $Ctx.Ffmpeg -hide_banner -loglevel quiet -y -ss $seek -i $Ctx.InputFile @grab
        # nothing found (e.g. MP3 cover art)? try again without seeking
        if (-not (Test-Path -LiteralPath $jpg)) { & $Ctx.Ffmpeg -hide_banner -loglevel quiet -y -i $Ctx.InputFile @grab }
        if (-not (Test-Path -LiteralPath $jpg)) { return $null }
        $bmp = New-Object Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = 'OnLoad'   # read it now so the temp file can be deleted
        $bmp.UriSource = New-Object Uri($jpg)
        $bmp.EndInit()
        $bmp.Freeze()
        return $bmp
    } catch {
        return $null
    } finally {
        Remove-Item -LiteralPath $jpg -Force -ErrorAction SilentlyContinue
    }
}

$JobRunnerText = @'
param($Ctx, $Sync, $Mode, $Fps, $ConvertSettings, $Paths, $BesideSource)
$script:Ctx = $Ctx
$ErrorActionPreference = 'Stop'
try {
    Write-ToolLog ('Operation started: ' + (Get-OperationLabel $Mode $Fps))
    $r = Invoke-WorkOrder $Paths $Mode $Fps $ConvertSettings $BesideSource
    $Sync.Out = $r.Out
    if ($r.Note) { $Sync.Note = $r.Note } else { $Sync.Note = '' }
    if ($r.Second) { $Sync.Second = $r.Second } else { $Sync.Second = '' }
    $Sync.Error = ''
    if ($r.Out) { Write-ToolLog ('Output: ' + $r.Out) }
    if ($r.Second) { Write-ToolLog ('Second output: ' + $r.Second) }
    if ($r.Note) { Write-ToolLog $r.Note }
    Write-ToolLog 'Operation finished successfully.'
} catch {
    $Sync.Error = $_.Exception.Message
    if ($Sync.Error -eq 'Canceled.') {
        Write-ToolLog 'Operation canceled.'
    } else {
        Write-ToolLog ('ERROR: ' + $Sync.Error)
        if ($_.ScriptStackTrace) { Write-ToolLog ('Details: ' + $_.ScriptStackTrace) }
    }
} finally {
    $Sync.Done = $true
}
'@

function Format-Duration {
    param([double]$S)
    $ts = [TimeSpan]::FromSeconds([math]::Round($S))
    if ($ts.TotalHours -ge 1) { return ('{0:hh\:mm\:ss}' -f $ts) }
    return ('{0:mm\:ss}' -f $ts)
}

function Format-MediaSummary {
    param($Ctx)
    $parts = @($Ctx.MediaType)
    if ($Ctx.Duration -gt 0) { $parts += (Format-Duration $Ctx.Duration) }
    $parts += ([math]::Round($Ctx.ItemLength / 1000000, 2).ToString() + ' MB')
    if ($Ctx.Video.Count -gt 0) {
        $v = $Ctx.Video[0]
        $visualLabel = 'video: '
        if ($Ctx.MediaType -in @('Image','AnimatedImage')) { $visualLabel = 'image: ' }
        $parts += ($visualLabel + $v.codec_name + ' ' + $v.width + 'x' + $v.height)
    } else { $parts += 'no video' }
    if ($Ctx.Audio.Count -gt 0) { $parts += ('audio: ' + $Ctx.Audio[0].codec_name) } else { $parts += 'no audio' }
    return ($parts -join '   |   ')
}

function Read-ConsoleAnswer {
    param([string]$Prompt)
    $answer = Read-Host $Prompt
    if ($null -eq $answer) { throw 'Console input ended before an operation was confirmed.' }
    return $answer
}

function Read-ConvertChoice {
    param([string]$Label,$Choices)
    for ($i=0; $i -lt $Choices.Count; $i++) { Write-Host ('  ' + ($i+1) + ') ' + $Choices[$i].Label) }
    $number = 1
    do { $raw = Read-ConsoleAnswer ($Label + ' [Enter for first choice]') } until (-not $raw -or ([int]::TryParse($raw,[ref]$number) -and $number -in (1..$Choices.Count)))
    if (-not $raw) { $number = 1 }
    return $Choices[$number-1]
}

function Read-ConvertConsoleStream {
    param($Ctx,$Profile,[string]$Stream)
    $choices = @(Get-ConvertStreamChoices $Ctx $Profile $Stream)
    if (-not $choices.Count) { return }
    Write-Host $Stream
    $choice = Read-ConvertChoice 'Choose codec' $choices
    $selection = @{ Codec=$choice.Id; Quality='' }
    $devices = @()
    if ($Stream -eq 'Video') { $devices = @(Get-ConvertDeviceChoices $Ctx $Profile $choice.Encoder) }
    if ($choice.Encoder -and ($devices.Count -or $Ctx.Capabilities.Encoders.ContainsKey($choice.Encoder))) {
        $quality = Get-ConvertQuality $choice.Encoder
        if ($quality) {
            for ($i=0; $i -lt $quality.Presets.Count; $i++) {
                $preset = $quality.Presets[$i]
                Write-Host ('  ' + ($i+1) + ') ' + $preset.Label + ' (' + $preset.Value + ')')
            }
            $number = 0
            do { $raw = Read-ConsoleAnswer 'Choose preset [Enter] Default, [C] Custom' } until (-not $raw -or $raw -eq 'C' -or ([int]::TryParse($raw,[ref]$number) -and $number -in (1..$quality.Presets.Count)))
            if ($raw -eq 'C') {
                do {
                    $selection.Quality = Read-ConsoleAnswer ($quality.Label + ' (' + $quality.Min + '-' + $quality.Max + ')')
                    try {
                        if (-not $selection.Quality) { throw 'Enter a quality value.' }
                        $hardware = ''
                        if ($devices.Count -and -not $Ctx.Capabilities.Encoders.ContainsKey($choice.Encoder)) {
                            $hardware = @(Get-ConvertHardwareEncoders $Ctx $Profile)[0].Encoder
                        }
                        $null = Resolve-ConvertStream $Ctx $Profile $Stream $selection $true $hardware
                        break
                    } catch { Write-Host $_.Exception.Message }
                } while ($true)
            } elseif ($raw) { $selection.Quality = $quality.Presets[$number-1].Id }
        }
    }
    if ($devices.Count) { $selection.Device = (Read-ConvertChoice 'H.264 encoder device' $devices).Id }
    if ($Stream -eq 'Video' -and $Profile.Group -eq 'Video' -and $selection.Device -in @($null,'','cpu')) {
        $speeds = @(Get-ConvertSpeedChoices $choice.Encoder)
        if ($speeds.Count) { $selection.Speed = (Read-ConvertChoice 'Encoding speed' $speeds).Id }
    }
    if ($Stream -eq 'Audio' -and $choice.Encoder) {
        $fidelityControls = @(Get-AudioFidelityControls $Ctx $Profile $choice.Encoder)
        if ($fidelityControls.Count -and (Read-ConsoleAnswer 'Change audio fidelity settings? [y/N]') -match '^y(es)?$') {
            $selection.Fidelity = @{}
            foreach ($control in $fidelityControls) {
                $value = Read-ConvertChoice $control.Label $control.Choices
                if ($value.Id) { $selection.Fidelity[$control.Key] = $value.Id }
            }
        }
    }
    return $selection
}

$script:LaunchInputs = @(
    $inputCount = 0
    if ([int]::TryParse($env:MEDIATOOLBOX_INPUT_COUNT,[ref]$inputCount) -and $inputCount -gt 0) {
        for ($i=1; $i -le $inputCount; $i++) { [Environment]::GetEnvironmentVariable("MEDIATOOLBOX_INPUT_$i") }
    } elseif ($env:INPUT) { $env:INPUT }
)

function Format-TrackLabel {
    param($Track)
    $parts = @("Stream $($Track.index)",[string]$Track.codec_name)
    if ($Track.tags.language) { $parts += $Track.tags.language }
    if ($Track.channels) { $parts += "$($Track.channels) channels" }
    if ($Track.tags.title) { $parts += $Track.tags.title }
    if ($Track.tags.filename) { $parts += $Track.tags.filename }
    return ($parts -join ' / ')
}

function Get-PrimaryTrackChoices {
    param($Catalog,$Profile)
    foreach ($track in $Catalog.Audio) { [pscustomobject]@{ Id=$track.index; Label=(Format-TrackLabel $track) } }
    if ($Profile.Group -eq 'Video' -and $Profile.Id -ne 'mxf') { [pscustomobject]@{ Id=-1; Label='Remove all audio' } }
}

function Read-OptionalTracks {
    param([string]$Title,$Tracks)
    if (-not $Tracks.Count) { return }
    Write-Host $Title
    foreach ($track in $Tracks) {
        if ((Read-ConsoleAnswer ((Format-TrackLabel $track) + ' [y/N]')) -match '^y(es)?$') { $track.index }
    }
}

function Read-ConversionTracks {
    param($Ctx,$Profile,$Catalog)
    $opts = @{}
    if ($Catalog.Audio.Count) {
        $primary = Read-ConvertChoice 'Primary audio' @(Get-PrimaryTrackChoices $Catalog $Profile)
        $opts.Audio = @()
        if ($primary.Id -ge 0) {
            $opts.Audio += $primary.Id
            if ($Catalog.Multi) {
                $compatible = @($Catalog.Audio | Where-Object { $_.index -ne $primary.Id -and $_.codec_name -in $Profile.CopyA })
                $opts.Audio += @(Read-OptionalTracks 'Additional audio to copy' $compatible)
            }
        }
    }
    $opts.Subtitles = @(Read-OptionalTracks 'Include compatible subtitles' $Catalog.Subtitles.Stream)
    $opts.Attachments = @(Read-OptionalTracks 'Include compatible attachments' $Catalog.Attachments)
    if ($Ctx.Chapters.Count) {
        $opts.Chapters = $Catalog.Chapters -and ((Read-ConsoleAnswer 'Keep chapters? [Y/n]') -notmatch '^n(o)?$')
    }
    if ($Catalog.Tags) {
        if ((Read-ConsoleAnswer 'Clear source tags? [y/N]') -match '^y(es)?$') { $opts.Metadata = 'strip' }
        $opts.Tags = @{}
        foreach ($tag in @('title','artist','album','comment')) {
            $value = Read-ConsoleAnswer ($tag + ' [Enter to keep existing value]')
            if ($value) { $opts.Tags[$tag] = $value }
        }
    }
    return $opts
}

function Test-TrackOptionsAvailable {
    param($Ctx,$Profile,$Catalog)
    ($Profile.Group -in @('Video','Audio')) -and
        ($Catalog.Audio.Count -or $Catalog.Subtitles.Count -or $Catalog.Attachments.Count -or $Catalog.Tags -or $Ctx.Chapters.Count)
}

function Get-SplitAudioChoicesForSelection {
    param($Ctx,[string[]]$Paths)
    if ($Ctx.Audio.Count) {
        $choices = @(Get-SplitAudioFormats $Ctx)
        if (-not $choices.Count) { throw 'No audio output formats are available for this input and FFmpeg build.' }
        return $choices
    }
    foreach ($path in $Paths) {
        if ($path -eq $Ctx.InputFile) { continue }
        try { $candidate = New-Ctx $path $Ctx.OutputDir } catch { continue } # The worker reports unreadable files.
        if (-not $candidate.Audio.Count) { continue }
        $choices = @(Get-SplitAudioFormats $candidate)
        if ($choices.Count) { return $choices }
    }
}

function Invoke-Headless {
    try {
        $paths = @($script:LaunchInputs)
        if (-not $paths.Count) {
            $paths = @((Read-ConsoleAnswer 'Full file paths separated by |') -split '\|' | ForEach-Object { $_.Trim().Trim('"') } | Where-Object { $_ })
        }
        if (-not $paths.Count) { return }
        $destChoice = Read-ConsoleAnswer ('Output folder: [Enter] saved preference (' + $script:OutputPreference + '), [T] toolbox, [S] source, [C] custom')
        $destMode = $script:OutputPreference; $destCustom = $script:CustomOutputDir
        switch ($destChoice) { 'T' { $destMode='toolbox' }; 'S' { $destMode='source' }; 'C' { $destMode='custom'; $destCustom=Read-ConsoleAnswer 'Existing output directory' } }
        $ctx = $null
        foreach ($path in $paths) {
            try {
                $dest = Resolve-OutputDirectory $path $destMode $destCustom
                Test-OutputDirectory $dest
                $ctx = New-Ctx $path $dest
                break
            } catch {
                if ($paths.Count -eq 1) { throw }
            }
        }
        if (-not $ctx) { throw 'No readable input files or writable output folder.' }
        if ($paths.Count -gt 1) {
            Write-Host ("Queue contains " + $paths.Count + ' files. The operation is applied in the listed order.')
            $paths | ForEach-Object { Write-Host ('  ' + $_) }
        }
        $script:OutputPreference=$destMode; $script:CustomOutputDir=$destCustom
        try { Save-OutputPreference } catch { Write-Host 'Could not save output preference.' }
        $script:Ctx = $ctx
        $ctx.LogQueue = $null
        $ctx.ProgressState = $null
        Write-Host ''
        Write-Host ('Input         : ' + $ctx.InputFile)
        Write-Host ('Output folder : ' + $ctx.OutputDir)
        Write-Host ''
        $ops = @(Get-AvailableOperations $ctx)
        $tools = @(Get-MediaTools $ctx $paths.Count)
        if ($tools.Count) { $ops += 'tools' }
        if (-not $ops.Count) { throw 'No available operations for this file.' }
        for ($i=0; $i -lt $ops.Count; $i++) {
            $label = Get-OperationLabel $ops[$i] 0
            if ($ops[$i] -eq 'convert') { $label = 'Convert to-' }
            if ($ops[$i] -eq 'frames') { $label = 'Chop frames (asks fps)' }
            if ($ops[$i] -eq 'tools') { $label = 'Editing and assembly tools' }
            Write-Host ('  ' + ($i+1) + ') ' + $label)
        }
        $choice=0
        do { $raw=Read-ConsoleAnswer 'Choose an option' } until ([int]::TryParse($raw,[ref]$choice) -and $choice -ge 1 -and $choice -le $ops.Count)
        $modeKey=$ops[$choice-1]; $fps=0.0
        $jobOptions = $null
        if ($modeKey -eq 'split') {
            $choices = @(Get-SplitAudioChoicesForSelection $ctx $paths)
            if ($choices.Count) {
                $choice = Read-ConvertChoice 'Audio output format' $choices
                $jobOptions = @{ SplitAudioExtension=$choice.Id }
            }
        }
        if ($modeKey -eq 'tools') {
            $tool = Read-ConvertChoice 'Choose a tool' $tools
            $modeKey = 'edit:' + $tool.Id
            $jobOptions = @{}
            foreach ($field in $tool.Fields) {
                if ($field.Choices.Count) {
                    $choices = @($field.Choices | ForEach-Object { [pscustomobject]@{ Label=$_ } })
                    $jobOptions[$field.Key] = (Read-ConvertChoice $field.Label $choices).Label
                } else {
                    $value = Read-ConsoleAnswer ($field.Label + ' [' + $field.Default + ']')
                    if (-not $value) { $value = $field.Default }
                    $jobOptions[$field.Key] = $value
                }
            }
            if ($tool.Id -notin @('join','sequence')) {
                $plan = Get-EditPlan $ctx $tool.Id $jobOptions
                if ($plan.Warning -and (Read-ConsoleAnswer ($plan.Warning + ' Continue? [y/N]')) -notmatch '^y(es)?$') { return }
            }
        }
        if ($modeKey -eq 'custom') {
            $unit=Read-ConsoleAnswer 'Target unit (MB or %)'
            $value=Read-ConsoleAnswer 'Target size'
            $ctx.Settings.CustomTargetMB=Get-TargetMB $value $unit $ctx.ItemLength
            $jobOptions=@{ QueueTargetUnit=$unit; QueueTargetValue=$value }
        }
        if ($modeKey -eq 'frames') {
            do { $raw=Read-ConsoleAnswer 'Frames per second (0.1-120)' } until ([double]::TryParse($raw,[ref]$fps) -and $fps -ge 0.1 -and $fps -le 120)
        }
        $convertSettings = $jobOptions
        if ($modeKey -eq 'convert') {
            $targets = @(Get-ConvertFormats $ctx)
            if (-not $targets.Count) { Write-Host 'Turn on Advanced conversion to see available targets.' }
            $advanced = (Read-ConsoleAnswer 'Advanced conversion? [y/N]') -match '^y(es)?$'
            if (-not $targets.Count -and -not $advanced) { return }
            if ($advanced) { $targets = @(Get-ConvertFormats $ctx -Advanced) }
            do {
                for ($i=0; $i -lt $targets.Count; $i++) {
                    $label = $targets[$i].Label
                    if ($advanced -and $targets[$i].Ext -eq (Get-CanonicalExtension $ctx.Ext)) { $label += ' (same format)' }
                    Write-Host ('  ' + ($i+1) + ') ' + $targets[$i].Group + ' / ' + $label)
                }
                do { $raw=Read-ConsoleAnswer 'Choose target format' } until ([int]::TryParse($raw,[ref]$choice) -and $choice -ge 1 -and $choice -le $targets.Count)
                $profile=$targets[$choice-1]
                if (-not $advanced) { break }
                $convertSettings = @{}
                $settingsCtx = $ctx
                $catalog = Get-ConvertTrackCatalog $ctx $profile
                if ($paths.Count -eq 1 -and (Test-TrackOptionsAvailable $ctx $profile $catalog) -and
                    (Read-ConsoleAnswer 'Configure tracks, chapters, or tags? [y/N]') -match '^y(es)?$') {
                    $convertSettings.Tracks = Read-ConversionTracks $ctx $profile $catalog
                    $settingsCtx = (Get-ConvertTrackMap $ctx $profile $convertSettings.Tracks).Ctx
                }
                foreach ($stream in @('Video','Audio')) {
                    if ($stream -eq 'Audio' -and -not $settingsCtx.Audio.Count) { continue }
                    $selection = Read-ConvertConsoleStream $settingsCtx $profile $stream
                    if ($selection) { $convertSettings[$stream] = $selection }
                }
                Write-Host (Get-ConvertPreview $ctx $profile $convertSettings)
                $action = Read-ConsoleAnswer '[S] Start, [B] Back to formats, [Enter] Cancel'
                if ($action -eq 'S') { break }
                if ($action -ne 'B') { return }
            } while ($true)
            $warning=Get-ConversionWarning $ctx $profile $convertSettings
            if ($warning -and (Read-ConsoleAnswer ($warning + ' Continue? [y/N]')) -notmatch '^y(es)?$') { return }
            $modeKey='convert:' + $profile.Id
        }
        $r = Invoke-WorkOrder $paths $modeKey $fps $convertSettings ($destMode -eq 'source')
        Write-Host ''
        if ($r.Out) { Write-Host ('Saved: ' + $r.Out) }
        if ($r.Note) { Write-Host ('  ' + $r.Note) }
        if ($r.Second) { Write-Host ('Saved: ' + $r.Second) }
        Write-Host 'All done.'
        if ($r.Results -and @($r.Results | Where-Object Status -ne 'Done').Count) { exit 1 }
    } catch {
        Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
        exit 1
    }
}

if ($GuiAvailable) {
try {
    $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Media Toolbox v1.0" Width="600" SizeToContent="Height" MinWidth="560"
        WindowStartupLocation="CenterScreen" ResizeMode="CanResize"
        Background="#16211B" AllowDrop="True" FontFamily="Segoe UI"
        UseLayoutRounding="True">
  <Window.Resources>
    <Style x:Key="GreenBtn" TargetType="Button">
      <Setter Property="Background" Value="#26382D"/>
      <Setter Property="Foreground" Value="#DCEFE2"/>
      <Setter Property="BorderBrush" Value="#3A5343"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"
                                Margin="{TemplateBinding Padding}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#31483A"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#9CCFB0"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#1B2921"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Background" Value="#1C2620"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#2A362E"/>
                <Setter TargetName="bd" Property="Opacity" Value="0.55"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
  <Grid Margin="18,14,18,14">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <StackPanel Grid.Row="0">
      <TextBlock Text="Media Toolbox" FontSize="20" FontWeight="SemiBold" Foreground="#E6F2E9"/>
      <TextBlock x:Name="TxtOutDir" FontSize="11" Foreground="#8FAF9C" Margin="0,2,0,0" Text="" TextWrapping="Wrap"/>
      <StackPanel x:Name="OutputChoices" Orientation="Horizontal" Margin="0,5,0,0">
        <Button x:Name="BtnOutToolbox" Style="{StaticResource GreenBtn}" Content="Toolbox folder" Margin="0,0,4,0"/>
        <Button x:Name="BtnOutSource" Style="{StaticResource GreenBtn}" Content="Source folder" Margin="0,0,4,0"/>
        <Button x:Name="BtnOutCustom" Style="{StaticResource GreenBtn}" Content="Browse output..."/>
      </StackPanel>
    </StackPanel>
    <Border Grid.Row="1" x:Name="DropZone" Margin="0,12,0,0" BorderBrush="#3A5343" BorderThickness="1.5"
            CornerRadius="8" Padding="14" Background="#1C2820" Cursor="Hand">
      <StackPanel>
        <Image x:Name="ImgThumb" Visibility="Collapsed" Stretch="Uniform" HorizontalAlignment="Center" Margin="0,0,0,8"/>
        <TextBlock x:Name="TxtDropBig" Text="Drag and drop media files here" FontSize="15" Foreground="#B4DCC4"
                   HorizontalAlignment="Center"/>
        <TextBlock x:Name="TxtDropSmall" Text="or click to browse" FontSize="11.5" Foreground="#8FAF9C"
                   HorizontalAlignment="Center" Margin="0,4,0,0"/>
        <TextBlock x:Name="TxtFileName" Visibility="Collapsed" FontSize="13" FontWeight="SemiBold" Foreground="#E6F2E9"
                   TextWrapping="Wrap" HorizontalAlignment="Center" TextAlignment="Center" Text=""/>
        <TextBlock x:Name="TxtFileInfo" Visibility="Collapsed" FontSize="11.5" Foreground="#8FAF9C"
                   TextWrapping="Wrap" HorizontalAlignment="Center" TextAlignment="Center" Margin="0,4,0,0" Text=""/>
      </StackPanel>
    </Border>
    <StackPanel Grid.Row="2" x:Name="QueuePanel" Margin="0,8,0,0" Visibility="Collapsed">
      <TextBlock x:Name="QueueHint" Foreground="#B4DCC4" Margin="0,0,0,4"/>
      <ListBox x:Name="QueueFiles" MaxHeight="84" ToolTip="Files run in this order"/>
      <StackPanel Orientation="Horizontal" Margin="0,4,0,0">
        <Button x:Name="BtnQueueUp" Content="Move up" Style="{StaticResource GreenBtn}" Margin="0,0,6,0"/>
        <Button x:Name="BtnQueueDown" Content="Move down" Style="{StaticResource GreenBtn}"/>
      </StackPanel>
    </StackPanel>
    <UniformGrid Grid.Row="3" x:Name="ModePanel" Columns="2" Margin="0,12,0,0" Visibility="Collapsed">
      <Button x:Name="BtnHalf" Style="{StaticResource GreenBtn}" Content="Compress to half size" Margin="0,0,6,6"/>
      <Button x:Name="BtnLimit" Style="{StaticResource GreenBtn}" Content="Compress under 19.99 MB" Margin="6,0,0,6"/>
      <Button x:Name="BtnCustom" Style="{StaticResource GreenBtn}" Content="Compress to custom size" Margin="0,6,6,0"/>
      <Button x:Name="BtnConvert" Style="{StaticResource GreenBtn}" Content="Convert to- &gt;" Margin="0,6,6,0"/>
      <Button x:Name="BtnSplit" Style="{StaticResource GreenBtn}" Content="Split audio / video" Margin="0,6,6,0"/>
      <Button x:Name="BtnFrames" Style="{StaticResource GreenBtn}" Content="Chop frames (asks fps)" Margin="6,6,0,0"/>
      <Button x:Name="BtnTools" Style="{StaticResource GreenBtn}" Content="Editing and assembly..." Margin="0,6,6,0"/>
    </UniformGrid>
    <Border Grid.Row="3" x:Name="ConvertPanel" Margin="0,12,0,0" Background="#1C2820" CornerRadius="8" Padding="10" BorderBrush="#3A5343" BorderThickness="1" Visibility="Collapsed">
      <DockPanel LastChildFill="True">
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
          <Button DockPanel.Dock="Right" x:Name="BtnConvertBack" Style="{StaticResource GreenBtn}" Content="&lt; Back"/>
          <TextBlock x:Name="TxtConvertTitle" Foreground="#DCEFE2" FontSize="14" FontWeight="SemiBold" VerticalAlignment="Center"/>
        </DockPanel>
        <CheckBox DockPanel.Dock="Top" x:Name="ConvertAdvanced" Content="Advanced conversion" Foreground="#DCEFE2" Margin="0,0,0,6"/>
              <StackPanel DockPanel.Dock="Bottom" x:Name="ConvertActions" Visibility="Collapsed" Orientation="Horizontal" Margin="0,8,0,0">
                <Button x:Name="BtnConvertTracks" Style="{StaticResource GreenBtn}" Content="Tracks and tags..." Margin="0,0,8,0"/>
                <Button x:Name="BtnConvertPreview" Style="{StaticResource GreenBtn}" Content="Preview command" Margin="0,0,8,0"/>
                <Button x:Name="BtnConvertStart" Style="{StaticResource GreenBtn}" Content="Start conversion"/>
              </StackPanel>
        <ScrollViewer MaxHeight="250" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
          <StackPanel>
            <StackPanel x:Name="ConvertChoices"/>
            <StackPanel x:Name="ConvertSettingsPanel" Visibility="Collapsed">
              <StackPanel x:Name="ConvertStreams"/>
              <TextBlock x:Name="TxtConvertHint" Foreground="#D98C7A" TextWrapping="Wrap" Margin="0,6,0,0"/>
            </StackPanel>
          </StackPanel>
        </ScrollViewer>
      </DockPanel>
    </Border>
    <StackPanel Grid.Row="4" x:Name="CustomPanel" Margin="0,12,0,0" Visibility="Collapsed">
      <StackPanel Orientation="Horizontal">
        <TextBlock Text="Target size:" Foreground="#DCEFE2" VerticalAlignment="Center"/>
        <TextBox x:Name="TxtCustomSize" Width="85" Text="19.99" Margin="8,0" Background="#101A14" Foreground="#E6F2E9" Padding="5"/>
        <ComboBox x:Name="CustomUnit" Width="70" SelectedIndex="0"><ComboBoxItem Content="MB"/><ComboBoxItem Content="%"/></ComboBox>
        <Button x:Name="BtnStartCustom" Style="{StaticResource GreenBtn}" Content="Compress" Margin="8,0"/>
        <Button x:Name="BtnCustomBack" Style="{StaticResource GreenBtn}" Content="Back"/>
      </StackPanel>
      <TextBlock x:Name="TxtCustomHint" Foreground="#D98C7A" TextWrapping="Wrap" Margin="0,4,0,0"/>
    </StackPanel>
    <StackPanel Grid.Row="4" x:Name="FpsPanel" Orientation="Horizontal" Margin="0,12,0,0" Visibility="Collapsed">
      <TextBlock Text="Frames per second:" Foreground="#DCEFE2" VerticalAlignment="Center" FontSize="13"/>
      <TextBox x:Name="TxtFps" Width="70" Margin="10,0,0,0" Text="12" Background="#101A14" Foreground="#E6F2E9"
               BorderBrush="#3A5343" Padding="6,4" VerticalAlignment="Center"/>
      <Button x:Name="BtnStartFrames" Style="{StaticResource GreenBtn}" Content="Start chopping" Margin="12,0,0,0" VerticalAlignment="Center"/>
      <TextBlock x:Name="TxtFpsHint" Foreground="#D98C7A" Margin="12,0,0,0" VerticalAlignment="Center" FontSize="12" Text=""/>
    </StackPanel>
    <StackPanel Grid.Row="5" x:Name="ProgressPanel" Margin="0,12,0,0" Visibility="Collapsed">
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <TextBlock Grid.Column="0" x:Name="TxtPhase" Foreground="#B4DCC4" FontSize="12.5" Text="Working..."/>
        <TextBlock Grid.Column="1" x:Name="TxtPct" Foreground="#8FAF9C" FontSize="12.5" Text=""/>
      </Grid>
      <ProgressBar x:Name="PbMain" Height="8" Minimum="0" Maximum="100" Margin="0,7,0,0"
                   Background="#101A14" Foreground="#9CCFB0" BorderBrush="#2C3E32"/>
      <Button x:Name="BtnCancel" Style="{StaticResource GreenBtn}" Content="Cancel" Width="90"
              HorizontalAlignment="Center" Margin="0,10,0,0"/>
    </StackPanel>
    <Border Grid.Row="6" x:Name="LogPanel" Margin="0,12,0,0" Background="#1C2820" CornerRadius="8"
            Padding="10" BorderBrush="#3A5343" BorderThickness="1" Visibility="Collapsed">
      <DockPanel LastChildFill="True">
        <TextBlock DockPanel.Dock="Top" Text="Operation log" FontSize="12.5" FontWeight="SemiBold"
                   Foreground="#9CCFB0"/>
        <TextBox x:Name="TxtLog" IsReadOnly="True" AcceptsReturn="True" TextWrapping="Wrap"
                 VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                 Background="#101A14" Foreground="#CFE2D3" BorderBrush="#2C3E32"
                 FontFamily="Consolas" FontSize="11" Padding="8" Margin="0,7,0,0"
                 VerticalContentAlignment="Top" Height="130" />
      </DockPanel>
    </Border>
    <Border Grid.Row="7" x:Name="ResultPanel" Margin="0,12,0,0" Background="#1C2820" CornerRadius="8"
            Padding="14" BorderBrush="#3A5343" BorderThickness="1" Visibility="Collapsed">
      <StackPanel>
        <TextBlock Text="Done" FontSize="14" FontWeight="SemiBold" Foreground="#9CCFB0"/>
        <TextBlock x:Name="TxtResultBody" FontSize="12.5" Foreground="#DCEFE2" TextWrapping="Wrap" Margin="0,6,0,0" Text=""/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,10,0,0">
          <Button x:Name="BtnNewInput" Style="{StaticResource GreenBtn}" Content="New Input" Width="110"/>
          <Button x:Name="BtnAgain" Style="{StaticResource GreenBtn}" Content="New Operation" Width="130" Margin="10,0,0,0"/>
        </StackPanel>
      </StackPanel>
    </Border>
    <Border Grid.Row="7" x:Name="ErrorPanel" Margin="0,12,0,0" Background="#231B18" CornerRadius="8"
            Padding="14" BorderBrush="#5A3A32" BorderThickness="1" Visibility="Collapsed">
      <StackPanel>
        <TextBlock Text="Something went wrong" FontSize="14" FontWeight="SemiBold" Foreground="#D98C7A"/>
        <TextBlock x:Name="TxtErrorBody" FontSize="12.5" Foreground="#EAD3CB" TextWrapping="Wrap" Margin="0,6,0,0" Text=""/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,10,0,0">
          <Button x:Name="BtnBack" Style="{StaticResource GreenBtn}" Content="Back" Width="90"/>
          <Button x:Name="BtnNewInput2" Style="{StaticResource GreenBtn}" Content="New Input" Width="110" Margin="10,0,0,0"/>
        </StackPanel>
      </StackPanel>
    </Border>
    <TextBlock Grid.Row="8" x:Name="TxtCredit" FontSize="10.5" Foreground="#5F7D6B"
               HorizontalAlignment="Right" Margin="0,10,0,0" Text=""/>
  </Grid>
  </ScrollViewer>
</Window>
'@

    $window = [Windows.Markup.XamlReader]::Parse($xaml)
    $window.MaxHeight = [math]::Max(360,[Windows.SystemParameters]::WorkArea.Height - 12)
    $script:Window = $window

    $script:Gui = @{}
    $names = @('TxtOutDir','OutputChoices','BtnOutToolbox','BtnOutSource','BtnOutCustom','DropZone','TxtDropBig','TxtDropSmall','TxtFileName','TxtFileInfo',
               'QueuePanel','QueueHint','QueueFiles','BtnQueueUp','BtnQueueDown','ModePanel','BtnHalf','BtnLimit','BtnCustom','BtnConvert','BtnSplit','BtnFrames','BtnTools',
               'ConvertPanel','BtnConvertBack','TxtConvertTitle','ConvertChoices','ConvertAdvanced','ConvertSettingsPanel',
               'ConvertStreams','TxtConvertHint','ConvertActions','BtnConvertTracks','BtnConvertPreview','BtnConvertStart',
               'FpsPanel','TxtFps','TxtFpsHint','BtnStartFrames','CustomPanel','TxtCustomSize','CustomUnit','BtnStartCustom','BtnCustomBack','TxtCustomHint',
               'ProgressPanel','TxtPhase','TxtPct','PbMain','BtnCancel',
               'LogPanel','TxtLog','ResultPanel','TxtResultBody','BtnAgain','BtnNewInput',
               'ErrorPanel','TxtErrorBody','BtnBack','BtnNewInput2','ImgThumb','TxtCredit')
    foreach ($n in $names) { $script:Gui[$n] = $window.FindName($n) }

    $script:Sync = [hashtable]::Synchronized(@{})
    $script:Sync.LogQueue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    $script:Sync.ProgressPhase = ''
    $script:Sync.ProgressPct = -1.0
    $script:Sync.Window = $window
    $script:Sync.Ctl = $script:Gui

    $script:QueuePaths = @()
    $script:State = 'empty'
    $script:PrevState = 'empty'
    $script:FpsPanelOpen = $false; $script:CustomPanelOpen = $false
    $script:ConvertPanelOpen = $false
    $script:Ctx = $null
    $script:Job = $null
    $script:JobRunning = $false
    $script:CloseAfterJob = $false

    $script:BrushNormal = (New-Object Windows.Media.BrushConverter).ConvertFromString('#3A5343')
    $script:BrushHover  = (New-Object Windows.Media.BrushConverter).ConvertFromString('#9CCFB0')

    function Set-Vis {
        param($Element, [bool]$On)
        if ($On) { $Element.Visibility = 'Visible' } else { $Element.Visibility = 'Collapsed' }
    }

    function Set-WindowState {
        param([string]$S)
        $script:State = $S
        $g = $script:Gui
        $empty = ($S -eq 'empty')
        $loaded = ($S -eq 'loaded')
        $g['OutputChoices'].IsEnabled = ($S -ne 'running')
        Set-Vis $g['TxtDropBig'] $empty
        Set-Vis $g['TxtDropSmall'] $empty
        Set-Vis $g['TxtFileName'] (-not $empty)
        Set-Vis $g['TxtFileInfo'] (-not $empty)
        Set-Vis $g['ImgThumb'] ((-not $empty) -and ($null -ne $g['ImgThumb'].Source))
        Set-Vis $g['QueuePanel'] ($loaded -and $script:QueuePaths.Count -gt 1 -and -not $script:ConvertPanelOpen)
        Set-Vis $g['ModePanel'] ($loaded -and -not $script:ConvertPanelOpen)
        Set-Vis $g['ConvertPanel'] ($loaded -and $script:ConvertPanelOpen)
        if ($loaded -and $script:Ctx) {
            $ops = @(Get-AvailableOperations $script:Ctx)
            Set-Vis $g['BtnTools'] (@(Get-MediaTools $script:Ctx $script:QueuePaths.Count).Count -gt 0)
            foreach ($pair in @(@('BtnHalf','half'),@('BtnLimit','limit'),@('BtnCustom','custom'),@('BtnConvert','convert'),@('BtnSplit','split'),@('BtnFrames','frames'))) {
                Set-Vis $g[$pair[0]] ($pair[1] -in $ops)
            }
        }
        Set-Vis $g['CustomPanel'] ($loaded -and $script:CustomPanelOpen -and -not $script:ConvertPanelOpen)
        Set-Vis $g['FpsPanel'] ($loaded -and $script:FpsPanelOpen -and -not $script:ConvertPanelOpen)
        Set-Vis $g['ProgressPanel'] ($S -eq 'running')
        Set-Vis $g['LogPanel'] (-not $empty)
        Set-Vis $g['ResultPanel'] ($S -eq 'result')
        Set-Vis $g['ErrorPanel'] ($S -eq 'error')
    }

    function Add-UiLog {
        param([string]$Message)
        $line = '[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $Message
        $box = $script:Gui['TxtLog']
        $box.AppendText($line + [Environment]::NewLine)
        $box.ScrollToEnd()
    }

    function Drain-WorkerLog {
        $queue = $script:Sync.LogQueue
        if ($null -eq $queue) { return }
        while ($true) {
            $line = $null
            if (-not $queue.TryDequeue([ref]$line)) { break }
            $script:Gui['TxtLog'].AppendText([string]$line + [Environment]::NewLine)
        }
        $script:Gui['TxtLog'].ScrollToEnd()
    }

    function Update-ProgressUi {
        if (-not $script:JobRunning) { return }
        $phase = [string]$script:Sync.ProgressPhase
        $pct = [double]$script:Sync.ProgressPct
        if ($phase) {
            if ($script:Sync.BatchTotal -gt 1) {
                $phase = "File $($script:Sync.BatchIndex)/$($script:Sync.BatchTotal) - $phase"
            }
            $script:Gui['TxtPhase'].Text = $phase
        }
        # a new phase restarts the time-left clock
        if ($phase -ne $script:EtaPhase) {
            $script:EtaPhase = $phase
            $script:EtaStart = Get-Date
        }
        if ($pct -ge 0) {
            # 0.0 / 100.0 must stay decimals, or [math] rounds the value to 0 or 1
            $value = [math]::Max(0.0, [math]::Min(100.0, $pct * 100.0))
            $script:Gui['PbMain'].IsIndeterminate = $false
            $script:Gui['PbMain'].Value = $value
            $text = ([math]::Floor($value)).ToString() + '%'
            $elapsed = ((Get-Date) - $script:EtaStart).TotalSeconds
            if ($pct -ge $UiSettings.EtaMinPct -and $elapsed -ge $UiSettings.EtaMinSeconds) {
                $left = $elapsed * (1.0 - $pct) / $pct
                $text += '   ~' + (Format-Duration $left) + ' left'
            } else {
                $text += '   estimating...'
            }
            if ($script:Sync.BatchTotal -gt 1) {
                $finished = [math]::Max(0,$script:Sync.BatchIndex-1)
                $text = ([math]::Floor($value)).ToString() + "% current step / $finished of $($script:Sync.BatchTotal) files finished"
            }
            $script:Gui['TxtPct'].Text = $text
        } else {
            $script:Gui['PbMain'].IsIndeterminate = $true
            $script:Gui['TxtPct'].Text = ''
        }
    }

    function Start-JobRun {
        param([string]$Mode, [double]$Fps,[hashtable]$ConvertSettings)
        if ($script:State -ne 'loaded' -or -not $script:Ctx) { return }
        try { Test-OutputDirectory $script:Ctx.OutputDir } catch {
            $script:Gui['TxtErrorBody'].Text = 'Output folder is not writable: ' + $_.Exception.Message
            Set-WindowState 'error'; return
        }
        $s = $script:Sync
        $s.Done = $false; $s.Error = ''; $s.Out = ''; $s.Note = ''; $s.Second = ''
        $s.ProgressPhase = 'Starting...'; $s.ProgressPct = -1.0
        $s.BatchTotal = $script:QueuePaths.Count; $s.BatchIndex = 0
        if ($Mode -in @('edit:join','edit:sequence')) { $s.BatchTotal = 0 }
        $script:EtaPhase = ''
        $script:EtaStart = Get-Date
        $script:Ctx.CancelRequested = $false
        $script:Ctx.LogQueue = $s.LogQueue
        $script:Ctx.ProgressState = $s
        $g = $script:Gui
        $g['PbMain'].Value = 0
        $g['PbMain'].IsIndeterminate = $true
        $g['TxtPhase'].Text = 'Starting...'
        $g['TxtPct'].Text = ''
        $g['BtnCancel'].IsEnabled = $true
        Add-UiLog ('----------------------------------------')
        Add-UiLog ('Requested: ' + (Get-OperationLabel $Mode $Fps))
        $script:ConvertPanelOpen = $false
        $script:FpsPanelOpen = $false; $script:CustomPanelOpen = $false
        Set-WindowState 'running'
        try {
            $rs = [runspacefactory]::CreateRunspace()
            $rs.Open()
            $ps = [powershell]::Create()
            $ps.Runspace = $rs
            [void]$ps.AddScript($EngineCode)
            [void]$ps.AddScript($JobRunnerText)
            [void]$ps.AddArgument($script:Ctx)
            [void]$ps.AddArgument($s)
            [void]$ps.AddArgument($Mode)
            [void]$ps.AddArgument($Fps)
            [void]$ps.AddArgument($ConvertSettings)
            [void]$ps.AddArgument($script:QueuePaths)
            [void]$ps.AddArgument(($script:OutputPreference -eq 'source'))
            $async = $ps.BeginInvoke()
            $script:Job = @{ PS = $ps; RS = $rs; Async = $async }
            $script:JobRunning = $true
            $script:Timer.Start()
        } catch {
            $script:JobRunning = $false
            $g['TxtErrorBody'].Text = 'Could not start the background operation: ' + $_.Exception.Message
            Add-UiLog ('ERROR: ' + $_.Exception.Message)
            Set-WindowState 'error'
            try { if ($ps) { $ps.Dispose() } } catch {}
            try { if ($rs) { $rs.Dispose() } } catch {}
        }
    }

    function Reset-Input {
        # Forgets the current selection so new files can be dropped or browsed.
        $script:Ctx = $null
        $script:QueuePaths = @()
        $script:FpsPanelOpen = $false; $script:CustomPanelOpen = $false
        $script:ConvertPanelOpen = $false
        $script:Gui['ImgThumb'].Source = $null
        $script:Gui['TxtLog'].Clear()
        $script:Gui['TxtOutDir'].Text = 'Output preference: ' + $script:OutputPreference
        Set-WindowState 'empty'
    }

    function Set-InputFiles {
        param([string[]]$Paths,[int]$SelectedIndex=0)
        if (-not $Paths.Count) { return }
        $script:QueuePaths = $Paths
        $queue = $script:Gui['QueueFiles']
        $queue.ItemsSource = $Paths
        $queue.SelectedIndex = $SelectedIndex
        $script:Gui['QueueHint'].Text = $Paths.Count.ToString() + ' files. Choose one operation for the queue.'
        foreach ($path in $Paths) {
            try {
                $null = Get-Item -LiteralPath $path -ErrorAction Stop
                Set-InputFile $path
                if ($script:State -eq 'loaded') { return }
            } catch {
                $script:Gui['TxtErrorBody'].Text = $_.Exception.Message
                Set-WindowState 'error'
            }
        }
        # Back should return to an empty state when every replacement input failed.
        $script:Ctx = $null
        $script:QueuePaths = @()
    }

    function Move-QueuedInput {
        param([int]$Offset)
        $index = $script:Gui['QueueFiles'].SelectedIndex
        $next = $index + $Offset
        if ($index -lt 0 -or $next -lt 0 -or $next -ge $script:QueuePaths.Count) { return }
        $paths = @($script:QueuePaths)
        $paths[$index],$paths[$next] = $paths[$next],$paths[$index]
        Set-InputFiles $paths $next
    }

    function Set-InputFile {
        param([string]$Path)
        $script:PrevState = $script:State
        try {
            try { $dest = Resolve-OutputDirectory $Path $script:OutputPreference $script:CustomOutputDir } catch {
                $dest=$script:ToolboxDir; $script:OutputPreference='toolbox'
                [void][Windows.MessageBox]::Show($script:Window,'Saved output directory unavailable. Using the toolbox folder.','Output folder','OK','Warning')
            }
            $ctx = New-Ctx -InputPath $Path -OutputDir $dest
            $ctx.LogQueue = $null
            $ctx.ProgressState = $null
            $script:Ctx = $ctx
            $g = $script:Gui
            $g['TxtLog'].Clear()
            $g['TxtFileName'].Text = Split-Path -Leaf $ctx.InputFile
            $g['TxtFileInfo'].Text = Format-MediaSummary $ctx
            $g['ImgThumb'].Source = Get-Thumbnail $ctx
            Add-UiLog ('Loaded: ' + $ctx.InputFile)
            Add-UiLog ('Media: ' + (Format-MediaSummary $ctx))
            $g['TxtOutDir'].Text = 'Outputs go to: ' + $ctx.OutputDir
            Add-UiLog ('Output folder: ' + $ctx.OutputDir)
            $script:FpsPanelOpen = $false; $script:CustomPanelOpen = $false
            $script:ConvertPanelOpen = $false
            Set-WindowState 'loaded'
        } catch {
            $script:Gui['TxtErrorBody'].Text = $_.Exception.Message
            try { Add-UiLog ('ERROR: ' + $_.Exception.Message) } catch {}
            Set-WindowState 'error'
        }
    }

    $script:Timer = New-Object System.Windows.Threading.DispatcherTimer
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $script:Timer.add_Tick({
        try {
            Drain-WorkerLog
            Update-ProgressUi
            if (-not $script:Sync.Done) {
                # Safety net: surface a worker that stopped without completing its shared result.
                if ($script:JobRunning -and $script:Job) {
                    $st = $script:Job.PS.InvocationStateInfo.State
                    if ($st -ne 'Running' -and $st -ne 'NotStarted') {
                        $script:Sync.Error = 'Background operation stopped unexpectedly (state: ' + $st + ').'
                        $script:Sync.Done = $true
                    }
                }
                if (-not $script:Sync.Done) { return }
            }
            Drain-WorkerLog
            $script:Timer.Stop()
            $script:JobRunning = $false
            try { if ($script:Job -and $script:Job.Async) { [void]$script:Job.PS.EndInvoke($script:Job.Async) } } catch {}
            try { if ($script:Job) { $script:Job.PS.Dispose() } } catch {}
            try { if ($script:Job) { $script:Job.RS.Close() } } catch {}
            try { if ($script:Job) { $script:Job.RS.Dispose() } } catch {}
            $script:Job = $null
            if ($script:Ctx) { $script:Ctx.CurrentProc = $null }
            if ($script:CloseAfterJob) { $script:Window.Close(); return }
            if ($script:Sync.Error) {
                if ($script:Sync.Error -eq 'Canceled.') {
                    $script:Gui['BtnCancel'].IsEnabled = $false
                    Set-WindowState 'loaded'
                } else {
                    $script:Gui['TxtErrorBody'].Text = $script:Sync.Error
                    Set-WindowState 'error'
                }
            } else {
                $body = ''
                if ($script:Sync.Out) { $body = 'Saved: ' + $script:Sync.Out }
                if ($script:Sync.Second) {
                    if ($body) { $body += [Environment]::NewLine }
                    $body += 'Saved: ' + $script:Sync.Second
                }
                if ($script:Sync.Note) {
                    if ($body) { $body += [Environment]::NewLine }
                    $body += $script:Sync.Note
                }
                if (-not $body) { $body = 'Operation completed.' }
                $script:Gui['TxtResultBody'].Text = $body
                Set-WindowState 'result'
            }
        } catch {
            # Do not allow another job while a worker is still active.
            if ($script:JobRunning -and $script:Ctx -and $script:Job -and -not $script:Job.Async.IsCompleted) {
                $script:Ctx.CancelRequested = $true
                return
            }
            $script:Timer.Stop()
            $script:JobRunning = $false
            $script:Gui['TxtErrorBody'].Text = 'UI error: ' + $_.Exception.Message
            Add-UiLog ('UI ERROR: ' + $_.Exception.Message)
            Set-WindowState 'error'
        }
    })

    $window.add_DragOver({
        param($sender, $e)
        if ($script:State -ne 'empty' -and $script:State -ne 'loaded') {
            $e.Effects = [Windows.DragDropEffects]::None
            $e.Handled = $true
            return
        }
        if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) {
            $e.Effects = [Windows.DragDropEffects]::Copy
            $script:Gui['DropZone'].BorderBrush = $script:BrushHover
            $script:Gui['DropZone'].BorderThickness = '2'
        } else {
            $e.Effects = [Windows.DragDropEffects]::None
        }
        $e.Handled = $true
    })

    $window.add_DragLeave({
        $script:Gui['DropZone'].BorderBrush = $script:BrushNormal
        $script:Gui['DropZone'].BorderThickness = '1.5'
    })

    $window.add_Drop({
        param($sender, $e)
        $script:Gui['DropZone'].BorderBrush = $script:BrushNormal
        $script:Gui['DropZone'].BorderThickness = '1.5'
        $e.Handled = $true
        if ($script:State -ne 'empty' -and $script:State -ne 'loaded') { return }
        try {
            $files = $e.Data.GetData([Windows.DataFormats]::FileDrop)
            if ($files) { Set-InputFiles @($files) }
        } catch {
            $script:Gui['TxtErrorBody'].Text = $_.Exception.Message
            Set-WindowState 'error'
        }
    })

    $script:Gui['DropZone'].add_MouseLeftButtonUp({
        if ($script:State -ne 'empty' -and $script:State -ne 'loaded') { return }
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Choose media files'
        $dlg.Multiselect = $true
        $dlg.Filter = 'Video|*.mp4;*.mkv;*.avi;*.mov;*.webm;*.wmv;*.flv;*.mpeg;*.mpg;*.m4v;*.ts;*.mts;*.m2ts;*.3gp;*.3g2;*.vob;*.ogv;*.asf;*.rm;*.rmvb;*.f4v;*.mxf|Audio|*.mp3;*.wav;*.ogg;*.flac;*.aac;*.m4a;*.opus;*.wma;*.aiff;*.aif;*.ac3;*.eac3;*.mp2;*.alac;*.amr;*.caf;*.au;*.mka;*.w64;*.ape;*.wv;*.dts;*.m4b;*.tak;*.tta|Images and animations|*.jpg;*.jpeg;*.png;*.webp;*.bmp;*.tiff;*.tif;*.ico;*.tga;*.avif;*.heic;*.heif;*.jxl;*.jp2;*.j2k;*.dds;*.psd;*.exr;*.hdr;*.qoi;*.pbm;*.pgm;*.ppm;*.pcx;*.sgi;*.gif;*.apng|All files|*.*'
        $dlg.FilterIndex = 4
        if ($dlg.ShowDialog() -eq $true) { Set-InputFiles $dlg.FileNames }
    })

    $script:Gui['BtnQueueUp'].add_Click({ Move-QueuedInput -1 })
    $script:Gui['BtnQueueDown'].add_Click({ Move-QueuedInput 1 })
    $script:Gui['BtnHalf'].add_Click({ Start-JobRun 'half' 0 })
    $script:Gui['BtnLimit'].add_Click({ Start-JobRun 'limit' 0 })
    $script:Gui['BtnCustom'].add_Click({
        $script:FpsPanelOpen=$false; $script:CustomPanelOpen=$true
        $script:Gui['TxtCustomHint'].Text=''
        Set-WindowState 'loaded'
    })
    $script:Gui['BtnCustomBack'].add_Click({ $script:CustomPanelOpen=$false; Set-WindowState 'loaded' })
    $script:Gui['BtnStartCustom'].add_Click({
        try {
            $g=$script:Gui
            $script:Ctx.Settings.CustomTargetMB=Get-TargetMB $g['TxtCustomSize'].Text ([string]$g['CustomUnit'].SelectedItem.Content) $script:Ctx.ItemLength
            Start-JobRun 'custom' 0 @{ QueueTargetUnit=$unit; QueueTargetValue=$script:Gui['TxtCustomSize'].Text }
        } catch { $script:Gui['TxtCustomHint'].Text=$_.Exception.Message }
    })
    function Start-SelectedConversion {
        param($Profile,[hashtable]$Settings)
        $warning = Get-ConversionWarning $script:Ctx $Profile $Settings
        if ($null -ne $Settings -and $Profile.Id -ne 'anim_gif') {
            $job = Get-ConvertJobPlans $script:Ctx $Profile $script:Ctx.InputFile $Settings
            $warning = ((@($warning) + $job.Attempts[0].AudioNotes + $job.Notes) | Where-Object { $_ }) -join ' '
        }
        if ($warning) {
            $answer = [Windows.MessageBox]::Show($script:Window,($warning + "`n`nContinue?"),'Confirm conversion','YesNo','Warning')
            if ($answer -ne 'Yes') { return }
        }
        Start-JobRun ('convert:' + $Profile.Id) 0 $Settings
    }

    function Add-ConvertChoiceRow {
        param($Parent,[string]$Title,$Choices)
        $row = New-Object Windows.Controls.StackPanel
        $row.Orientation = 'Horizontal'
        $row.Margin = '0,3,0,3'
        $label = New-Object Windows.Controls.Label
        $label.Content = $Title
        $label.Foreground = $script:BrushHover
        $label.Width = 142
        $combo = New-Object Windows.Controls.ComboBox
        $combo.MinWidth = 200
        $combo.DisplayMemberPath = 'Label'
        $combo.ItemsSource = $Choices
        $combo.SelectedIndex = 0
        $label.Target = $combo
        [void]$row.Children.Add($label)
        [void]$row.Children.Add($combo)
        [void]$Parent.Children.Add($row)
        return $combo
    }

    function Set-ConvertQualityControl {
        param($Codec)
        $controls = $Codec.Tag
        $ctx = $script:Ctx
        if ($controls.TrackCtx) { $ctx = $controls.TrackCtx }
        $controls.Preset.Items.Clear()
        $controls.Value.Clear()
        $encoder = $Codec.SelectedItem.Encoder
        $quality = $null
        $controls.Extras.Children.Clear()
        $controls.Fidelity.Clear()
        $controls.Device = $null
        $controls.Speed = $null
        if ($controls.Stream -eq 'Video') {
            $devices = @(Get-ConvertDeviceChoices $ctx $controls.Profile $encoder)
            if ($devices.Count) { $controls.Device = Add-ConvertChoiceRow $controls.Extras 'H.264 encoder device' $devices }
        }
        if ($controls.Stream -eq 'Video' -and $controls.Profile.Group -eq 'Video' -and $encoder) {
            $speeds = @(Get-ConvertSpeedChoices $encoder)
            if ($speeds.Count) {
                $controls.Speed = Add-ConvertChoiceRow $controls.Extras 'Encoding speed' $speeds
                if ($controls.Device) {
                    $controls.Device.Tag = $controls.Speed
                    Set-Vis $controls.Speed.Parent ($controls.Device.SelectedItem.Id -eq 'cpu')
                    $controls.Device.add_SelectionChanged({
                        param($sender,$e)
                        $cpu = $sender.SelectedItem.Id -eq 'cpu'
                        if (-not $cpu) { $sender.Tag.SelectedIndex = 0 }
                        Set-Vis $sender.Tag.Parent $cpu
                    })
                }
            }
        }
        if ($encoder -and ($controls.Device -or $ctx.Capabilities.Encoders.ContainsKey($encoder))) {
            $quality = Get-ConvertQuality $encoder
            if ($controls.Stream -eq 'Audio') {
                foreach ($spec in (Get-AudioFidelityControls $ctx $controls.Profile $encoder)) {
                    $controls.Fidelity[$spec.Key] = Add-ConvertChoiceRow $controls.Extras $spec.Label $spec.Choices
                }
            }
        }
        Set-Vis $controls.QualityRow ([bool]$quality)
        if (-not $quality) { return }
        $controls.QualityLabel.Content = $quality.Label
        $controls.Value.ToolTip = 'Enter ' + $quality.Min + ' to ' + $quality.Max
        [void]$controls.Preset.Items.Add([pscustomobject]@{ Id='default'; Label='Default' })
        foreach ($preset in $quality.Presets) {
            [void]$controls.Preset.Items.Add([pscustomobject]@{ Id=$preset.Id; Label=($preset.Label + ' (' + $preset.Value + ')') })
        }
        [void]$controls.Preset.Items.Add([pscustomobject]@{ Id='custom'; Label=('Custom (' + $quality.Min + '-' + $quality.Max + ')') })
        $controls.Preset.SelectedIndex = 0
    }

    function Show-ConvertSettings {
        param($Profile)
        $g = $script:Gui
        $g['ConvertStreams'].Children.Clear()
        $g['TxtConvertHint'].Text = Get-ConversionWarning $script:Ctx $Profile
        $g['TxtConvertTitle'].Text = 'Convert to ' + $Profile.Label
        if ($Profile.Ext -eq (Get-CanonicalExtension $script:Ctx.Ext)) { $g['TxtConvertTitle'].Text += ' (same format)' }
        $panel = $g['ConvertSettingsPanel']
        $panel.Tag = @{ Profile=$Profile; Streams=@{}; TrackOptions=$null }
        $catalog = Get-ConvertTrackCatalog $script:Ctx $Profile
        Set-Vis $g['BtnConvertTracks'] ($script:QueuePaths.Count -le 1 -and (Test-TrackOptionsAvailable $script:Ctx $Profile $catalog))
        foreach ($stream in @('Video','Audio')) {
            $choices = @(Get-ConvertStreamChoices $script:Ctx $Profile $stream)
            if (-not $choices.Count) { continue }
            $codec = Add-ConvertChoiceRow $g['ConvertStreams'] ($stream + ' codec') $choices
            $codec.SelectedIndex = -1

            $qualityRow = New-Object Windows.Controls.StackPanel
            $qualityRow.Orientation = 'Horizontal'
            $qualityRow.Margin = '0,4,0,6'
            $qualityLabel = New-Object Windows.Controls.Label
            $qualityLabel.Foreground = $script:BrushHover
            $qualityLabel.Width = 142
            $preset = New-Object Windows.Controls.ComboBox
            $preset.MinWidth = 200
            $preset.DisplayMemberPath = 'Label'
            $qualityLabel.Target = $preset
            $value = New-Object Windows.Controls.TextBox
            $value.Width = 55
            $value.Margin = '8,0,0,0'
            $value.Visibility = 'Collapsed'
            [void]$qualityRow.Children.Add($qualityLabel)
            [void]$qualityRow.Children.Add($preset)
            [void]$qualityRow.Children.Add($value)
            [void]$g['ConvertStreams'].Children.Add($qualityRow)
            $extras = New-Object Windows.Controls.StackPanel
            [void]$g['ConvertStreams'].Children.Add($extras)
            $codec.Tag = @{ Preset=$preset; Value=$value; QualityRow=$qualityRow; QualityLabel=$qualityLabel
                Stream=$stream; Profile=$Profile; Extras=$extras; Fidelity=@{}; Device=$null }
            $preset.Tag = $value
            $preset.add_SelectionChanged({ param($sender,$e) Set-Vis $sender.Tag ($sender.SelectedItem.Id -eq 'custom') })
            $codec.add_SelectionChanged({ param($sender,$e) Set-ConvertQualityControl $sender })
            $panel.Tag.Streams[$stream] = $codec
            $codec.SelectedIndex = 0
        }
        Set-Vis $g['ConvertChoices'] $false
        Set-Vis $g['ConvertAdvanced'] $false
        Set-Vis $g['ConvertActions'] $true
        Set-Vis $panel $true
    }

    function Get-ConvertUiSettings {
        param($Panel)
        $settings = @{}
        foreach ($stream in $Panel.Tag.Streams.Keys) {
            $codec = $Panel.Tag.Streams[$stream]
            $quality = [string]$codec.Tag.Preset.SelectedItem.Id
            if ($quality -eq 'custom') {
                $quality = $codec.Tag.Value.Text.Trim()
                if (-not $quality) { throw ('Enter the custom value for ' + $stream.ToLowerInvariant() + '.') }
            }
            if ($quality -eq 'default') { $quality = '' }
            $selection = @{ Codec=$codec.SelectedItem.Id; Quality=$quality }
            $fidelity = @{}
            foreach ($key in $codec.Tag.Fidelity.Keys) {
                $value = $codec.Tag.Fidelity[$key].SelectedItem.Id
                if ($value) { $fidelity[$key] = $value }
            }
            if ($fidelity.Count) { $selection.Fidelity = $fidelity }
            if ($codec.Tag.Device) { $selection.Device = $codec.Tag.Device.SelectedItem.Id }
            if ($codec.Tag.Speed -and $codec.Tag.Speed.SelectedItem.Id) { $selection.Speed = $codec.Tag.Speed.SelectedItem.Id }
            $settings[$stream] = $selection
        }
        if ($Panel.Tag.TrackOptions) {
            $settings.Tracks = $Panel.Tag.TrackOptions
            if ($settings.Tracks.ContainsKey('Audio') -and -not $settings.Tracks.Audio.Count) { $settings.Remove('Audio') }
        }
        return $settings
    }

    function Show-ConvertOptions {
        $g=$script:Gui; $c=$script:Ctx
        $advanced = [bool]$g['ConvertAdvanced'].IsChecked
        $targets=@(Get-ConvertFormats $c -Advanced:$advanced)
        $g['ConvertSettingsPanel'].Tag = $null
        $g['ConvertStreams'].Children.Clear()
        Set-Vis $g['ConvertSettingsPanel'] $false
        Set-Vis $g['ConvertActions'] $false
        Set-Vis $g['ConvertAdvanced'] $true
        Set-Vis $g['ConvertChoices'] $true
        $g['ConvertChoices'].Children.Clear()
        $g['TxtConvertTitle'].Text = 'Convert ' + $c.Ext + ' to...'
        if (-not $targets.Count) {
            $hint = New-Object Windows.Controls.TextBlock
            $hint.Text = 'Turn on Advanced conversion to see available targets.'
            $hint.Foreground = $script:BrushHover
            [void]$g['ConvertChoices'].Children.Add($hint)
        }
        if ($advanced -and ($targets | Where-Object { $_.Ext -eq (Get-CanonicalExtension $c.Ext) } | Select-Object -First 1)) {
            $sameFormat = New-Object Windows.Controls.TextBlock
            $sameFormat.Text = '* Same output extension'
            $sameFormat.Foreground = $script:BrushHover
            [void]$g['ConvertChoices'].Children.Add($sameFormat)
        }
        foreach ($group in @('Video','Audio','AnimatedImage','Image')) {
            $items=@($targets | Where-Object { $_.Group -eq $group })
            if (-not $items.Count) { continue }
            $heading=New-Object Windows.Controls.TextBlock
            $heading.Text = switch ($group) { 'Video' { 'Video' }; 'Audio' { 'Audio' }; 'AnimatedImage' { 'Animated image' }; 'Image' { if ($c.MediaType -eq 'AnimatedImage') { 'Static image (first frame)' } else { 'Image' } } }
            $heading.Foreground = $script:BrushHover
            $heading.Margin='0,6,0,3'
            [void]$g['ConvertChoices'].Children.Add($heading)
            $grid=New-Object Windows.Controls.Primitives.UniformGrid
            $grid.Columns=4
            foreach ($profile in $items) {
                $button=New-Object Windows.Controls.Button
                $button.Style=$script:Window.FindResource('GreenBtn')
                $button.Content=$profile.Label
                if ($advanced -and $profile.Ext -eq (Get-CanonicalExtension $c.Ext)) {
                    $button.Content += ' *'
                    $button.ToolTip = 'Use the same output extension'
                }
                $button.Tag=$profile.Id
                $button.Margin='2,2,2,2'
                $button.FontSize=12
                $button.add_Click({
                    param($sender,$eventArgs)
                    if ($script:State -ne 'loaded' -or -not $script:ConvertPanelOpen) { return }
                    $advanced = [bool]$script:Gui['ConvertAdvanced'].IsChecked
                    $selected=Get-ConvertFormats $script:Ctx -Advanced:$advanced | Where-Object { $_.Id -eq [string]$sender.Tag } | Select-Object -First 1
                    if (-not $selected) { return }
                    if ($advanced) { Show-ConvertSettings $selected }
                    else { Start-SelectedConversion $selected }
                })
                [void]$grid.Children.Add($button)
            }
            [void]$g['ConvertChoices'].Children.Add($grid)
        }
        $script:FpsPanelOpen=$false; $script:CustomPanelOpen=$false
        $script:ConvertPanelOpen=$true
        Set-WindowState 'loaded'
    }
    $script:Gui['BtnConvert'].add_Click({
        $script:Gui['ConvertAdvanced'].IsChecked = $false
        Show-ConvertOptions
    })
    $script:Gui['ConvertAdvanced'].add_Click({ Show-ConvertOptions })
    $script:Gui['BtnConvertBack'].add_Click({
        if ($script:Gui['ConvertSettingsPanel'].Tag) { Show-ConvertOptions }
        else { $script:ConvertPanelOpen=$false; Set-WindowState 'loaded' }
    })
    function Show-ConvertPreview {
        param([string]$Preview)
        $dialog = New-Object Windows.Window
        $dialog.Title = 'FFmpeg command preview'
        $dialog.Owner = $script:Window
        $dialog.WindowStartupLocation = 'CenterOwner'
        $dialog.Width = 760
        $dialog.Height = 380
        $dialog.Background = $script:Window.Background
        $content = New-Object Windows.Controls.DockPanel
        $content.Margin = '12'
        $close = New-Object Windows.Controls.Button
        $close.Style = $script:Window.FindResource('GreenBtn')
        $close.Content = 'Close'
        $close.IsCancel = $true
        $close.HorizontalAlignment = 'Right'
        $close.Margin = '0,8,0,0'
        [Windows.Controls.DockPanel]::SetDock($close,'Bottom')
        [void]$content.Children.Add($close)
        $hint = New-Object Windows.Controls.TextBlock
        $hint.Text = 'Select a command line and press Ctrl+C to copy it.'
        $hint.Foreground = $script:BrushHover
        $hint.Margin = '0,0,0,8'
        [Windows.Controls.DockPanel]::SetDock($hint,'Top')
        [void]$content.Children.Add($hint)
        $commands = New-Object Windows.Controls.TextBox
        $commands.Text = $Preview
        $commands.IsReadOnly = $true
        $commands.TextWrapping = 'Wrap'
        $commands.VerticalScrollBarVisibility = 'Auto'
        $commands.FontFamily = 'Consolas'
        [void]$content.Children.Add($commands)
        $dialog.Content = $content
        [void]$dialog.ShowDialog()
    }

    $script:Gui['BtnConvertPreview'].add_Click({
        $panel = $script:Gui['ConvertSettingsPanel']
        try {
            $settings = Get-ConvertUiSettings $panel
            $preview = Get-ConvertPreview $script:Ctx $panel.Tag.Profile $settings
            $script:Gui['TxtConvertHint'].Text = Get-ConversionWarning $script:Ctx $panel.Tag.Profile
            Show-ConvertPreview $preview
        } catch { $script:Gui['TxtConvertHint'].Text = $_.Exception.Message }
    })
    $script:Gui['BtnConvertStart'].add_Click({
        $panel = $script:Gui['ConvertSettingsPanel']
        try {
            $settings = Get-ConvertUiSettings $panel
            Start-SelectedConversion $panel.Tag.Profile $settings
        } catch { $script:Gui['TxtConvertHint'].Text = $_.Exception.Message }
    })
    function New-ToolDialog {
        param([string]$Title)
        $window = New-Object Windows.Window
        $window.Title = $Title
        $window.Owner = $script:Window
        $window.WindowStartupLocation = 'CenterOwner'
        $window.Background = $script:Window.Background
        $window.Width = 520
        $window.SizeToContent = 'Height'
        $window.MaxHeight = 600
        $window.ShowInTaskbar = $false
        $body = New-Object Windows.Controls.StackPanel
        $body.Margin = '14'
        $scroll = New-Object Windows.Controls.ScrollViewer
        $scroll.VerticalScrollBarVisibility = 'Auto'
        $scroll.Content = $body
        $window.Content = $scroll
        return @{ Window=$window; Body=$body }
    }

    function Add-ToolDialogButtons {
        param($Dialog,[string]$Action)
        $row = New-Object Windows.Controls.StackPanel
        $row.Orientation = 'Horizontal'
        $row.HorizontalAlignment = 'Right'
        $row.Margin = '0,10,0,0'
        $start = New-Object Windows.Controls.Button
        $start.Style = $script:Window.FindResource('GreenBtn')
        $start.Content = $Action
        $start.IsDefault = $true
        $start.Margin = '0,0,6,0'
        $start.Tag = $Dialog.Window
        $start.add_Click({ param($sender,$e) $sender.Tag.DialogResult = $true })
        $cancel = New-Object Windows.Controls.Button
        $cancel.Style = $start.Style
        $cancel.Content = 'Cancel'
        $cancel.IsCancel = $true
        [void]$row.Children.Add($start)
        [void]$row.Children.Add($cancel)
        [void]$Dialog.Body.Children.Add($row)
        return $start
    }

    function Add-ToolTextField {
        param($Parent,[string]$Title,[string]$Value)
        $label = New-Object Windows.Controls.Label
        $label.Foreground = $script:BrushHover
        $label.Content = $Title
        $box = New-Object Windows.Controls.TextBox
        $box.Text = $Value
        $label.Target = $box
        [void]$Parent.Children.Add($label)
        [void]$Parent.Children.Add($box)
        return $box
    }

    function Set-ToolFields {
        param($Selector)
        $panel = $Selector.Tag.Panel
        $panel.Children.Clear()
        $Selector.Tag.Fields.Clear()
        foreach ($field in $Selector.SelectedItem.Fields) {
            if ($field.Choices.Count) {
                $choices = @($field.Choices | ForEach-Object { [pscustomobject]@{ Label=$_ } })
                $box = Add-ConvertChoiceRow $panel $field.Label $choices
                $Selector.Tag.Fields[$field.Key] = @{ Box=$box; IsChoice=$true }
            } else {
                $box = Add-ToolTextField $panel $field.Label $field.Default
                $Selector.Tag.Fields[$field.Key] = @{ Box=$box; IsChoice=$false }
            }
        }
    }

    function Show-MediaTools {
        $tools = @(Get-MediaTools $script:Ctx $script:QueuePaths.Count)
        if (-not $tools.Count) { return }
        $dialog = New-ToolDialog 'Editing and assembly'
        $selector = Add-ConvertChoiceRow $dialog.Body 'Operation' $tools
        $fields = New-Object Windows.Controls.StackPanel
        [void]$dialog.Body.Children.Add($fields)
        $selector.Tag = @{ Panel=$fields; Fields=@{} }
        $selector.add_SelectionChanged({ param($sender,$e) Set-ToolFields $sender })
        Set-ToolFields $selector
        $null = Add-ToolDialogButtons $dialog 'Continue'
        if ($dialog.Window.ShowDialog() -ne $true) { return }
        try {
            $tool = $selector.SelectedItem.Id
            $options = @{}
            foreach ($key in $selector.Tag.Fields.Keys) {
                $record = $selector.Tag.Fields[$key]
                if ($record.IsChoice) { $options[$key] = $record.Box.SelectedItem.Label }
                else { $options[$key] = $record.Box.Text }
            }
            if ($tool -notin @('join','sequence')) {
                $plan = Get-EditPlan $script:Ctx $tool $options
                if ($plan.Warning -and [Windows.MessageBox]::Show($script:Window,$plan.Warning,'Confirm edit','YesNo','Warning') -ne 'Yes') { return }
            }
            Start-JobRun ('edit:' + $tool) 0 $options
        } catch { [void][Windows.MessageBox]::Show($script:Window,$_.Exception.Message,'Editing and assembly','OK','Warning') }
    }

    function Add-TrackCheck {
        param($Parent,[string]$Label,$Id,[bool]$Checked)
        $check = New-Object Windows.Controls.CheckBox
        $check.Content = $Label
        $check.Tag = $Id
        $check.IsChecked = $Checked
        $check.Foreground = $script:BrushHover
        $check.Margin = '4,4,0,4'
        [void]$Parent.Children.Add($check)
        return $check
    }

    function Show-ConversionTracks {
        $panel = $script:Gui['ConvertSettingsPanel']
        $ctx = $script:Ctx
        $profile = $panel.Tag.Profile
        $catalog = Get-ConvertTrackCatalog $ctx $profile
        $previous = $panel.Tag.TrackOptions
        $dialog = New-ToolDialog 'Tracks, chapters and tags'
        $primary = $null; $clear = $null; $chapters = $null
        $extraAudio = @(); $subs = @(); $attachments = @(); $tags = @{}
        if ($catalog.Audio.Count) {
            $primary = Add-ConvertChoiceRow $dialog.Body 'Primary audio' @(Get-PrimaryTrackChoices $catalog $profile)
            if ($previous -and $previous.ContainsKey('Audio')) {
                $id = -1
                if ($previous.Audio.Count) { $id = $previous.Audio[0] }
                $primary.SelectedItem = $primary.Items | Where-Object Id -eq $id | Select-Object -First 1
            }
            if ($catalog.Multi -and $catalog.Audio.Count -gt 1) {
                foreach ($track in ($catalog.Audio | Where-Object { $_.codec_name -in $profile.CopyA })) {
                    $extraAudio += Add-TrackCheck $dialog.Body ('Copy additional audio / ' + (Format-TrackLabel $track)) $track.index ($track.index -in @($previous.Audio | Select-Object -Skip 1))
                }
            }
        }
        foreach ($entry in $catalog.Subtitles) {
            $label = 'Subtitle / ' + (Format-TrackLabel $entry.Stream)
            if ($entry.Encoder -ne 'copy') { $label += ' / convert to mov_text' }
            $checked = $entry.Encoder -eq 'copy'
            if ($previous) { $checked = $entry.Stream.index -in $previous.Subtitles }
            $subs += Add-TrackCheck $dialog.Body $label $entry.Stream.index $checked
        }
        foreach ($track in $catalog.Attachments) {
            $attachments += Add-TrackCheck $dialog.Body ('Attachment / ' + (Format-TrackLabel $track)) $track.index (-not $previous -or $track.index -in $previous.Attachments)
        }
        if ($ctx.Chapters.Count) {
            $chapters = Add-TrackCheck $dialog.Body 'Keep chapters' 0 ($catalog.Chapters -and (-not $previous -or $previous.Chapters))
            $chapters.IsEnabled = $catalog.Chapters
        }
        if ($catalog.Tags) {
            $clear = Add-TrackCheck $dialog.Body 'Clear source tags' 0 ($previous.Metadata -eq 'strip')
            foreach ($tag in @('Title','Artist','Album','Comment')) {
                $value = ''
                if ($previous -and $previous.Tags) { $value = $previous.Tags[$tag] }
                $tags[$tag] = Add-ToolTextField $dialog.Body ($tag + ' (blank keeps source value)') $value
                $tags[$tag].MaxLength = 1024
            }
        }
        $null = Add-ToolDialogButtons $dialog 'Apply'
        if ($dialog.Window.ShowDialog() -ne $true) { return }
        $opts = @{
            Subtitles=@($subs | Where-Object IsChecked | ForEach-Object Tag)
            Attachments=@($attachments | Where-Object IsChecked | ForEach-Object Tag)
            Tags=@{}
        }
        if ($primary) {
            $opts.Audio = @()
            if ($primary.SelectedItem.Id -ge 0) {
                $opts.Audio += $primary.SelectedItem.Id
                $opts.Audio += @($extraAudio | Where-Object { $_.IsChecked -and $_.Tag -ne $primary.SelectedItem.Id } | ForEach-Object Tag)
            }
        }
        if ($chapters) { $opts.Chapters = [bool]$chapters.IsChecked }
        if ($clear -and $clear.IsChecked) { $opts.Metadata = 'strip' }
        foreach ($key in $tags.Keys) { if ($tags[$key].Text) { $opts.Tags[$key] = $tags[$key].Text } }
        $map = Get-ConvertTrackMap $ctx $profile $opts
        $panel.Tag.TrackOptions = $opts
        if ($primary -and $panel.Tag.Streams.Audio) {
            $codec = $panel.Tag.Streams.Audio
            $codec.Tag.TrackCtx = $map.Ctx
            $codec.ItemsSource = @(Get-ConvertStreamChoices $map.Ctx $profile 'Audio')
            $codec.SelectedIndex = -1
            if ($map.Ctx.Audio.Count) { $codec.SelectedIndex = 0 }
            Set-Vis $codec.Parent ($map.Ctx.Audio.Count -gt 0)
            Set-ConvertQualityControl $codec
        }
        $script:Gui['TxtConvertHint'].Text = $map.Notes -join ' '
    }

    $script:Gui['BtnConvertTracks'].add_Click({
        try { Show-ConversionTracks }
        catch { $script:Gui['TxtConvertHint'].Text = $_.Exception.Message }
    })
    $script:Gui['BtnTools'].add_Click({ Show-MediaTools })
    function Show-SplitOptions {
        try {
            $choices = @(Get-SplitAudioChoicesForSelection $script:Ctx $script:QueuePaths)
            if (-not $choices.Count) {
                Start-JobRun 'split' 0
                return
            }
            $dialog = New-ToolDialog 'Split audio / video'
            $format = Add-ConvertChoiceRow $dialog.Body 'Audio output format' $choices
            $null = Add-ToolDialogButtons $dialog 'Split'
            if ($dialog.Window.ShowDialog() -eq $true) {
                Start-JobRun 'split' 0 @{ SplitAudioExtension=$format.SelectedItem.Id }
            }
        } catch {
            [void][Windows.MessageBox]::Show($script:Window,$_.Exception.Message,'Split audio / video','OK','Warning')
        }
    }

    $script:Gui['BtnSplit'].add_Click({ Show-SplitOptions })

    $script:Gui['BtnFrames'].add_Click({
        $script:CustomPanelOpen = $false
        $script:FpsPanelOpen = $true
        $script:Gui['TxtFpsHint'].Text = ''
        Set-WindowState 'loaded'
    })

    $script:Gui['BtnStartFrames'].add_Click({
        $fps = 0.0
        $raw = $script:Gui['TxtFps'].Text.Trim()
        if ((-not [double]::TryParse($raw, [ref]$fps)) -or [double]::IsNaN($fps) -or $fps -lt 0.1 -or $fps -gt 120) {
            $script:Gui['TxtFpsHint'].Text = 'Enter a number from 0.1 to 120'
            return
        }
        $script:Gui['TxtFpsHint'].Text = ''
        Start-JobRun 'frames' $fps
    })

    $script:Gui['BtnCancel'].add_Click({
        if ($script:Ctx) { $script:Ctx.CancelRequested = $true }
        $script:Gui['TxtPhase'].Text = 'Canceling...'
        Add-UiLog 'Cancel requested by user.'
        $script:Gui['BtnCancel'].IsEnabled = $false
    })

    $script:Gui['BtnAgain'].add_Click({
        $script:FpsPanelOpen = $false; $script:CustomPanelOpen = $false
        $script:ConvertPanelOpen = $false
        Set-WindowState 'loaded'
    })
    $script:Gui['BtnNewInput'].add_Click({ Reset-Input })
    $script:Gui['BtnBack'].add_Click({
        $script:FpsPanelOpen = $false; $script:CustomPanelOpen = $false
        $script:ConvertPanelOpen = $false
        if ($script:Ctx) { Set-WindowState 'loaded' } else { Set-WindowState 'empty' }
    })
    $script:Gui['BtnNewInput2'].add_Click({ Reset-Input })

    $window.add_Closing({
        param($sender,$e)
        if ($script:JobRunning -and $script:Ctx) {
            $e.Cancel = $true
            $script:CloseAfterJob = $true
            $script:Ctx.CancelRequested = $true
            $script:Gui['TxtPhase'].Text = 'Canceling before closing...'
            $script:Gui['BtnCancel'].IsEnabled = $false
        }
    })

    function Set-OutputPreference {
        param([string]$Mode,[string]$CustomPath)
        try {
            $dest = $null
            if ($script:Ctx -or $Mode -ne 'source') {
                $inputPath = ''; if ($script:Ctx) { $inputPath=$script:Ctx.InputFile }
                $dest = Resolve-OutputDirectory $inputPath $Mode $CustomPath
                Test-OutputDirectory $dest
            }
            $script:OutputPreference=$Mode; $script:CustomOutputDir=$CustomPath
            if ($script:Ctx) { $script:Ctx.OutputDir=$dest }
            if ($dest) { $script:Gui['TxtOutDir'].Text='Outputs go to: ' + $dest }
            else { $script:Gui['TxtOutDir'].Text='Outputs go to: source folder' }
            try { Save-OutputPreference } catch { [void][Windows.MessageBox]::Show($script:Window,'Output folder changed for this session, but the preference could not be saved.','Settings','OK','Warning') }
        } catch { [void][Windows.MessageBox]::Show($script:Window,$_.Exception.Message,'Invalid output folder','OK','Warning') }
    }
    $script:Gui['BtnOutToolbox'].add_Click({ Set-OutputPreference 'toolbox' '' })
    $script:Gui['BtnOutSource'].add_Click({ Set-OutputPreference 'source' '' })
    $script:Gui['BtnOutCustom'].add_Click({
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $dlg=New-Object System.Windows.Forms.FolderBrowserDialog
            try {
                $dlg.Description='Choose a folder for generated media'
                if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Set-OutputPreference 'custom' $dlg.SelectedPath }
            } finally { $dlg.Dispose() }
        } catch { [void][Windows.MessageBox]::Show($script:Window,$_.Exception.Message,'Output folder','OK','Warning') }
    })
    $script:Gui['TxtOutDir'].Text = 'Output preference: ' + $script:OutputPreference
    $script:Gui['TxtCredit'].Text = $UiSettings.Credit
    $script:Gui['ImgThumb'].MaxHeight = $UiSettings.ThumbMaxHeight
    Set-WindowState 'empty'

    if ($script:LaunchInputs.Count) { Set-InputFiles $script:LaunchInputs }

    if ($UiSettings.HideConsole) { Set-ConsoleVisible $false }
    [void]$window.ShowDialog()
    exit 0

} catch {
    # GUI could not start on this machine - fall back to console mode.
    Set-ConsoleVisible $true
    $env:MEDIATOOLBOX_HEADLESS = '1'
    Write-Host ('GUI failed to start: ' + $_.Exception.Message)
    Invoke-Headless
    Read-Host 'Press Enter to close'
}
} else {
    Invoke-Headless
    Read-Host 'Press Enter to close'
}
