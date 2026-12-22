# NotArb's installer for Windows 10 and later (Windows PowerShell 5.1 or PowerShell 7), pasted into PowerShell or Command Prompt:
#   powershell -ExecutionPolicy Bypass -c "irm <address>/windows | iex"
# With words (-Login CODE), as a script block:
#   powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm <address>/windows))) -Login CODE"
# A refusal is an error that says why (powershell's exit code 1); it never closes a window it was pasted into.
#
# What a first install trusts (docs/threats.md T1, D10): this script, as the site served it, and nothing it downloads before that is
# checked. The release list is taken only once its signature holds against $NotArbPublishKey below (the publish key compiled into
# notarb), checked here by our own Ed25519 verification (notarb-pub #98): Windows has no OpenSSL or Perl, and neither Windows
# PowerShell nor .NET has Ed25519. It is RFC 8032's (section 5.1.7) in plain PowerShell on .NET's BigInteger and SHA-512, as strict
# as ed25519-dalek's verify_strict, and used only once it has told RFC 8032's known answer from three wrong ones. Only then is the
# build checked against its line in the list (size and SHA-256), and only then run: `notarb version`, then `notarb update --check`.
#
# A first install also refuses a list older than the newest release this copy knows of ($NotArbMinSeq, written in by the release
# tool) or than one this machine already installed, and records the list's seq for notarb's own updates (D14, T3). A notarb that
# -Login has update itself is held to the same floor before it logs in.
#
# Nothing runs until the last line calls Install-NotArb: a download cut short defines functions at most, and runs nothing (T13).
#
# Which release: the newest there is, as install.sh: the test channel's list while NotArb has no stable release ($NotArbMinSeq empty
# below), the stable list alone from the first one on, decided by this copy before anything is fetched and never changed by a list
# that cannot be fetched or fails a check (threats.md D14). -Test asks for the test channel's list whatever is out; no text a user
# reads names it. -Login CODE (the line notarb.com's Add Server window shows) installs,
# then `notarb login CODE` logs this server in (notarb-pub #77). There is no switch from Java here: that is Linux's (#54).
#
# The same script installs notarb-link, the program an AI runs to reach its user's NotArb (notarb-pub #17), as install.sh does: the
# release tool serves a copy whose $NotArbProgram line says notarb-link as /link.ps1. It installs from notarb-link's own signed lists,
# whose first line is its own (threats.md T18), with the same checks, into the same ~\.notarb\bin, under its own name and
# notarb-link.seq; no -Login there.

# SETTING: the operator's release host, the one install.sh names (a test holds the two equal, and notarb's update::DEFAULT_FROM)
$NotArbBase = 'https://releases.notarb.com'
# SETTING: the address people install from, <address> above: install.sh's NOTARB_INSTALL_AT (a test holds the two equal, notarb-pub #158)
$NotArbInstallAt = 'https://install.notarb.com'
# SETTING: the program this copy installs: notarb here; the release tool writes notarb-link into the copy it serves as /link.ps1
$NotArbProgram = 'notarb-link'
# SETTING: the operator's publish key, install.sh's (a test holds them equal); signer/publish-key.sh changes both (notarb-pub #136)
$NotArbPublishKey = '091ba50850d2f3afc265ce630b24971511df7b394fa954a11a879dac79ad62aa'
# STEP: the newest release's seq of $NotArbProgram when this copy was published, written in by `cargo xtask release` (its
# <out>/site/install.ps1, or link.ps1, is the copy the static site serves). Empty here, in the repository: a copy without it installs nothing (D14, notarb-pub #25)
$NotArbMinSeq = ''
# STEP: the same for the test channel's list (notarb-pub #7), written in by every release
$NotArbMinTestSeq = '1'
# LIMIT: release::MAX_MANIFEST, the largest release list notarb accepts
$NotArbMaxManifest = 65536

function Write-NotArb([string]$Text) {
    [Console]::Error.WriteLine("notarb install: $Text")
}

# Stops the install with its reason; nothing after it runs.
function Stop-NotArb([string]$Text) {
    throw "notarb install: $Text"
}

# --- Ed25519 (RFC 8032), checking only. Every number is a [bigint]. ---
# (every pattern on outside text here ends in \z: .NET's $ also matches before a final LF)

