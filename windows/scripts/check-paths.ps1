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
$patterns = foreach ($f in ($forms | Sort-Object -Unique)) {
    [Text.Encoding]::UTF8.GetBytes($f.ToLowerInvariant())
    [Text.Encoding]::Unicode.GetBytes($f.ToLowerInvariant())
}

function Find-Bytes([byte[]]$haystack, [byte[]]$needle) {
    $first = $needle[0]
    $i = [Array]::IndexOf($haystack, $first)
    while ($i -ge 0 -and $i -le $haystack.Length - $needle.Length) {
        $match = $true
        for ($j = 1; $j -lt $needle.Length; $j++) {
            if ($haystack[$i + $j] -ne $needle[$j]) { $match = $false; break }
        }
        if ($match) { return $true }
        $i = [Array]::IndexOf($haystack, $first, $i + 1)
    }
    return $false
}

$files = foreach ($p in $Paths) {
    if (Test-Path $p -PathType Container) { Get-ChildItem $p -Recurse -File } else { Get-Item $p }
}
$bad = @()
foreach ($file in $files) {
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    # Lower-case ASCII letters, so the search ignores case.
    for ($k = 0; $k -lt $bytes.Length; $k++) { if ($bytes[$k] -ge 65 -and $bytes[$k] -le 90) { $bytes[$k] += 32 } }
    foreach ($pattern in $patterns) {
        if (Find-Bytes $bytes $pattern) { $bad += $file.Name; break }
    }
}
Write-Host "Checked $($files.Count) file(s) for local folder names."
if ($bad.Count -gt 0) {
    Write-Host "::error::Local folder names found in: $($bad -join ', ')"
    exit 1
}
