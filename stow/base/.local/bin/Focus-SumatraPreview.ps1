param(
  [Parameter(Mandatory = $true)]
  [string]$PdfPath
)

$ErrorActionPreference = 'Stop'
$glaze = Get-Command glazewm.exe -ErrorAction SilentlyContinue
if ($null -eq $glaze -or
    $null -eq (Get-Process glazewm -ErrorAction SilentlyContinue)) {
  return
}

Set-Location $env:SystemRoot
$expectedTitle = [System.IO.Path]::GetFileName($PdfPath) + ' - SumatraPDF'
$target = $null
for ($attempt = 0; $attempt -lt 20; $attempt++) {
  $response = (& $glaze.Source query windows 2>&1 | Out-String).Trim()
  if ($LASTEXITCODE -ne 0) {
    throw "Unable to query GlazeWM windows: $response"
  }
  $target = @(
    ($response | ConvertFrom-Json).data.windows |
      Where-Object {
        $_.processName -eq 'SumatraPDF' -and $_.title -eq $expectedTitle
      }
  ) | Select-Object -First 1
  if ($null -ne $target) { break }
  Start-Sleep -Milliseconds 100
}
if ($null -eq $target) {
  throw "SumatraPDF window was not found for $expectedTitle"
}

$response = (& $glaze.Source command focus --container-id $target.id 2>&1 |
  Out-String).Trim()
if ($LASTEXITCODE -ne 0) {
  throw "Unable to focus SumatraPDF window: $response"
}
$result = $response | ConvertFrom-Json
if (-not $result.success) {
  throw "GlazeWM rejected SumatraPDF focus: $($result.error)"
}
