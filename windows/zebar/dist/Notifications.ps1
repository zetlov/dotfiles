param([uint32]$Dismiss)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$listener = [Windows.UI.Notifications.Management.UserNotificationListener, Windows.UI.Notifications, ContentType=WindowsRuntime]::Current
if ($listener.GetAccessStatus().ToString() -ne "Allowed") { throw "Notification access denied." }
if ($PSBoundParameters.ContainsKey("Dismiss")) {
  $listener.RemoveNotification($Dismiss)
  return
}

$kind = [Windows.UI.Notifications.NotificationKinds, Windows.UI.Notifications, ContentType=WindowsRuntime]::Toast
$null = [Windows.UI.Notifications.UserNotification, Windows.UI.Notifications, ContentType=WindowsRuntime]
$type = [System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]
$method = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq "AsTask" -and $_.IsGenericMethodDefinition -and
  $_.GetParameters().Count -eq 1 -and $_.GetGenericArguments().Count -eq 1
} | Select-Object -First 1
$task = $method.MakeGenericMethod($type).Invoke($null, @($listener.GetNotificationsAsync($kind)))
if (-not $task.Wait(25000)) { throw "Notification query timed out." }

function Limit-Text([string]$Value, [int]$Length) {
  if ($Value.Length -le $Length) { return $Value }
  return $Value.Substring(0, $Length - 1) + [char]0x2026
}

$rows = @(foreach ($item in ($task.GetAwaiter().GetResult() | Sort-Object CreationTime -Descending | Select-Object -First 200)) {
  $app = $item.AppInfo.DisplayInfo.DisplayName
  $binding = $item.Notification.Visual.GetBinding("ToastGeneric")
  $lines = @()
  if ($binding) {
    $lines = @($binding.GetTextElements() | ForEach-Object { $_.Text } | Where-Object { $_ })
  }
  [pscustomobject]@{
    id = $item.Id
    time = $item.CreationTime.ToUnixTimeMilliseconds()
    app = if ($app) { Limit-Text $app 100 } else { "Windows" }
    title = if ($lines.Count) { Limit-Text $lines[0] 240 } else { "Notification" }
    body = Limit-Text (($lines | Select-Object -Skip 1) -join [Environment]::NewLine) 1500
  }
})
ConvertTo-Json -InputObject $rows -Compress
