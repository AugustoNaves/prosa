# Refuses a build that carries local folder names (section 10.6 of the specification): the
# user profile, the project folder and the Cargo folder, written with \, \\ or /, in UTF-8 and
# UTF-16, ignoring case. Searches every file given and every file inside the folders given
# (the installer is checked after extraction, since NSIS compresses it).
# Never prints what was found, only where: the build log is public.
param([Parameter(Mandatory = $true)][string[]]$Paths)

$ErrorActionPreference = 'Stop'
$needles = @($env:USERPROFILE, $env:GITHUB_WORKSPACE, (Join-Path $env:USERPROFILE '.cargo')) |
    Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') } | Sort-Object -Unique
$forms = foreach ($n in $needles) { $n; $n.Replace('\', '\\'); $n.Replace('\', '/') }
# Each pattern as a Latin-1 string (one char per byte), so .NET can search the raw bytes.
# No Sort-Object -Unique here: its culture comparison ignores NUL and would merge UTF-8 with UTF-16.
$latin1 = [Text.Encoding]::GetEncoding(28591)
$patterns = @(foreach ($f in ($forms | Sort-Object -Unique)) {
    $lower = $f.ToLowerInvariant()
    $latin1.GetString([Text.Encoding]::UTF8.GetBytes($lower))
    $latin1.GetString([Text.Encoding]::Unicode.GetBytes($lower))
}) | Where-Object { $_.Length -ge 6 }

$files = @(foreach ($p in $Paths) {
    if (Test-Path $p -PathType Container) { Get-ChildItem $p -Recurse -File } else { Get-Item $p }
})
$bad = @()
foreach ($file in $files) {
    # Lower case only changes letters, so the search ignores case and keeps byte positions.
    $text = $latin1.GetString([IO.File]::ReadAllBytes($file.FullName)).ToLowerInvariant()
    foreach ($pattern in $patterns) {
        if ($text.IndexOf($pattern, [StringComparison]::Ordinal) -ge 0) { $bad += $file.Name; break }
    }
}
Write-Host "Checked $($files.Count) file(s) for $($patterns.Count) forms of local folder names."
if ($bad.Count -gt 0) {
    Write-Host "::error::Local folder names found in: $($bad -join ', ')"
    exit 1
}
exit 0