$script:EdP = [bigint]::Subtract([bigint]::Pow(2, 255), 19)
$script:EdL = [bigint]::Add([bigint]::Pow(2, 252), [bigint]::Parse('27742317777372353535851937790883648493'))

function Get-EdMod([bigint]$X) {
    $r = [bigint]::Remainder($X, $script:EdP)
    if ($r.Sign -lt 0) { $r = [bigint]::Add($r, $script:EdP) }
    return $r
}

function Get-EdMul([bigint]$A, [bigint]$B) {
    return Get-EdMod ([bigint]::Multiply($A, $B))
}

function Get-EdAdd([bigint]$A, [bigint]$B) {
    return Get-EdMod ([bigint]::Add($A, $B))
}

function Get-EdSub([bigint]$A, [bigint]$B) {
    return Get-EdMod ([bigint]::Subtract($A, $B))
}

function Get-EdPow([bigint]$A, [bigint]$E) {
    return [bigint]::ModPow($A, $E, $script:EdP)
}

$script:EdD = Get-EdMul (Get-EdMod ([bigint]::new(-121665))) (Get-EdPow ([bigint]::new(121666)) ([bigint]::Subtract($script:EdP, 2)))
$script:EdD2 = Get-EdAdd $script:EdD $script:EdD
# sqrt(-1) mod p
$script:EdI = Get-EdPow ([bigint]::new(2)) ([bigint]::Divide([bigint]::Subtract($script:EdP, 1), 4))

# The little-endian number of the bytes $B (unsigned).
function Get-EdNumber([byte[]]$B) {
    return [bigint]::new([byte[]]($B + [byte[]]@(0)))
}

# Extended coordinates (X, Y, Z, T), RFC 8032 section 5.1.4's addition for a = -1; it doubles as well.
function Add-EdPoint($P, $Q) {
    $a = Get-EdMul (Get-EdSub $P[1] $P[0]) (Get-EdSub $Q[1] $Q[0])
    $b = Get-EdMul (Get-EdAdd $P[1] $P[0]) (Get-EdAdd $Q[1] $Q[0])
    $c = Get-EdMul (Get-EdMul $P[3] $script:EdD2) $Q[3]
    $d = Get-EdMul (Get-EdAdd $P[2] $P[2]) $Q[2]
    $e = Get-EdSub $b $a
    $f = Get-EdSub $d $c
    $g = Get-EdAdd $d $c
    $h = Get-EdAdd $b $a
    return , @((Get-EdMul $e $f), (Get-EdMul $g $h), (Get-EdMul $f $g), (Get-EdMul $e $h))
}

# [K]P, by double and add from the top bit (the numbers are public: nothing here needs constant time).
function Get-EdMultiple([bigint]$K, $P) {
    $q = @([bigint]::Zero, [bigint]::One, [bigint]::One, [bigint]::Zero)
    $bytes = $K.ToByteArray()
    for ($i = $bytes.Length - 1; $i -ge 0; $i--) {
        for ($bit = 7; $bit -ge 0; $bit--) {
            $q = Add-EdPoint $q $q
            if (($bytes[$i] -shr $bit) -band 1) { $q = Add-EdPoint $q $P }
        }
    }
    return , $q
}

# The point the 32 bytes $B encode (RFC 8032 section 5.1.3), strictly: y below p, and x = 0 never with its sign bit set; $null if
# they encode none.
function Get-EdPoint([byte[]]$B) {
    if ($B.Length -ne 32) { return $null }
    $sign = ($B[31] -shr 7) -band 1
    $yb = [byte[]]$B.Clone()
    $yb[31] = $yb[31] -band 0x7f
    $y = Get-EdNumber $yb
    if ($y.CompareTo($script:EdP) -ge 0) { return $null }
    $yy = Get-EdMul $y $y
    $u = Get-EdSub $yy ([bigint]::One)
    $v = Get-EdAdd (Get-EdMul $script:EdD $yy) ([bigint]::One)
    $v3 = Get-EdMul (Get-EdMul $v $v) $v
    $v7 = Get-EdMul (Get-EdMul $v3 $v3) $v
    $e = [bigint]::Divide([bigint]::Subtract($script:EdP, 5), 8)
    $x = Get-EdMul (Get-EdMul $u $v3) (Get-EdPow (Get-EdMul $u $v7) $e)
    $vxx = Get-EdMul $v (Get-EdMul $x $x)
    if (-not $vxx.Equals($u)) {
        if (-not $vxx.Equals((Get-EdSub ([bigint]::Zero) $u))) { return $null }
        $x = Get-EdMul $x $script:EdI
    }
    if ($x.IsZero -and $sign -eq 1) { return $null }
    $odd = 1
    if ($x.IsEven) { $odd = 0 }
    if ($odd -ne $sign) { $x = Get-EdSub ([bigint]::Zero) $x }
    return , @($x, $y, [bigint]::One, (Get-EdMul $x $y))
}

