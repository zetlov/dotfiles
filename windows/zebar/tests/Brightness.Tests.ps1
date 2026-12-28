Describe "Surface brightness" {
  BeforeAll {
    $publicRoot = Join-Path $PSScriptRoot "..\public"
    . (Join-Path $publicRoot "Watch-Brightness.ps1") -Library
    # Shadow both Windows commands before any setter test can run.
    function Get-CimInstance {
      param($ClassName, $Namespace, $OperationTimeoutSec)
      if ($Namespace -ne "root\wmi") { throw "Unexpected namespace" }
      switch ($ClassName) {
        "WmiMonitorConnectionParams" { $script:connections }
        "WmiMonitorBrightness" { $script:panel }
        "WmiMonitorBrightnessMethods" { $script:methods }
        default { throw "Unexpected WMI class" }
      }
    }
    function Invoke-CimMethod {
      param($InputObject, $MethodName, $Arguments, $OperationTimeoutSec)
      if ($InputObject.InstanceName -ne "internal" -or $MethodName -ne "WmiSetBrightness") {
        throw "Unexpected write"
      }
      $script:requested = $Arguments.Brightness
      [pscustomobject]@{ ReturnValue = $script:code }
    }
  }

  BeforeEach {
    $script:connections = @(
      [pscustomobject]@{ InstanceName = "internal"; Active = $true; VideoOutputTechnology = 11 }
      [pscustomobject]@{ InstanceName = "HDMI"; Active = $true; VideoOutputTechnology = 5 }
    )
    $script:panel = [pscustomobject]@{
      InstanceName = "internal"; Active = $true; CurrentBrightness = 0; Level = @(0, 50, 100)
    }
    $script:methods = [pscustomobject]@{ InstanceName = "internal"; Active = $true }
    $script:requested = $null
    $script:code = 0
  }

  It "reads zero brightness on the internal monitor" {
    (Get-SurfaceBrightnessTarget).Current | Should -Be 0
  }

  It "rejects mismatched methods and inactive panels" {
    $script:methods.InstanceName = "HDMI"
    Get-SurfaceBrightnessTarget | Should -BeNullOrEmpty
    $script:methods.InstanceName = "internal"
    $script:panel.Active = $false
    Get-SurfaceBrightnessTarget | Should -BeNullOrEmpty
  }

  It "selects the nearest supported brightness" {
    . (Join-Path $publicRoot "Set-Brightness.ps1") -Level 46
    $script:requested | Should -Be 50
  }

  It "rejects multiple active internal displays and external-only devices" {
    $script:connections[1].VideoOutputTechnology = 17
    { . (Join-Path $publicRoot "Set-Brightness.ps1") -Level 70 } | Should -Throw
    $script:connections[1].VideoOutputTechnology = 5
    $script:connections[0].VideoOutputTechnology = 10
    { . (Join-Path $publicRoot "Set-Brightness.ps1") -Level 70 } | Should -Throw
    $script:requested | Should -BeNullOrEmpty
  }

  It "fails on invalid requests and rejected method calls" {
    { . (Join-Path $publicRoot "Set-Brightness.ps1") -Level 101 } | Should -Throw
    $script:requested | Should -BeNullOrEmpty
    $script:code = 1
    { . (Join-Path $publicRoot "Set-Brightness.ps1") -Level 50 } | Should -Throw
  }
}
