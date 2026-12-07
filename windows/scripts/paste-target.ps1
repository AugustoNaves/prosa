# A window with a text box that takes the focus, for the dictation paste test in CI. After
# -Seconds it writes what the box holds to -Out (UTF-8) and closes.
param(
  [Parameter(Mandatory = $true)][string]$Out,
  [int]$Seconds = 10
)
Add-Type -AssemblyName System.Windows.Forms
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Paste target'
$form.TopMost = $true
$form.Width = 500; $form.Height = 200
$box = New-Object System.Windows.Forms.TextBox
$box.Multiline = $true
$box.Dock = 'Fill'
$form.Controls.Add($box)
$form.Add_Shown({ $form.Activate(); $box.Focus() })
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $Seconds * 1000
$timer.Add_Tick({
  $timer.Stop()
  [IO.File]::WriteAllText($Out, $box.Text, [Text.UTF8Encoding]::new($false))
  $form.Close()
})
$timer.Start()
[void]$form.ShowDialog()