# Whether $P is of small order (1, 2, 4 or 8): [8]P is the identity, the one point with X = 0 a multiple of 8 can be.
function Test-EdSmallOrder($P) {
    $q = $P
    for ($i = 0; $i -lt 3; $i++) { $q = Add-EdPoint $q $q }
    return $q[0].IsZero
}

function Get-EdBytes([string]$Hex) {
    if ($Hex -cnotmatch '^([0-9a-f]{2})*\z') { return $null }
    $out = New-Object byte[] ($Hex.Length / 2)
    for ($i = 0; $i -lt $out.Length; $i++) { $out[$i] = [Convert]::ToByte($Hex.Substring(2 * $i, 2), 16) }
    return , $out
}

$script:EdBase = $null

# Whether the Ed25519 signature $Sig (64 bytes) by the key $Key (32 bytes) holds on the bytes $Message: S below L, A and R decoded
# strictly and neither of small order (as verify_strict), then [S]B = R + [k]A, k = SHA-512(R || A || M) mod L.
function Test-EdSignature([byte[]]$Key, [byte[]]$Sig, [byte[]]$Message) {
    if ($null -eq $Key -or $null -eq $Sig -or $null -eq $Message -or $Key.Length -ne 32 -or $Sig.Length -ne 64) { return $false }
    if ($null -eq $script:EdBase) {
        $by = Get-EdMul ([bigint]::new(4)) (Get-EdPow ([bigint]::new(5)) ([bigint]::Subtract($script:EdP, 2)))
        $script:EdBase = Get-EdPoint (Get-EdBytes '5866666666666666666666666666666666666666666666666666666666666666')
        if ($null -eq $script:EdBase -or -not $script:EdBase[1].Equals($by)) { return $false }
    }
    $a = Get-EdPoint $Key
    $rBytes = [byte[]]$Sig[0..31]
    $r = Get-EdPoint $rBytes
    if ($null -eq $a -or $null -eq $r) { return $false }
    if ((Test-EdSmallOrder $a) -or (Test-EdSmallOrder $r)) { return $false }
    $s = Get-EdNumber ([byte[]]$Sig[32..63])
    if ($s.CompareTo($script:EdL) -ge 0) { return $false }
    $sha = [System.Security.Cryptography.SHA512]::Create()
    try { $h = $sha.ComputeHash([byte[]]($rBytes + $Key + $Message)) } finally { $sha.Dispose() }
    $k = [bigint]::Remainder((Get-EdNumber $h), $script:EdL)
    $left = Get-EdMultiple $s $script:EdBase
    $right = Add-EdPoint $r (Get-EdMultiple $k $a)
    return (Get-EdMul $left[0] $right[2]).Equals((Get-EdMul $right[0] $left[2])) -and (Get-EdMul $left[1] $right[2]).Equals((Get-EdMul $right[1] $left[2]))
}

