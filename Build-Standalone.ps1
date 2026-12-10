param([string]$Source = (Join-Path $PSScriptRoot 'mediatoolbox.ps1'),
      [string]$Destination = (Join-Path $PSScriptRoot 'mediatoolbox.bat'))
$ErrorActionPreference = 'Stop'
# The source is authoritative. Normalize line endings for deterministic builds.
$sourceText = [IO.File]::ReadAllText($Source).Replace("`r`n","`n").Replace("`r","`n")
$tokens=$null; $errors=$null
$null=[System.Management.Automation.Language.Parser]::ParseInput($sourceText,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors -join "`n") }
foreach ($name in @('EngineCode','JobRunnerText')) {
    $m=[regex]::Match($sourceText, ('(?ms)^\$'+$name+' = @''\n(.*?)\n''@'))
    if (-not $m.Success) { throw "Missing embedded script: $name" }
    $null=[System.Management.Automation.Language.Parser]::ParseInput($m.Groups[1].Value,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw ($errors -join "`n") }
}
$launcher = @'
@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Media Toolbox v1.0
set "SELF=%~f0"
set "BAT_DIR=%~dp0"
set "INPUT=%~1"
set "MEDIATOOLBOX_INPUT_COUNT=0"
:mediatoolbox_collect
if "%~1"=="" goto mediatoolbox_launch
set /a MEDIATOOLBOX_INPUT_COUNT+=1 >nul
set "MEDIATOOLBOX_INPUT_%MEDIATOOLBOX_INPUT_COUNT%=%~1"
shift /1
goto mediatoolbox_collect
:mediatoolbox_launch
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -Command "$lines = [IO.File]::ReadAllLines($env:SELF); $i = [Array]::IndexOf($lines,'@rem MEDIATOOLBOX_PAYLOAD'); if ($i -lt 0) { throw 'Missing standalone payload.' }; $c = $lines[($i+1)..($lines.Length-1)] -join ''; $code = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($c)); . ([scriptblock]::Create($code))"
set "MEDIATOOLBOX_EXIT=%ERRORLEVEL%"
if not "%MEDIATOOLBOX_EXIT%"=="0" pause
exit /b %MEDIATOOLBOX_EXIT%
@rem MEDIATOOLBOX_PAYLOAD
'@
$payload=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($sourceText))
$chunks=for ($i=0; $i -lt $payload.Length; $i+=240) { $payload.Substring($i,[Math]::Min(240,$payload.Length-$i)) }
$batch=$launcher.Replace("`r`n","`n").Replace("`n","`r`n") + "`r`n" + ($chunks -join "`r`n") + "`r`n"
[IO.File]::WriteAllText($Destination,$batch,[Text.Encoding]::ASCII)
$lines=[IO.File]::ReadAllLines($Destination)
$idx=[Array]::IndexOf($lines,'@rem MEDIATOOLBOX_PAYLOAD')
$decoded=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String(($lines[($idx+1)..($lines.Length-1)] -join '')))
if ($decoded -cne $sourceText) { throw 'Standalone payload verification failed.' }
Write-Host "Built and verified: $Destination"
