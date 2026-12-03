# Brings quranenc/ up to what QuranEnc.com lists today. Runs on Windows PowerShell 5.1 and on PowerShell 7.
# A copy is replaced only by a file that came whole: every ayah of the Mushaf once and in order, 6,236 of them.
# Nothing is written when nothing has changed. It ends with code 1 if any translation could not be brought up to date.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root = $PSScriptRoot
$folder = Join-Path $root 'quranenc'
$indexPath = Join-Path $folder 'index.json'
$readmePath = Join-Path $root 'README.md'
$listAddress = 'https://quranenc.com/api/v1/translations/list'
$utf8 = New-Object System.Text.UTF8Encoding $false
$today = [DateTime]::UtcNow.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)

# Works that are never kept here, whatever QuranEnc lists.
$left_out = @('french_hameedullah', 'italian_piccardo')

# How many ayat each surah has, in the Madinah Mushaf's count.
$ayat = [int[]](7,286,200,176,120,165,206,75,129,109,123,111,43,52,99,128,111,110,98,135,112,78,118,64,77,227,93,88,69,60,34,30,73,54,45,83,182,88,75,85,54,53,89,59,37,35,38,29,18,45,60,49,62,55,78,96,29,22,24,13,14,11,11,18,12,12,30,52,52,44,28,28,20,56,40,31,50,40,46,42,29,19,36,25,22,17,19,26,30,20,15,21,11,8,8,19,5,8,8,11,11,8,3,9,5,4,7,3,6,3,5,4,5,6)

# Reads a file as the app does, and says what is wrong with it, or nothing where it is whole.
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;
public static class QuranEncFile {
  public static string FileVersion;
  public static string Fault(string text, int[] ayat) {
    FileVersion = "";
    var info = new StringBuilder();
    int s = -1, a = -1, t = -1, surah = 1, ayah = 0, total = 0, seen = 0;
    foreach (int n in ayat) total += n;
    foreach (List<string> r in Records(text)) {
      if (t < 0) {
        var names = new List<string>();
        foreach (string f in r) names.Add(f.Trim().ToLowerInvariant());
        int x = names.IndexOf("sura"), y = names.IndexOf("aya"), z = names.IndexOf("translation");
        if (x >= 0 && y >= 0 && z >= 0) { s = x; a = y; t = z; }
        else foreach (string f in r) info.Append(f).Append('\n');
        continue;
      }
      bool blank = true;
      foreach (string f in r) if (f.Trim().Length > 0) blank = false;
      if (blank) continue;
      int gotS, gotA;
      if (r.Count <= Math.Max(s, a) || !int.TryParse(r[s].Trim(), out gotS) || !int.TryParse(r[a].Trim(), out gotA))
        return "a line with no surah or ayah after " + seen + " ayat";
      if (seen == total) return "more than " + total + " ayat";
      ayah++;
      if (ayah > ayat[surah - 1]) { surah++; ayah = 1; }
      if (gotS != surah || gotA != ayah) return gotS + ":" + gotA + " where " + surah + ":" + ayah + " should be";
      seen++;
    }
    Match m = Regex.Match(info.ToString(), "\\(v([0-9]+(?:\\.[0-9]+)*)");
    if (m.Success) FileVersion = m.Groups[1].Value;
    if (t < 0) return "its columns are not named";
    return seen == total ? null : seen + " ayat, not " + total;
  }
  static IEnumerable<List<string>> Records(string text) {
    var field = new StringBuilder();
    var record = new List<string>();
    bool quoted = false, begun = false;
    int i = text.Length > 0 && text[0] == (char)0xFEFF ? 1 : 0;
    for (; i < text.Length; i++) {
      char c = text[i];
      if (quoted) {
        if (c != '"') field.Append(c);
        else if (i + 1 < text.Length && text[i + 1] == '"') { field.Append('"'); i++; }
        else quoted = false;
      }
      else if (c == '"') { quoted = true; begun = true; }
      else if (c == ',') { record.Add(field.ToString()); field.Length = 0; begun = true; }
      else if (c == '\r' || c == '\n') {
        if (c == '\r' && i + 1 < text.Length && text[i + 1] == '\n') i++;
        record.Add(field.ToString()); field.Length = 0;
        yield return record;
        record = new List<string>(); begun = false;
      }
      else { field.Append(c); begun = true; }
    }
    if (begun) { record.Add(field.ToString()); yield return record; }
  }
}
'@