# Whether the check above tells a signature that holds from ones that do not, on RFC 8032's TEST 2 (section 7.1, the message "r"):
# it takes the signature, and refuses it with S changed, with S + L for S (the point equation still holds there: only the S < L rule
# refuses it) and with the message changed. Run before any list is trusted to it.
function Test-EdKnowsAnswer {
    $key = Get-EdBytes '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c'
    $sig = '92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00'
    $sPlusL = '92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69daf52db7415978abc61b2c2eb6aeebfca0387b2eaeb4302aeeb00d291612bb0c10'
    $r = [byte[]]@(0x72)
    if (-not (Test-EdSignature $key (Get-EdBytes $sig) $r)) { return $false }
    if (Test-EdSignature $key (Get-EdBytes ($sig.Substring(0, 126) + '01')) $r) { return $false }
    if (Test-EdSignature $key (Get-EdBytes $sPlusL) $r) { return $false }
    return -not (Test-EdSignature $key (Get-EdBytes $sig) ([byte[]]@(0x73)))
}

# --- The release list ---

# The program's release list's first line and its folder on the release host (release::Program's), from $NotArbProgram; $null for
# a name this script does not know.
function Get-NotArbHeader {
    switch -CaseSensitive ($script:NotArbProgram) {
        'notarb' { return 'notarb-release-v2' }
        'notarb-link' { return 'notarb-link-release-v1' }
    }
    return $null
}

function Get-NotArbProgramBase {
    switch -CaseSensitive ($script:NotArbProgram) {
        'notarb' { return 'release/v2' }
        'notarb-link' { return 'release/link/v1' }
    }
    return $null
}

# Whether $N is a seq as notarb writes one: decimal, no leading zero, 1 to 20 digits.
function Test-NotArbSeq([string]$N) {
    return $N -cmatch '^[1-9][0-9]{0,19}\z'
}

# Whether the seq $A is at least the seq $B, both checked seqs (compared by length, then as text: no number type loses digits).
function Test-NotArbSeqAtLeast([string]$A, [string]$B) {
    if ($A.Length -ne $B.Length) { return $A.Length -gt $B.Length }
    return [string]::CompareOrdinal($A, $B) -ge 0
}

# The seq recorded in the file $Path as notarb's swap::installed_seq reads it: the seq and one LF, nothing else; $null if it is not.
function Get-NotArbInstalledSeq([string]$Path) {
    $b = [System.IO.File]::ReadAllBytes($Path)
    if ($b.Length -lt 2 -or $b[$b.Length - 1] -ne 10) { return $null }
    $n = [System.Text.Encoding]::ASCII.GetString($b, 0, $b.Length - 1)
    if (-not (Test-NotArbSeq $n)) { return $null }
    return $n
}

# The release list's bytes $Bytes checked as notarb checks them, against the key $KeyHex: plain text in one form (printable ASCII
# and LF, ending in LF), the last line `sig <128 hex>`, the key's signature on every line above it, the program's first line. Returns
# the signed lines, the only text of the list read after this; throws why it refuses.
function Get-NotArbCheckedList([byte[]]$Bytes, [string]$KeyHex) {
    if ($Bytes.Length -gt $script:NotArbMaxManifest) { Stop-NotArb 'the release list is larger than any real one' }
    if ($Bytes.Length -eq 0 -or $Bytes[$Bytes.Length - 1] -ne 10) { Stop-NotArb 'the release list is not plain text in its one canonical form' }
    foreach ($c in $Bytes) {
        if ($c -ne 10 -and ($c -lt 0x20 -or $c -gt 0x7e)) { Stop-NotArb 'the release list is not plain text in its one canonical form' }
    }
    $text = [System.Text.Encoding]::ASCII.GetString($Bytes)
    $cut = -1
    if ($text.Length -ge 2) { $cut = $text.LastIndexOf("`n", $text.Length - 2) }
    if ($cut -lt 0) { Stop-NotArb "the release list's last line is not its signature" }
    $sigLine = $text.Substring($cut + 1, $text.Length - $cut - 2)
    if ($sigLine -cnotmatch '^sig ([0-9a-f]{128})\z') { Stop-NotArb "the release list's last line is not its signature" }
    $signed = $text.Substring(0, $cut + 1)
    $key = Get-EdBytes $KeyHex
    if ($null -eq $key -or -not (Test-EdSignature $key (Get-EdBytes $Matches[1]) ([System.Text.Encoding]::ASCII.GetBytes($signed)))) {
        Stop-NotArb "the release list's signature does not hold"
    }
    $lines = $signed.Substring(0, $signed.Length - 1).Split("`n")
    if ($lines[0] -cne (Get-NotArbHeader)) { Stop-NotArb "not $($script:NotArbProgram)'s release list of this format" }
    return , $lines
}

