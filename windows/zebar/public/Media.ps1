[CmdletBinding(DefaultParameterSetName = "Read")]
param(
  [Parameter(Mandatory = $true, ParameterSetName = "Seek")]
  [ValidateRange(0, 10000)][int]$SeekBasisPoints,

  [Parameter(Mandatory = $true, ParameterSetName = "Seek")]
  [ValidatePattern('^[a-f0-9]{64}$')][string]$Track
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq "AsTask" -and $_.IsGenericMethodDefinition -and
  $_.GetParameters().Count -eq 1 -and $_.GetGenericArguments().Count -eq 1
} | Select-Object -First 1

function Wait-MediaOperation {
  param($Operation, [Type]$ResultType)
  $task = $asTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
  if (-not $task.Wait(4000)) { throw "Media operation timed out." }
  return $task.GetAwaiter().GetResult()
}

function Get-Cover {
  param($Thumbnail)
  if (!$Thumbnail) { return }
  $streamType = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType=WindowsRuntime]
  $source = Wait-MediaOperation $Thumbnail.OpenReadAsync() $streamType
  $null = [Windows.Storage.Streams.IRandomAccessStream, Windows.Storage.Streams, ContentType=WindowsRuntime]
  $reader = [IO.WindowsRuntimeStreamExtensions].GetMethod("AsStream", [Type[]]@([Windows.Storage.Streams.IRandomAccessStream])).Invoke($null, @($source))
  try {
    # Never copy a URL or HTML into the panel. Only small raster images are accepted.
    if ($reader.Length -lt 8 -or $reader.Length -gt 1572864) { return }
    $bytes = [byte[]]::new([int]$reader.Length)
    $offset = 0
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($offset -lt $bytes.Length) {
      $read = $reader.ReadAsync($bytes, $offset, $bytes.Length - $offset)
      if (!$read.Wait(3000) -or $read.Result -le 0 -or $timer.ElapsedMilliseconds -gt 4000) { return }
      $offset += $read.Result
    }
    $mime = switch ([BitConverter]::ToString($bytes, 0, 8)) {
      "89-50-4E-47-0D-0A-1A-0A" { "png" }
      { $_ -like "FF-D8-FF-*" } { "jpeg" }
      default { return }
    }
    if ($mime) { return "data:image/$mime;base64," + [Convert]::ToBase64String($bytes) }
  } finally { $reader.Dispose() }
}

$managerType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType=WindowsRuntime]
$propertiesType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType=WindowsRuntime]
$manager = Wait-MediaOperation $managerType::RequestAsync() $managerType
$session = $manager.GetCurrentSession()
if (!$session) { throw "No current media session." }
$info = Wait-MediaOperation $session.TryGetMediaPropertiesAsync() $propertiesType
$timeline = $session.GetTimelineProperties()
$start = $timeline.StartTime.Ticks
$end = $timeline.EndTime.Ticks
$canSeek = $session.GetPlaybackInfo().Controls.IsPlaybackPositionEnabled -and $start -ge 0 -and $end -gt $start
# Do not seek a replacement track if the player changed during a drag.
$key = @($session.SourceAppUserModelId, $info.Title, $info.Artist, $info.AlbumTitle, $info.TrackNumber, $start, $end) -join [char]0
$hash = [Security.Cryptography.SHA256]::Create()
try {
  $bytes = $hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($key))
  $id = [BitConverter]::ToString($bytes).Replace("-", "").ToLowerInvariant()
} finally { $hash.Dispose() }

if ($PSCmdlet.ParameterSetName -eq "Seek") {
  if (!$canSeek -or $Track -cne $id) { throw "Track changed or does not support seeking." }
  $ticks = $start + [long](($end - $start) * ($SeekBasisPoints / 10000.0))
  if (!(Wait-MediaOperation $session.TryChangePlaybackPositionAsync($ticks) ([bool]))) {
    throw "The player rejected seeking."
  }
  return
}

try {
  $image = Get-Cover $info.Thumbnail
} catch {
  # Missing artwork should leave a controllable session usable.
  $image = $null
}
[pscustomobject]@{
  sessionId = [string]$session.SourceAppUserModelId
  title = [string]$info.Title
  artist = [string]$info.Artist
  track = $id
  seek = [bool]$canSeek
  image = $image
} | ConvertTo-Json -Compress
