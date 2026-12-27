#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
Import-Module (Join-Path $PSScriptRoot "GlazeWMStartupConfig.psm1") -Force
. (Join-Path $PSScriptRoot "GlazeWMStartupAppPicker.ps1")

$noPlacement = "(No placement)"

function New-StartupGrid {
  param([string[]]$Workspaces, [switch]$Auxiliary)

  $grid = New-Object Windows.Forms.DataGridView
  $grid.Dock = "Fill"
  $grid.AutoSizeColumnsMode = "Fill"
  $grid.AllowUserToAddRows = $false
  $grid.AllowUserToDeleteRows = $false
  $grid.AllowUserToResizeRows = $false
  $grid.RowHeadersVisible = $false
  $grid.MultiSelect = $false
  $grid.SelectionMode = "FullRowSelect"
  $grid.EditMode = "EditOnEnter"
  $grid.AccessibleName = if ($Auxiliary) { "Additional window list" } else { "Startup application list" }
  $grid.BackgroundColor = [Drawing.SystemColors]::Window
  $grid.ColumnHeadersHeightSizeMode = "AutoSize"

  $enabled = New-Object Windows.Forms.DataGridViewCheckBoxColumn
  $enabled.Name = "Enabled"
  $enabled.HeaderText = "Start"
  $enabled.AutoSizeMode = "None"
  $enabled.Width = 65

  $name = New-Object Windows.Forms.DataGridViewTextBoxColumn
  $name.Name = "Application"
  $name.HeaderText = if ($Auxiliary) { "Window" } else { "Application" }
  $name.ReadOnly = $true
  $name.FillWeight = 65

  $workspace = New-Object Windows.Forms.DataGridViewComboBoxColumn
  $workspace.Name = "Workspace"
  $workspace.HeaderText = "Workspace"
  $workspace.FillWeight = 35
  $workspace.FlatStyle = "Standard"
  $workspace.Items.AddRange([object[]]$Workspaces)
  $grid.Columns.AddRange($enabled, $name, $workspace)

  if ($Auxiliary) {
    $status = New-Object Windows.Forms.DataGridViewTextBoxColumn
    $status.Name = "Status"
    $status.HeaderText = "Status"
    $status.ReadOnly = $true
    $status.FillWeight = 35
    [void]$grid.Columns.Add($status)
  }
  foreach ($column in $grid.Columns) {
    $column.SortMode = "NotSortable"
  }
  $grid.Add_CurrentCellDirtyStateChanged({
    param($sender, $eventArgs)
    if ($sender.IsCurrentCellDirty) {
      [void]$sender.CommitEdit([Windows.Forms.DataGridViewDataErrorContexts]::Commit)
    }
  })
  return $grid
}

function Add-StartupGridEntry {
  param(
    [Windows.Forms.DataGridView]$Grid,
    [object]$Entry,
    [string]$WorkspaceProperty
  )

  $workspace = [string](Get-OptionalAppProperty $Entry $WorkspaceProperty)
  if ($Grid.Columns["Workspace"].Items -notcontains $workspace -and $workspace) {
    [void]$Grid.Columns["Workspace"].Items.Add($workspace)
  }
  $index = $Grid.Rows.Add()
  $row = $Grid.Rows[$index]
  $row.Tag = $Entry
  $row.Cells["Enabled"].Value = Test-GlazeStartupEntryEnabled $Entry
  $row.Cells["Application"].Value = $Entry.name
  $row.Cells["Workspace"].Value = if ($workspace) { $workspace } else { $noPlacement }
}

function Get-StartupGridEntries {
  param([Windows.Forms.DataGridView]$Grid, [string]$WorkspaceProperty)

  [void]$Grid.EndEdit()
  foreach ($row in $Grid.Rows) {
    $entry = [ordered]@{}
    foreach ($property in $row.Tag.PSObject.Properties) {
      $entry[$property.Name] = $property.Value
    }
    $entry["enabled"] = [bool]$row.Cells["Enabled"].Value
    $workspace = [string]$row.Cells["Workspace"].Value
    if ($workspace -eq $noPlacement) {
      $entry.Remove($WorkspaceProperty)
    } else {
      $entry[$WorkspaceProperty] = $workspace
    }
    [pscustomobject]$entry
  }
}