# The release list's version, from its signed lines: X.Y.Z, X.Y.Z-alpha.N or X.Y.Z-beta.N; $null if there is none.
function Get-NotArbListVersion([string[]]$Lines) {
    if ($Lines.Length -gt 2 -and $Lines[2] -cmatch '^version ([0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta)\.[1-9][0-9]*)?)\z') { return $Matches[1] }
    return $null
}

# The release list's channel (stable or test), or $null.
function Get-NotArbListChannel([string[]]$Lines) {
    if ($Lines.Length -gt 3 -and $Lines[3] -cmatch '^channel (stable|test)\z') { return $Matches[1] }
    return $null
}

# The release list's seq, or $null.
function Get-NotArbListSeq([string[]]$Lines) {
    if ($Lines.Length -gt 1 -and $Lines[1] -cmatch '^seq ([0-9]+)\z' -and (Test-NotArbSeq $Matches[1])) { return $Matches[1] }
    return $null
}

# Windows x86-64's v1 build in the signed lines: @(size, sha256); $null if the list has none. Always v1, the floor every x86-64 CPU
# runs: Windows PowerShell 5.1 cannot tell a v3 CPU exactly (BMI, FMA, LZCNT, MOVBE), and a wrong guess is a build that crashes. The
# v3 build is installed by notarb's own update, which detects the level exactly, from the next release on (#5).
function Get-NotArbWindowsBuild([string[]]$Lines) {
    foreach ($l in $Lines) {
        if ($l -cmatch '^file windows x86_64 v1 ([0-9]{1,15}) ([0-9a-f]{64})\z') { return , @([int64]$Matches[1], $Matches[2]) }
    }
    return $null
}

# --- The machine ---

# SETTING: ours, as install.sh's curl --max-time 300: a whole download, from its request to its last byte
$NotArbDownloadMs = 300000
# SETTING: ours: the longest one read waits, so a host that trickles is stopped within this of the whole download's deadline
$NotArbReadMs = 30000

# $Url into the file $Out: https only, TLS 1.2, no redirect followed, an HTTP error is a failure, and a body past $Max bytes or past
# the download's deadline is a failure, stopped as it arrives.
function Get-NotArbUrl([string]$Url, [string]$Out, [int64]$Max) {
    if (-not $Url.StartsWith('https://')) { Stop-NotArb "$Url is not https" }
    # TLS 1.2 alone, never 1.0 or 1.1 whatever this machine offers (a TLS 1.3 bit can fail on a Windows 10 whose system lacks it)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $req = [System.Net.WebRequest]::Create($Url)
    $req.AllowAutoRedirect = $false
    $req.Timeout = $script:NotArbDownloadMs
    $req.ReadWriteTimeout = $script:NotArbReadMs
    $resp = $req.GetResponse()
    try {
        if ([int]$resp.StatusCode -ne 200) { Stop-NotArb "$Url answered $([int]$resp.StatusCode)" }
        Save-NotArbBody $resp.GetResponseStream() $Out $Max $Url $clock
    } finally { $resp.Dispose() }
}

# The body $In into the new file $Out; past $Max bytes, or once $Clock passes the download's deadline, a failure as it arrives.
function Save-NotArbBody([System.IO.Stream]$In, [string]$Out, [int64]$Max, [string]$Url, [System.Diagnostics.Stopwatch]$Clock) {
    $file = [System.IO.File]::Open($Out, [System.IO.FileMode]::CreateNew)
    try {
        $buf = New-Object byte[] 65536
        $total = [int64]0
        while (($n = $In.Read($buf, 0, $buf.Length)) -gt 0) {
            $total += $n
            if ($total -gt $Max) { Stop-NotArb "$Url sent more than $Max bytes" }
            if ($Clock.ElapsedMilliseconds -gt $script:NotArbDownloadMs) { Stop-NotArb "$Url took longer than $($script:NotArbDownloadMs / 1000) s" }
            $file.Write($buf, 0, $n)
        }
    } finally { $file.Dispose() }
}

