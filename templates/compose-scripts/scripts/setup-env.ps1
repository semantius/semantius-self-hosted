# setup-env.ps1  -  the Windows half of setup-env.sh; ..\setup-env.cmd is the
# entry point. Keep the two in step: this generates the same secrets, with the
# same URL-safety rules, and repairs an existing .env the same way: every value
# survives, and only a generated secret that is missing, empty or still the
# value .env.example ships gets a fresh one. The
# `# >>> feature:<name>` markers below pair with the ones in setup-env.sh -- a
# variant build cuts both copies the same way.
#
# See setup-env.sh for the reasoning (why generation happens at .env creation and
# why the two database passwords are hex rather than base64).
$ErrorActionPreference = 'Stop'

$root    = Split-Path -Parent $PSScriptRoot
$envPath = Join-Path $root '.env'
$example = Join-Path $root '.env.example'

$repair = Test-Path -LiteralPath $envPath
if (-not (Test-Path -LiteralPath $example)) {
  Write-Error 'setup-env: .env.example is missing.'
  exit 1
}

function New-RandomBytes([int]$count) {
  $bytes = New-Object byte[] $count
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
  return $bytes
}

# Hex for the passwords that get spliced into connection URLs -- the same split
# as setup-env.sh.
function New-UrlSafePassword { (New-RandomBytes 24 | ForEach-Object { $_.ToString('x2') }) -join '' }
# >>> feature:bundled-idp
# Base64 for IDP_SECRET, which is never spliced into a URL.
function New-Secret          { [Convert]::ToBase64String((New-RandomBytes 48)) }
# <<< feature:bundled-idp

# `[^\r\n]*` rather than `.*`: in .NET `.` matches a lone \r, so `.*$` under (?m)
# would eat the CR of a CRLF file and leave that one line LF-terminated in an
# otherwise CRLF .env. .env.example has no eol attribute, so it is checked out
# CRLF on Windows -- the substitution has to preserve whatever it finds.
function Set-EnvValue([string]$text, [string]$key, [string]$value) {
  $re = [regex]::new('(?m)^' + [regex]::Escape($key) + '=[^\r\n]*')
  # A MatchEvaluator, so `$` in a generated value can never be read as a
  # substitution pattern ($1, $&, ...) in the replacement string.
  return $re.Replace($text, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) "$key=$value" })
}

# The value of the LAST `KEY=` line, as compose reads it; $null when absent.
function Get-EnvValue([string]$text, [string]$key) {
  $all = [regex]::Matches($text, '(?m)^' + [regex]::Escape($key) + '=([^\r\n]*)')
  if ($all.Count -eq 0) { return $null }
  return $all[$all.Count - 1].Groups[1].Value
}

# ONE ordered list of key -> value, so a key can never drift apart from the value
# generated for it, and a variant build that cuts a feature's entry out also
# drops it from the summary below.
$entries = [ordered]@{
  'POSTGRES_PASSWORD'                = (New-UrlSafePassword)
  'SEMANTIUS_AUTHENTICATOR_PASSWORD' = (New-UrlSafePassword)
}
# >>> feature:bundled-idp
$entries['IDP_SECRET'] = (New-Secret)
# <<< feature:bundled-idp

$exampleText = [IO.File]::ReadAllText($example)
$text = if ($repair) { [IO.File]::ReadAllText($envPath) } else { $exampleText }
$nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }

$written = @()
foreach ($key in @($entries.Keys)) {
  if ($repair) {
    $current = Get-EnvValue $text $key
    # Yours already, and not the value .env.example publishes -- leave it alone.
    if ($current -and $current -ne (Get-EnvValue $exampleText $key)) { continue }
  }
  if ($null -ne (Get-EnvValue $text $key)) {
    $text = Set-EnvValue $text $key $entries[$key]
  } elseif ($repair) {
    # Absent entirely (a hand-trimmed .env): append rather than silently skip.
    if ($text.Length -gt 0 -and -not $text.EndsWith("`n")) { $text += $nl }
    $text += "$key=$($entries[$key])$nl"
  } else {
    throw "setup-env: .env.example has no uncommented $key= line - nothing was generated for it."
  }
  $written += $key
}

if ($repair -and $written.Count -eq 0) {
  Write-Host '.env already holds a real value for every generated secret - nothing to do.'
  exit 0
}

# Temp file then move, so an interrupted run cannot leave a half-substituted .env
# behind -- one that would boot with a dev secret still in it. UTF8 with NO BOM:
# a BOM would end up inside the first variable name compose parses.
$tmp = Join-Path $root ('.env.tmp.' + [IO.Path]::GetRandomFileName())
[IO.File]::WriteAllText($tmp, $text, (New-Object System.Text.UTF8Encoding($false)))
Move-Item -LiteralPath $tmp -Destination $envPath -Force

if ($repair) {
  Write-Host "Repaired .env - generated a fresh value for: $($written -join ', ')"
  Write-Host 'Everything else in the file was left exactly as it was.'
} else {
  Write-Host 'Created .env from .env.example, with freshly generated secrets for'
  Write-Host "  $($written -join ', ')."
}
Write-Host 'They are in .env (gitignored) - that is the only copy. Read the DBA password with:'
Write-Host '  findstr /b "POSTGRES_PASSWORD=" .env'