function Update-AuxiliaryStatus {
  $activeProcesses = @(foreach ($row in $appsGrid.Rows) {
    if ($null -ne $row.Tag -and $row.Cells["Enabled"].Value) {
      $row.Tag.processName
    }
  })
  foreach ($row in $auxiliaryGrid.Rows) {
    if ($null -ne $row.Tag) {
      $row.Cells["Status"].Value = if ($row.Tag.processName -notin $activeProcesses) {
        "Parent app off"
      } else {
        ""
      }
    }
  }
}

function Show-StartupSettings {
  $defaultPath = Join-Path $PSScriptRoot "startup-apps.json"
  $localPath = [IO.Path]::ChangeExtension($defaultPath, ".local.json")
  $config = Read-GlazeStartupConfig (Resolve-GlazeStartupConfigPath $defaultPath)
  Get-GlazeStartupPlan -Config $config | Out-Null

  $workspaces = @((1..12 | ForEach-Object { [string]$_ }) + @("left", "right-top", "right-bottom"))
  $form = New-Object Windows.Forms.Form
  $form.Text = "GlazeWM Startup Apps"
  $form.ClientSize = [Drawing.Size]::new(720, 600)
  $form.MinimumSize = [Drawing.Size]::new(560, 450)
  $form.StartPosition = "CenterScreen"
  $form.AutoScaleMode = "Font"

  try {
    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = "Fill"
    $layout.Padding = [Windows.Forms.Padding]::new(16)
    $layout.ColumnCount = 1
    $layout.RowCount = 6
    $layout.RowStyles.Add([Windows.Forms.RowStyle]::new("AutoSize")) | Out-Null
    $layout.RowStyles.Add([Windows.Forms.RowStyle]::new("Percent", 100)) | Out-Null
    $layout.RowStyles.Add([Windows.Forms.RowStyle]::new("AutoSize")) | Out-Null
    $layout.RowStyles.Add([Windows.Forms.RowStyle]::new("AutoSize")) | Out-Null
    $layout.RowStyles.Add([Windows.Forms.RowStyle]::new("Absolute", 112)) | Out-Null
    $layout.RowStyles.Add([Windows.Forms.RowStyle]::new("AutoSize")) | Out-Null
    $form.Controls.Add($layout)

    $appsLabel = New-Object Windows.Forms.Label
    $appsLabel.Text = "Startup applications"
    $appsLabel.AutoSize = $true
    $layout.Controls.Add($appsLabel, 0, 0)
    $appsGrid = New-StartupGrid -Workspaces (@($noPlacement) + $workspaces)
    $layout.Controls.Add($appsGrid, 0, 1)
    foreach ($entry in $config.applications) {
      Add-StartupGridEntry $appsGrid $entry "startupWorkspace"
    }

    $appActions = New-Object Windows.Forms.FlowLayoutPanel
    $appActions.AutoSize = $true
    $appActions.Dock = "Fill"
    $appActions.WrapContents = $false
    $layout.Controls.Add($appActions, 0, 2)
    $add = New-Object Windows.Forms.Button
    $add.Text = "&Add application..."
    $add.AutoSize = $true
    $appActions.Controls.Add($add)
    $remove = New-Object Windows.Forms.Button
    $remove.Text = "&Remove"
    $appActions.Controls.Add($remove)

    $auxiliaryLabel = New-Object Windows.Forms.Label
    $auxiliaryLabel.Text = "Additional windows"
    $auxiliaryLabel.AutoSize = $true
    $auxiliaryLabel.Margin = [Windows.Forms.Padding]::new(3, 14, 3, 3)
    $layout.Controls.Add($auxiliaryLabel, 0, 3)
    $auxiliaryGrid = New-StartupGrid -Workspaces $workspaces -Auxiliary
    $layout.Controls.Add($auxiliaryGrid, 0, 4)
    foreach ($entry in $config.auxiliaryWindows) {
      Add-StartupGridEntry $auxiliaryGrid $entry "workspace"
    }
    Update-AuxiliaryStatus

    $footer = New-Object Windows.Forms.FlowLayoutPanel
    $footer.AutoSize = $true
    $footer.Dock = "Fill"
    $footer.FlowDirection = "RightToLeft"
    $footer.Margin = [Windows.Forms.Padding]::new(0, 8, 0, 0)
    $layout.Controls.Add($footer, 0, 5)
    $save = New-Object Windows.Forms.Button
    $save.Text = "&Save"
    $footer.Controls.Add($save)
    $cancel = New-Object Windows.Forms.Button
    $cancel.Text = "Cancel"
    $cancel.DialogResult = "Cancel"
    $form.CancelButton = $cancel
    $footer.Controls.Add($cancel)
    $notice = New-Object Windows.Forms.Label
    $notice.Text = "Changes take effect at your next sign-in."
    $notice.AutoSize = $true
    $notice.Margin = [Windows.Forms.Padding]::new(3, 7, 12, 3)
    $footer.Controls.Add($notice)

    $appsGrid.Add_CellValueChanged({ Update-AuxiliaryStatus })
    $remove.Enabled = $appsGrid.SelectedRows.Count -gt 0
    $appsGrid.Add_SelectionChanged({ $remove.Enabled = $appsGrid.SelectedRows.Count -gt 0 })
    $remove.Add_Click({
      if ($appsGrid.SelectedRows.Count -eq 1) {
        $appsGrid.Rows.Remove($appsGrid.SelectedRows[0])
        Update-AuxiliaryStatus
      }
    })
    $add.Add_Click({
      try {
        $entry = Show-GlazeStartupAppPicker -Owner $form -Applications @(
          Get-StartupGridEntries $appsGrid "startupWorkspace"
        )
        if ($null -ne $entry) {
          Add-StartupGridEntry $appsGrid $entry "startupWorkspace"
          $appsGrid.CurrentCell = $appsGrid.Rows[$appsGrid.Rows.Count - 1].Cells["Workspace"]
          [void]$appsGrid.Focus()
        }
      } catch {
        [void][Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, "Add application", "OK", "Error")
      }
    })
    $save.Add_Click({
      try {
        $updatedConfig = [ordered]@{}
        foreach ($property in $config.PSObject.Properties) {
          $updatedConfig[$property.Name] = $property.Value
        }
        $updatedConfig["applications"] = @(Get-StartupGridEntries $appsGrid "startupWorkspace")
        $updatedConfig["auxiliaryWindows"] = @(Get-StartupGridEntries $auxiliaryGrid "workspace")
        Save-GlazeStartupConfig -Config ([pscustomobject]$updatedConfig) -Path $localPath
        $form.DialogResult = "OK"
      } catch {
        [void][Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, "Save startup settings", "OK", "Error")
      }
    })
    [void]$form.ShowDialog()
  } finally {
    $form.Dispose()
  }
}

$mutex = [Threading.Mutex]::new($false, "Local\DotfilesGlazeStartupSettings")
$ownsMutex = $false
try {
  try {
    $ownsMutex = $mutex.WaitOne(0)
  } catch [Threading.AbandonedMutexException] {
    $ownsMutex = $true
  }
  if ($ownsMutex) {
    Show-StartupSettings
  } else {
    [void][Windows.Forms.MessageBox]::Show("Startup settings are already open.", "GlazeWM Startup Apps")
  }
} catch {
  [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, "GlazeWM Startup Apps", "OK", "Error")
  exit 1
} finally {
  if ($ownsMutex) {
    $mutex.ReleaseMutex()
  }
  $mutex.Dispose()
}
