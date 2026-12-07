# Makes a synthetic meeting with two voices (two Windows text-to-speech voices taking turns),
# as a 16 kHz mono 16-bit WAV, for the voice separation test in CI. The dialog is invented.
#   -Out      the WAV to write
#   -Minutes  repeat the dialog until the file is at least this long (0: the dialog once)
#   -OneVoice only the first voice (a dictation instead of a meeting)
#   -Seconds  cut the file to exactly this long (0: no cut)
param(
  [Parameter(Mandatory = $true)][string]$Out,
  [double]$Minutes = 0,
  [switch]$OneVoice,
  [double]$Seconds = 0
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Speech

$synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
$voices = $synth.GetInstalledVoices() | Where-Object { $_.Enabled } | ForEach-Object { $_.VoiceInfo }
Write-Host ("Voices on this machine: " + (($voices | ForEach-Object { "$($_.Name) ($($_.Gender))" }) -join ', '))
$a = $voices | Where-Object { $_.Gender -eq 'Male' } | Select-Object -First 1
$b = $voices | Where-Object { $_.Gender -eq 'Female' } | Select-Object -First 1
if (-not $a -or -not $b) { throw "two text-to-speech voices (one male, one female) are needed" }

$lines = @(
  @($a, "Good morning. Shall we start with the schedule for the next release?"),
  @($b, "Yes. The test version is almost ready, but the installer still needs a review."),
  @($a, "Who can look at the installer this week?"),
  @($b, "I can do it on Wednesday, after the planning meeting."),
  @($a, "Great. And the training material for the new volunteers?"),
  @($b, "The first draft is done. I will send it to the team tomorrow morning."),
  @($a, "Then the next step is to collect feedback by Friday."),
  @($b, "Agreed. I will also update the shared calendar with the dates."),
  @($a, "Perfect. Anything else before we close?"),
  @($b, "No, that covers everything for today. Thank you.")
)

$format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(16000, [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen, [System.Speech.AudioFormat.AudioChannel]::Mono)
$stream = New-Object System.IO.MemoryStream
$synth.SetOutputToAudioStream($stream, $format)
$silence = New-Object byte[] (16000 * 2 * 0.6)  # 0.6 s between turns
$pcm = New-Object System.IO.MemoryStream
foreach ($line in $lines) {
  $synth.SelectVoice($(if ($OneVoice) { $a.Name } else { $line[0].Name }))
  $stream.SetLength(0)
  $synth.Speak($line[1])
  $bytes = $stream.ToArray()
  $pcm.Write($bytes, 0, $bytes.Length)
  $pcm.Write($silence, 0, $silence.Length)
}
$synth.Dispose()
$dialog = $pcm.ToArray()
$dialogSeconds = $dialog.Length / 32000

$want = [Math]::Max($Minutes * 60, $Seconds)
$repeat = [Math]::Max(1, [Math]::Ceiling($want / $dialogSeconds))
$dataBytes = [int64]$dialog.Length * $repeat
if ($Seconds -gt 0) { $dataBytes = [int64]($Seconds * 16000) * 2 }
$file = [System.IO.File]::Create($Out)
$w = New-Object System.IO.BinaryWriter($file)
$w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([uint32](36 + $dataBytes))
$w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt ')); $w.Write([uint32]16)
$w.Write([uint16]1); $w.Write([uint16]1); $w.Write([uint32]16000); $w.Write([uint32]32000)
$w.Write([uint16]2); $w.Write([uint16]16)
$w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([uint32]$dataBytes)
$left = $dataBytes
while ($left -gt 0) {
  $n = [int][Math]::Min($left, $dialog.Length)
  $w.Write($dialog, 0, $n)
  $left -= $n
}
$w.Close()
$who = if ($OneVoice) { $a.Name } else { "$($a.Name) and $($b.Name)" }
Write-Host ("Wrote {0}: {1:N1} s (from a {2:N1} s dialog, {3})." -f $Out, ($dataBytes / 32000), $dialogSeconds, $who)
