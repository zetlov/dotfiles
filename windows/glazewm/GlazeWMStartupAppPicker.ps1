function Show-GlazeStartupAppPicker {
  param(
    [System.Windows.Forms.IWin32Window]$Owner,
    [object[]]$Applications
  )

  $startApps = @(Get-StartApps | Sort-Object Name, AppID -Unique)
  if ($startApps.Count -eq 0) {
    throw "There are no applications in the Windows Start menu."
  }
  $registeredIds = @($Applications | ForEach-Object {
    Get-OptionalAppProperty $_ "startAppId"
  })
  $registeredNames = @($Applications | Where-Object {
    -not (Get-OptionalAppProperty $_ "startAppId")
  } | ForEach-Object {
    Get-OptionalAppProperty $_ "startAppName"
  })
  $countsByName = @{}
  foreach ($app in $startApps) {
    $countsByName[$app.Name] += 1
  }
  $choices = @(
    foreach ($app in $startApps) {
      if ($app.AppID -in $registeredIds -or $app.Name -in $registeredNames) {
        continue
      }
      $label = if ($countsByName[$app.Name] -gt 1) {
        "$($app.Name) ($($app.AppID))"
      } else {
        $app.Name
      }
      [pscustomobject]@{ Label = $label; Name = $app.Name; AppId = $app.AppID }
    }
  )
  if ($choices.Count -eq 0) {
    throw "All Start menu applications are already listed."
  }
  $choicesByLabel = @{}
  foreach ($choice in $choices) {
    $choicesByLabel[$choice.Label] = $choice
  }
  $listedProcesses = @($Applications | ForEach-Object processName)
  $openProcesses = @(Get-Process | Where-Object MainWindowHandle -NE 0 |
    Select-Object -ExpandProperty ProcessName -Unique | Sort-Object)

  $form = New-Object System.Windows.Forms.Form
  $form.Text = "Add startup application"
  $form.ClientSize = [Drawing.Size]::new(490, 242)
  $form.StartPosition = "CenterParent"
  $form.FormBorderStyle = "FixedDialog"
  $form.MinimizeBox = $false
  $form.MaximizeBox = $false
  $form.ShowInTaskbar = $false
  $form.Font = $Owner.Font
  $form.AutoScaleMode = "Font"
  try {
    $layout = New-Object System.Windows.Forms.TableLayoutPanel
    $layout.Dock = "Fill"
    $layout.Padding = [Windows.Forms.Padding]::new(16, 12, 16, 12)
    $layout.ColumnCount = 1
    $form.Controls.Add($layout)

    $appLabel = New-Object System.Windows.Forms.Label
    $appLabel.Text = "Start menu &application"
    $appLabel.AutoSize = $true
    $layout.Controls.Add($appLabel)
    $application = New-Object System.Windows.Forms.ComboBox
    $application.AccessibleName = "Start menu application"
    $application.Dock = "Top"
    $application.Items.AddRange([object[]]$choices.Label)
    $application.AutoCompleteMode = "SuggestAppend"
    $application.AutoCompleteSource = "ListItems"
    $application.SelectedIndex = -1
    $layout.Controls.Add($application)

    $processLabel = New-Object System.Windows.Forms.Label
    $processLabel.Text = "&Window process"
    $processLabel.AutoSize = $true
    $layout.Controls.Add($processLabel)
    $process = New-Object System.Windows.Forms.ComboBox
    $process.AccessibleName = "Window process"
    $process.Dock = "Top"
    $process.AutoCompleteMode = "SuggestAppend"
    $process.AutoCompleteSource = "ListItems"
    foreach ($name in $openProcesses) {
      [void]$process.Items.Add($name)
    }
    $layout.Controls.Add($process)
    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = "Choose a running app's process or type its executable name."
    $hint.AutoSize = $true
    $layout.Controls.Add($hint)

    $errorLabel = New-Object System.Windows.Forms.Label
    $errorLabel.ForeColor = [Drawing.Color]::Firebrick
    $errorLabel.Dock = "Fill"
    $layout.Controls.Add($errorLabel)

    $actions = New-Object System.Windows.Forms.FlowLayoutPanel
    $actions.AutoSize = $true
    $actions.Dock = "Fill"
    $actions.FlowDirection = "RightToLeft"
    $layout.Controls.Add($actions)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = "Cancel"
    $cancel.DialogResult = "Cancel"
    $actions.Controls.Add($cancel)
    $form.CancelButton = $cancel
    $add = New-Object System.Windows.Forms.Button
    $add.Text = "Add"
    $actions.Controls.Add($add)
    $form.AcceptButton = $add
    $application.Add_SelectionChangeCommitted({
      $selected = $choicesByLabel[[string]$application.SelectedItem]
      $match = $openProcesses | Where-Object { $_ -eq $selected.Name } |
        Select-Object -First 1
      $process.Text = [string]$match
    })
    $add.Add_Click({
      $selected = $choicesByLabel[$application.Text]
      if ($null -eq $selected) {
        $errorLabel.Text = "Select an application from the list."
        return
      }
      $processName = $process.Text.Trim() -replace '\.exe$', ''
      if (
        [string]::IsNullOrWhiteSpace($processName) -or
        $processName -notmatch '^[\p{L}\p{N}._ -]+$'
      ) {
        $errorLabel.Text = "Enter the executable name, for example notepad.exe."
        return
      }
      if ($processName -in $listedProcesses) {
        $errorLabel.Text = "This window process is already in the startup list."
        return
      }
      $form.Tag = [pscustomobject]@{
        name = $selected.Name
        startAppName = $selected.Name
        startAppId = $selected.AppId
        processName = $processName
        enabled = $true
      }
      $form.DialogResult = "OK"
    })
    if ($form.ShowDialog($Owner) -eq "OK") {
      return $form.Tag
    }
  } finally {
    $form.Dispose()
  }
}