function Test-NotArbWindows {
    return [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
}

# ~\.notarb\bin on the user's PATH (HKCU), once.
function Add-NotArbPath([string]$Bin) {
    $path = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($null -eq $path) { $path = '' }
    if (($path.Split(';') | Where-Object { $_ -eq $Bin }).Count -eq 0) {
        [Environment]::SetEnvironmentVariable('Path', (($path.TrimEnd(';') + ';' + $Bin).TrimStart(';')), 'User')
    }
}

# Runs the notarb at $Exe with the words $Words: its exit code and standard output; what it says on stderr goes to this window.
function Invoke-NotArb([string]$Exe, [string[]]$Words) {
    # Windows PowerShell 5.1 turns a native program's stderr into errors, which 'Stop' would end the install on
    $ErrorActionPreference = 'Continue'
    $out = & $Exe @Words | Out-String
    return , @($LASTEXITCODE, $out)
}

# The bytes $Bytes in a new file $Path, on the disk before this returns (a crash never leaves a name over bytes that never landed).
function Write-NotArbFile([string]$Path, [byte[]]$Bytes) {
    $f = [System.IO.File]::Open($Path, [System.IO.FileMode]::CreateNew)
    try {
        $f.Write($Bytes, 0, $Bytes.Length)
        $f.Flush($true)
    } finally { $f.Dispose() }
}

# The floor of the build whose `version` line is $Line (D14): the test floor for a pre-release, which follows the test channel, else
# the stable one, or the test one where this copy knows no stable release; $null for another program's line or a copy with no floor.
function Get-NotArbFloorFor([string]$Line) {
    if ($Line -cnotmatch ('^' + [regex]::Escape($script:NotArbProgram) + ' ([^ ]+) ')) { return $null }
    $want = $script:NotArbMinSeq
    if ($Matches[1] -cmatch '-(alpha|beta)\.' -or $want -ceq '') { $want = $script:NotArbMinTestSeq }
    if (-not (Test-NotArbSeq $want)) { return $null }
    return $want
}

function Install-NotArb {
    $ErrorActionPreference = 'Stop'
    $prog = $script:NotArbProgram
    $base = Get-NotArbProgramBase
    if ($null -eq $base) { Stop-NotArb ('this copy of the installer names no program it installs: install with ' + $script:NotArbInstallAt + '/windows') }
    $usage = 'usage: install.ps1 [-Login CODE]   (-Login: then log this server in with the code notarb.com''s Add Server window shows)'
    if ($prog -cne 'notarb') { $usage = 'usage: link.ps1   (it takes no words)' }
    $words = @($args)
    $channel = 'stable'
    if ($script:NotArbMinSeq -ceq '') { $channel = 'test' }
    if ($words.Count -gt 0 -and ($words[0] -eq '-Test' -or $words[0] -eq '--test')) {
        $channel = 'test'
        $words = @($words | Select-Object -Skip 1)
    }
    $code = ''
    # never repeated: the line may hold a secret pasted by mistake
    if ($prog -ceq 'notarb' -and $words.Count -eq 2 -and ($words[0] -eq '-Login' -or $words[0] -eq '--login') -and $words[1] -cmatch '^[^-]') {
        $code = [string]$words[1]
    } elseif ($words.Count -ne 0) {
        Stop-NotArb $usage
    }
    if ($channel -eq 'test') {
        $floor = $script:NotArbMinTestSeq
        $list = "$script:NotArbBase/$base/test/manifest"
    } else {
        $floor = $script:NotArbMinSeq
        $list = "$script:NotArbBase/$base/manifest"
    }
    if (-not ((Test-NotArbSeq $script:NotArbMinTestSeq) -and (Test-NotArbSeq $floor))) { Stop-NotArb ('this copy of the installer was not published by NotArb''s release tool: install with ' + $script:NotArbInstallAt + '/windows') }
    if (-not (Test-NotArbWindows)) { Stop-NotArb 'this installer is for Windows (on macOS and Linux: install.sh)' }
    if (-not [Environment]::Is64BitOperatingSystem) { Stop-NotArb "$prog is built for 64-bit Windows only" }
    $arch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE')
    $wow = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITEW6432')
    if ($wow) { $arch = $wow }
    if ($arch -and $arch -ne 'AMD64') { Stop-NotArb "no $prog build for a $arch CPU on Windows" }
    if (-not (Test-EdKnowsAnswer)) { Stop-NotArb 'this machine''s Ed25519 check does not give RFC 8032''s known answer: nothing was fetched' }

    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('notarb-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        try { Get-NotArbUrl $list (Join-Path $tmp 'manifest') $script:NotArbMaxManifest } catch { Stop-NotArb "could not fetch the release list from $script:NotArbBase ($($_.Exception.Message))" }
        try { $lines = Get-NotArbCheckedList ([System.IO.File]::ReadAllBytes((Join-Path $tmp 'manifest'))) $script:NotArbPublishKey } catch {
            Write-NotArb $_.Exception.Message.Replace('notarb install: ', '')
            Stop-NotArb "the release list from $script:NotArbBase was refused: nothing was downloaded, run or installed"
        }
        $version = Get-NotArbListVersion $lines
        if ($null -eq $version) { Stop-NotArb 'the release list names no version' }
        if ((Get-NotArbListChannel $lines) -cne $channel) { Stop-NotArb "the release list from $script:NotArbBase is not the $channel channel's: nothing was downloaded, run or installed" }
        $seq = Get-NotArbListSeq $lines
        if ($null -eq $seq) { Stop-NotArb 'the release list names no seq' }
        if (-not (Test-NotArbSeqAtLeast $seq $floor)) {
            Stop-NotArb "the release list from $script:NotArbBase is release $seq, older than release $floor this installer knows of: nothing was downloaded, run or installed (if that release came out in the last minutes, run this again shortly)"
        }
        if (-not $env:USERPROFILE) { Stop-NotArb 'USERPROFILE is not set: no folder to install in' }
        $bin = Join-Path (Join-Path $env:USERPROFILE '.notarb') 'bin'
        $exe = Join-Path $bin "$prog.exe"
        $seqFile = Join-Path $bin "$prog.seq"
        if (Test-Path -LiteralPath $seqFile) {
            $had = Get-NotArbInstalledSeq $seqFile
            if ($null -eq $had) { Stop-NotArb "$seqFile is damaged: remove it, then run this again" }
            if (-not (Test-NotArbSeqAtLeast $seq $had)) { Stop-NotArb "the release list from $script:NotArbBase is release $seq, older than release $had installed here: nothing was downloaded, run or installed" }
        }
        $build = Get-NotArbWindowsBuild $lines
        if ($null -eq $build) { Stop-NotArb "$prog $version has no build for Windows x86_64" }
        $size = $build[0]
        $sha = $build[1]
        $name = "$prog-windows-x86_64-v1.exe"

        if ($code -and (Test-Path -LiteralPath $exe)) {
            if ((Get-FileHash -Algorithm SHA256 -LiteralPath $exe).Hash.ToLowerInvariant() -eq $sha) {
                Write-NotArb "notarb $version is installed here already"
            } else {
                Write-NotArb 'updating the notarb installed here'
                $ran = Invoke-NotArb $exe @('update')
                if ($ran[0] -ne 0) { Stop-NotArb 'the notarb installed here did not update: not logged in' }
                # its update fetched the list again and held it to its own record alone; the host could answer that fetch with an older list
                $ran = Invoke-NotArb $exe @('version')
                $want = Get-NotArbFloorFor ($ran[1].Trim())
                if ($null -eq $want) { Stop-NotArb 'the notarb installed here is not one this installer knows a release of: not logged in' }
                $now = $null
                if (Test-Path -LiteralPath $seqFile) { $now = Get-NotArbInstalledSeq $seqFile }
                if ($null -eq $now) { Stop-NotArb 'the notarb installed here did not record the release it is: not logged in' }
                if (-not (Test-NotArbSeqAtLeast $now $want)) { Stop-NotArb "the notarb installed here is release $now, older than release $want this installer knows of: not logged in (if that release came out in the last minutes, run this again shortly)" }
            }
            Invoke-NotArbLogin $exe $code
            return
        }

        Write-NotArb "downloading $prog $version for Windows x86_64"
        $got = Join-Path $tmp "$prog.exe"
        # the path is made from the signed seq and version (release::Program::build_path): one URL is one set of bytes forever (#31)
        try { Get-NotArbUrl "$script:NotArbBase/$base/$version/$seq/$name" $got $size } catch { Stop-NotArb "could not fetch $name ($($_.Exception.Message))" }
        if ((Get-Item -LiteralPath $got).Length -ne $size) { Stop-NotArb "$name is not the size the release list says" }
        if ((Get-FileHash -Algorithm SHA256 -LiteralPath $got).Hash.ToLowerInvariant() -ne $sha) { Stop-NotArb "$name is not the build the release list names" }
        $ran = Invoke-NotArb $got @('version')
        if ($ran[0] -ne 0 -or -not $ran[1].StartsWith("$prog $version ")) { Stop-NotArb "the downloaded build is not $prog $version" }
        $ran = Invoke-NotArb $got @('update', '--check', '--from', $script:NotArbBase)
        if ($ran[0] -ne 0) { Stop-NotArb "$prog refused the release list: nothing was installed" }

        New-Item -ItemType Directory -Force -Path $bin | Out-Null
        # written beside the program under a name of its own, then put in place by renames: a running .exe can be renamed, not
        # written over (Windows), and is kept as <program>.old.exe, the name the program's own update keeps it under (update::swap)
        $part = Join-Path $bin (".$prog." + [Guid]::NewGuid().ToString('N') + '.exe')
        $seqPart = Join-Path $bin (".$prog." + [Guid]::NewGuid().ToString('N') + '.seq')
        $old = Join-Path $bin "$prog.old.exe"
        try {
            Write-NotArbFile $part ([System.IO.File]::ReadAllBytes($got))
            Write-NotArbFile $seqPart ([System.Text.Encoding]::ASCII.GetBytes("$seq`n"))
        } catch {
            Remove-Item -LiteralPath $part, $seqPart -Force -ErrorAction SilentlyContinue
            Stop-NotArb "could not write $prog $version in ${bin}: nothing was installed"
        }
        if (Test-Path -LiteralPath $exe) {
            try {
                if (Test-Path -LiteralPath $old) { [System.IO.File]::Delete($old) }
                [System.IO.File]::Move($exe, $old)
            } catch {
                Remove-Item -LiteralPath $part, $seqPart -Force -ErrorAction SilentlyContinue
                Stop-NotArb "could not move the $prog in $bin aside (is an older $prog still running?): the $prog there is unchanged"
            }
        }
        try { [System.IO.File]::Move($part, $exe) } catch {
            if (Test-Path -LiteralPath $old) { [System.IO.File]::Move($old, $exe) }
            Remove-Item -LiteralPath $part, $seqPart -Force -ErrorAction SilentlyContinue
            Stop-NotArb "could not put $prog $version in place in ${bin}: the $prog there is unchanged"
        }
        # the binary first: a seq above the build in place would hold its own release back from it
        try {
            # [NullString]: PowerShell passes $null to a .NET string as ""
            if (Test-Path -LiteralPath $seqFile) { [System.IO.File]::Replace($seqPart, $seqFile, [NullString]::Value) } else { [System.IO.File]::Move($seqPart, $seqFile) }
        } catch {
            Remove-Item -LiteralPath $seqPart -Force -ErrorAction SilentlyContinue
            Stop-NotArb "$prog $version is installed, but its release could not be recorded in $seqFile"
        }
        Add-NotArbPath $bin
        Write-NotArb "installed $exe (use that full path in scheduled tasks and services)"
        Write-NotArb "open a new terminal for $prog to be on your PATH"
        if ($code) { Invoke-NotArbLogin $exe $code }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# `notarb login CODE` with the notarb at $Exe, at this console: the account it names and its [y/N] question reach the user only while
# its output and every caller's up to the script's last line are never collected ($x = ..., a pipe), which would hand it a pipe (#109)
function Invoke-NotArbLogin([string]$Exe, [string]$Code) {
    & $Exe login $Code
    if ($LASTEXITCODE -ne 0) { Stop-NotArb "notarb login ended with exit code $LASTEXITCODE" }
}

if ($env:NOTARB_INSTALL_TEST -ne '1') {
    Install-NotArb @args
}