$handler = New-Object System.Net.Http.HttpClientHandler
$handler.AllowAutoRedirect = $false
$client = New-Object System.Net.Http.HttpClient $handler
$client.Timeout = [TimeSpan]::FromMinutes(5)
$client.DefaultRequestHeaders.Add('User-Agent', 'translations-copy')

function Get-Bytes([string]$address) {
    # Only QuranEnc's own site over https, and no redirect is followed, so nothing comes from anywhere else.
    if (-not $address.StartsWith('https://quranenc.com/', [StringComparison]::Ordinal)) { throw "not QuranEnc's own address: $address" }
    $fault = $null
    foreach ($attempt in 1..3) {
        try {
            $answer = $client.GetAsync($address).GetAwaiter().GetResult()
            try {
                if ([int]$answer.StatusCode -ne 200) { throw "HTTP $([int]$answer.StatusCode)" }
                $bytes = $answer.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
            } finally { $answer.Dispose() }
            return , $bytes
        } catch { $fault = $_.Exception.Message; Start-Sleep -Seconds (3 * $attempt) }
    }
    throw "could not fetch ${address}: $fault"
}

function Get-Sha([byte[]]$bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant() } finally { $sha.Dispose() }
}

# The JSON is written by hand so that every version of PowerShell writes the same bytes.
function ConvertTo-Quoted([string]$text) {
    $out = New-Object System.Text.StringBuilder
    foreach ($c in $text.ToCharArray()) {
        if ($c -eq '"' -or $c -eq '\') { [void]$out.Append('\').Append($c) }
        elseif ([int]$c -lt 32) { [void]$out.Append('\u').Append(([int]$c).ToString('x4')) }
        else { [void]$out.Append($c) }
    }
    return '"' + $out.ToString() + '"'
}

function Set-TextIfChanged([string]$path, [string]$text) {
    if ((Test-Path -LiteralPath $path) -and [IO.File]::ReadAllText($path, $utf8) -ceq $text) { return }
    [IO.File]::WriteAllText($path, $text, $utf8)
}

$kept = @{}
if (Test-Path -LiteralPath $indexPath) {
    foreach ($one in ([IO.File]::ReadAllText($indexPath, $utf8) | ConvertFrom-Json).translations) { $kept[$one.key] = $one }
}

$listed = @(($utf8.GetString((Get-Bytes $listAddress)) | ConvertFrom-Json).translations)
# A list that has lost more than half of what is kept is taken for a broken answer.
if ($listed.Count -eq 0 -or $listed.Count * 2 -lt $kept.Count) { throw "QuranEnc's list holds only $($listed.Count) translations: nothing is changed" }

if (-not (Test-Path -LiteralPath $folder)) { [void](New-Item -ItemType Directory -Path $folder) }
$next = @{}
$failed = @()
$fetched = 0
foreach ($one in $listed) {
    $key = "$($one.key)".Trim(); $version = "$($one.version)".Trim(); $address = "$($one.csv_url)".Trim()
    if ($left_out -ccontains $key) { continue }
    if ($next.ContainsKey($key)) { continue }
    $old = $kept[$key]
    try {
        if ($key -cnotmatch '^[a-z0-9_]+$' -or -not $version) { throw 'a key or version that cannot be used' }
        $path = Join-Path $folder "$key.csv"
        $entry = $null
        if ($old -and $old.version -ceq $version -and (Test-Path -LiteralPath $path)) {
            if ((Get-Sha ([IO.File]::ReadAllBytes($path))) -ceq $old.sha256) { $entry = $old }
        }
        if (-not $entry) {
            $bytes = Get-Bytes $address
            $fault = [QuranEncFile]::Fault($utf8.GetString($bytes), $ayat)
            if ($fault) { throw "not whole: $fault" }
            if ([QuranEncFile]::FileVersion -cne $version) { Write-Host "note: $key is listed as $version and its file says '$([QuranEncFile]::FileVersion)'" }
            [IO.File]::WriteAllBytes("$path.part", $bytes)
            Move-Item -LiteralPath "$path.part" -Destination $path -Force
            $entry = [pscustomobject]@{ key = $key; version = $version; bytes = $bytes.Length; sha256 = (Get-Sha $bytes); address = $address; fetched = $today }
            $fetched++
            Write-Host "kept $key $version ($($bytes.Length) bytes)"
        }
        $next[$key] = [pscustomobject]@{ key = $key; title = "$($one.title)".Trim(); language = "$($one.language_iso_code)".Trim(); publisher = "$($one.description)".Trim(); version = $entry.version; bytes = $entry.bytes; sha256 = $entry.sha256; address = $entry.address; fetched = $entry.fetched; listed = $true }
    } catch {
        $failed += "$key $version"
        Write-Host "FAILED $key ${version}: $($_.Exception.Message)"
        if ($old) { $next[$key] = $old }
    }
}

# A translation QuranEnc lists no more stays, marked as such, since the list may only have left it out for a while.
foreach ($key in $kept.Keys) {
    if ($next.ContainsKey($key) -or $left_out -ccontains $key) { continue }
    $gone = $kept[$key]
    $gone.listed = $false
    $next[$key] = $gone
    Write-Host "note: $key is no longer in QuranEnc's list"
}

[string[]]$keys = @($next.Keys)
[Array]::Sort($keys, [StringComparer]::Ordinal)
$lines = foreach ($key in $keys) {
    $e = $next[$key]
    $fetchedOn = if ($e.fetched -is [DateTime]) { $e.fetched.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } else { "$($e.fetched)" }
    '    { "key": ' + (ConvertTo-Quoted $e.key) + ', "title": ' + (ConvertTo-Quoted $e.title) + ', "language": ' + (ConvertTo-Quoted $e.language) + ', "publisher": ' + (ConvertTo-Quoted $e.publisher) +
    ', "source": "QuranEnc.com", "version": ' + (ConvertTo-Quoted $e.version) + ', "file": ' + (ConvertTo-Quoted "quranenc/$($e.key).csv") + ', "bytes": ' + $e.bytes +
    ', "sha256": ' + (ConvertTo-Quoted $e.sha256) + ', "address": ' + (ConvertTo-Quoted $e.address) + ', "fetched": ' + (ConvertTo-Quoted $fetchedOn) +
    ', "listed": ' + "$([bool]$e.listed)".ToLowerInvariant() + ' }'
}
Set-TextIfChanged $indexPath ("{`n  `"translations`": [`n" + ($lines -join ",`n") + "`n  ]`n}`n")

# The README's list of credits stands between its two marks.
$rows = foreach ($key in $keys) {
    $e = $next[$key]
    $about = ("$($e.publisher)" -replace '\s+', ' ').Replace('|', '/')
    "| [$($e.title.Replace('|', '/'))](https://quranenc.com/en/browse/$key) | $about | QuranEnc.com, version $($e.version) | [``$key``](quranenc/$key.csv) |"
}
$readme = [IO.File]::ReadAllText($readmePath, $utf8)
$begin = '<!-- credits -->'; $end = '<!-- end of credits -->'
$from = $readme.IndexOf($begin); $to = $readme.IndexOf($end)
if ($from -lt 0 -or $to -lt $from) { throw "The README has lost the marks of its list of credits" }
$table = "$begin`n`n| Translation | Publisher, in QuranEnc's words | Source and version | File |`n| --- | --- | --- | --- |`n" + ($rows -join "`n") + "`n`n"
Set-TextIfChanged $readmePath ($readme.Substring(0, $from) + $table + $readme.Substring($to))

Write-Host "listed $($listed.Count), kept $($keys.Count), fetched $fetched, failed $($failed.Count)"
if ($failed.Count) { Write-Host "problems: $($failed -join ', ')"; exit 1 }
Write-Host 'problems: 0'
exit 0
