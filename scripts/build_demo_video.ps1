$ErrorActionPreference = "Stop"

$InputVideo = "C:\Users\se7en_au\Videos\workflow.mp4"
$AudioDir   = if (Test-Path "Z:\showroom\scripts\audio") { "Z:\showroom\scripts\audio" } else { "C:\Users\se7en_au\Videos\audio" }
$WorkDir    = Join-Path $env:TEMP "showroom_video_build"
$OutDir     = "Z:\showroom\scripts\output"
$OutTrimmed = Join-Path $OutDir "workflow_trimmed.mp4"
$OutFinal   = Join-Path $OutDir "workflow_final.mp4"

if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
    Write-Host "ffmpeg is not installed or not in PATH." -ForegroundColor Red
    Write-Host "Install it with: winget install Gyan.FFmpeg" -ForegroundColor Yellow
    Write-Host "Then restart PowerShell and run this script again." -ForegroundColor Yellow
    exit 1
}

if (-not (Test-Path $InputVideo)) {
    Write-Host "Input video not found: $InputVideo" -ForegroundColor Red
    exit 1
}

New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

# Exact cut list mapped to the 6 narration clips
$Segments = @(
    @{ Name = "seg1"; Audio = "clip1.mp3"; Ranges = @(, @("00:00:08", "00:00:22")) },
    @{ Name = "seg2"; Audio = "clip2.mp3"; Ranges = @(@("00:01:13", "00:01:20"), @("00:01:24", "00:01:34")) },
    @{ Name = "seg3"; Audio = "clip3.mp3"; Ranges = @(@("00:01:53", "00:02:02"), @("00:02:07", "00:02:10"), @("00:02:11", "00:02:19")) },
    @{ Name = "seg4"; Audio = "clip4.mp3"; Ranges = @(@("00:02:39", "00:02:44"), @("00:02:52", "00:03:02")) },
    @{ Name = "seg5"; Audio = "clip5.mp3"; Ranges = @(@("00:03:35", "00:03:40"), @("00:03:48", "00:03:54"), @("00:04:09", "00:04:13"), @("00:04:19", "00:04:27")) },
    @{ Name = "seg6"; Audio = "clip6.mp3"; Ranges = @(@("00:04:36", "00:04:47"), @("00:05:02", "00:05:15")) }
)

function Invoke-FFmpeg {
    param([string[]]$Arguments)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & ffmpeg -hide_banner -loglevel error @Arguments
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($code -ne 0) {
        throw "ffmpeg failed with exit code $code"
    }
}

$SegmentFiles = @()
$HasAllAudio = $true

foreach ($seg in $Segments) {
    $subFiles = @()
    $idx = 0
    foreach ($r in $seg.Ranges) {
        $idx++
        $subOut = Join-Path $WorkDir "$($seg.Name)_part$idx.mp4"
        Invoke-FFmpeg @("-y", "-ss", $r[0], "-to", $r[1], "-i", $InputVideo, "-an", "-c:v", "libx264", "-preset", "fast", "-crf", "18", "-pix_fmt", "yuv420p", $subOut)
        $subFiles += $subOut
    }

    $segVideo = Join-Path $WorkDir "$($seg.Name)_video.mp4"
    if ($subFiles.Count -eq 1) {
        Copy-Item $subFiles[0] $segVideo -Force
    } else {
        $listFile = Join-Path $WorkDir "$($seg.Name)_list.txt"
        $subFiles | ForEach-Object { "file '$($_ -replace '\\','/')'" } | Set-Content $listFile -Encoding ASCII
        Invoke-FFmpeg @("-y", "-f", "concat", "-safe", "0", "-i", $listFile, "-c", "copy", $segVideo)
    }

    $audioPath = Join-Path $AudioDir $seg.Audio
    if (Test-Path $audioPath) {
        $segMuxed = Join-Path $WorkDir "$($seg.Name)_final.mp4"
        $vDur = [double](& ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $segVideo)
        $aDur = [double](& ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $audioPath)
        $targetDur = [Math]::Max($vDur, $aDur)
        if ($aDur -gt $vDur) {
            $padSec = [Math]::Round($aDur - $vDur + 0.25, 3)
            $targetDur = [Math]::Round($vDur + $padSec, 3)
            Invoke-FFmpeg @("-y", "-i", $segVideo, "-i", $audioPath, "-filter_complex", "[0:v]tpad=stop_mode=clone:stop_duration=$padSec[v];[1:a]apad=whole_dur=$targetDur[a]", "-map", "[v]", "-map", "[a]", "-c:v", "libx264", "-preset", "fast", "-crf", "18", "-c:a", "aac", "-b:a", "192k", "-t", "$targetDur", $segMuxed)
        } else {
            Invoke-FFmpeg @("-y", "-i", $segVideo, "-i", $audioPath, "-filter_complex", "[1:a]apad=whole_dur=$vDur[a]", "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-t", "$vDur", $segMuxed)
        }
        $SegmentFiles += $segMuxed
    } else {
        $HasAllAudio = $false
        $SegmentFiles += $segVideo
    }
}

$FinalList = Join-Path $WorkDir "final_list.txt"
$SegmentFiles | ForEach-Object { "file '$($_ -replace '\\','/')'" } | Set-Content $FinalList -Encoding ASCII

if ($HasAllAudio) {
    $tmpOut = Join-Path $WorkDir "workflow_final.mp4"
    Invoke-FFmpeg @("-y", "-f", "concat", "-safe", "0", "-i", $FinalList, "-c", "copy", $tmpOut)
    Copy-Item $tmpOut $OutFinal -Force
    Write-Host "Done! Narrated video saved to: $OutFinal" -ForegroundColor Green
} else {
    $tmpOut = Join-Path $WorkDir "workflow_trimmed.mp4"
    Invoke-FFmpeg @("-y", "-f", "concat", "-safe", "0", "-i", $FinalList, "-c", "copy", $tmpOut)
    Copy-Item $tmpOut $OutTrimmed -Force
    Write-Host "Done! Trimmed silent video saved to: $OutTrimmed" -ForegroundColor Green
    Write-Host "To add narration, put clip1.mp3 .. clip6.mp3 in $AudioDir and re-run this script." -ForegroundColor Yellow
}
