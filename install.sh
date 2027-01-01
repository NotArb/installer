#!/bin/sh
# NotArb's installer for macOS and Linux:
#   curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL $NOTARB_INSTALL_AT/unix | sh
#
# What a first install trusts (docs/threats.md T1, D10): this script, as the site served it, and nothing it downloads before
# that is checked. The release list is taken only once its signature holds against NOTARB_PUBLISH_KEY below (the publish key
# compiled into notarb). Only then is the build checked against its line in the list (size and sha256), and only then run:
# `notarb version`, then `notarb update --check`, which checks the list again with the binary's own code. The Ed25519 check is
# OpenSSL 3's, else Perl's (Digest::SHA and Math::BigInt, in macOS's own Perl) below; either must first tell RFC 8032's known
# answer from a broken one. A machine with neither installs nothing.
#
# A first install also refuses a list older than the newest release this copy knows of (NOTARB_MIN_SEQ, written in by the release
# tool) or than one this machine already installed, and records the list's seq for notarb's own updates (D14, T3). A notarb that
# --login has update itself is held to the same floor before it logs in.
#
# Nothing runs until the last line calls main: a download cut short defines functions at most, and runs nothing (T13).
#
# With --switch (`... | sh -s -- --switch`, Linux), the checked build is not installed in ~/.notarb: it switches the Java NotArb
# running on this machine to itself (`notarb switch-from-java`, notarb-pub #54), or refuses and changes nothing. The Java NotArb is kept
# beside it only until the new one is connected: then its own files are removed, and there is no way back (#310).
#
# Which release: the newest of main, the version everyone is on (main.txt). `--<name>` first (`--test`) asks for the one
# of that name instead, where there is one, and this machine follows it from then on (notarb.track; notarb-pub #168, #169). A list is
# taken only as the one it says it is, and one that cannot be fetched or fails a check ends the install: there is no other to fall back
# to, or whoever is between here and the host could choose (threats.md D14).
#
# Where from (#168): the public repository NotArb/installer on GitHub, whose newest lists are files of it and whose programs are its
# releases'. GitHub answers both with a redirect, followed over https alone and a few times at most; where the bytes came from proves
# nothing, the signature and the hashes do. The lists are read at the repository's newest commit, which GitHub names uncached, so a
# release is seen as soon as it is out; where it does not name one, at the branch, a copy up to 5 minutes old.
#
# With --login CODE (`... | sh -s -- --login CODE`, the line notarb.com's Add Server window shows), NotArb is installed, then
# `notarb login CODE` logs this server in and starts it (notarb-pub #77). Where this very build is installed already, no build is
# downloaded; where an older one is, it updates itself (`notarb update`, its own checked path), then logs in. Not with --switch.
# With --details, anywhere on the line, it also says what it leaves out: the build, where it went, what was compared.
# On a machine that has the Java NotArb, not switched, neither line installs anything: the checked build is asked first
# (`notarb login --check`), and says how to switch that one (#162, #165).

# SETTING: the public repository releases are published in, set here alone: notarb's update::DEFAULT_FROM is this line, read at its
# build (the operator, 2026-12-21, #168)
NOTARB_BASE="https://github.com/NotArb/installer"
# SETTING: its branch, set here alone (release::BRANCH is this line)
NOTARB_BRANCH="master"
# SETTING: ours (#168): a list and a build are each one redirect away on GitHub; two more are followed, should it add one
NOTARB_HOPS=3
# SETTING: words that are options here or of `notarb update`, so no track's name (release::Track), set here alone
NOTARB_OPTION_WORDS="check details from help link login switch version yes"
# SETTING: the address people and AIs install from, set here alone: every text of NotArb's that gives it reads this line at its build
# (release::INSTALL_AT, notarb-pub #158). /unix is this script and /windows install.ps1: each one redirect to its file in NOTARB_BASE
NOTARB_INSTALL_AT="https://install.notarb.com"
# the one line that moves a server from the Java NotArb: the line above in this script's header, with --switch (notarb-pub #244, #247)
NOTARB_SWITCH_LINE="curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL $NOTARB_INSTALL_AT/unix | sh -s -- --switch"
# SETTING: the operator's publish key, the one key a release list is checked against: notarb's release::PUBLISH_KEY
# is read from this line; signer/publish-key.sh changes it (notarb-pub #136)
NOTARB_PUBLISH_KEY=091ba50850d2f3afc265ce630b24971511df7b394fa954a11a879dac79ad62aa
# STEP: the seq of notarb's newest main version when this copy was published, written in by `cargo xtask release` (its
# <out>/raw/master/install.sh is the copy published). Empty here, in the repository: a copy without its floor installs nothing (D14,
# notarb-pub #25)
NOTARB_MIN_SEQ=13
# LIMIT: release::MAX_MANIFEST, the largest release list notarb accepts
NOTARB_MAX_MANIFEST=65536
# LIMIT: the oldest glibc the Linux builds start on (Debian 9's, notarb-pub #135): the one builder/Dockerfile links them against, and
# release-build.sh, which reads this line, refuses a build needing a newer one
NOTARB_MIN_GLIBC=2.24
NOTARB_MARK="# added by the NotArb installer"

# One line of the screen, or an empty one; all of it goes to stderr.
say() {
    printf '%s\n' "${1:+  $1}" >&2
}

# The end of the screen: at a terminal, the empty line before the prompt comes back, as notarb's own.
last() {
    [ ! -t 2 ] || say ""
}

# A step that is done: a tick where this terminal shows UTF-8, else "ok"; green at a terminal, unless NO_COLOR is set. The same as notarb's
# own (screen.rs).
ticked() {
    mark=ok
    if [ -t 2 ]; then
        case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]-8* | *[Uu][Tt][Ff]8*) mark="✓" ;; esac
        [ "$mark" = ok ] || [ -n "${NO_COLOR:-}" ] || [ "${TERM:-}" = dumb ] || mark=$(printf '\033[32m%s\033[0m' "$mark")
    fi
    say "$mark $1"
}

# A step while it runs: one line, rewritten in place, at a terminal alone. A step that fails stays above what `die` says.
step() {
    [ -t 2 ] && [ "${TERM:-dumb}" != dumb ] || return 0
    printf '\r\033[K  %s' "$1" >&2
    stepped=1
}
# $1: what ends the line of the step; without it the line is cleared
unstep() {
    [ -z "${stepped:-}" ] || printf '%b' "${1:-\\r\\033[K}" >&2
    stepped=""
}

# Ends the install: what went wrong, what to do, and the technical reason last.
die() {
    unstep '\n'
    for part_ in "$1" "${2:-}" "${3:+Details: $3}"; do
        [ -n "$part_" ] || continue
        say ""
        printf '%s\n' "$part_" | sed 's/^./  &/' >&2
    done
    last
    exit 1
}

# A download that failed a check. $1: the sentence's end; $2: the reason; $3: what to do, when it is not the usual.
refuse() {
    die "The download was refused: $1.
Nothing was installed." "${3:-Try again later. If it is refused again, do not install it by hand.}" "$2"
}

# The OS's name in the release list, from `uname -s`.
os_from_uname() {
    case "$1" in
        Linux) echo linux ;;
        Darwin) echo macos ;;
        *) return 1 ;;
    esac
}

# The CPU's name in the release list. On macOS, the second argument is `sysctl -n hw.optional.arm64`: under Rosetta, uname -m
# says x86_64 on an arm64 Mac, which runs the arm64 build natively.
arch_from_uname() {
    if [ "${2:-}" = 1 ]; then
        echo aarch64
        return 0
    fi
    case "$1" in
        x86_64 | amd64) echo x86_64 ;;
        aarch64 | arm64) echo aarch64 ;;
        *) return 1 ;;
    esac
}

# macOS's sysctl feature names (machdep.cpu.features, leaf7_features, extfeatures) in Linux's /proc/cpuinfo spelling.
mac_flags() {
    tr '[:upper:]' '[:lower:]' | tr '[:blank:]' '\n' | sed -e 's/^sse3$/pni/' -e 's/^sse4\.1$/sse4_1/' -e 's/^sse4\.2$/sse4_2/' \
        -e 's/^avx1\.0$/avx/' -e 's/^lzcnt$/abm/' | tr '\n' ' '
}

# The x86-64 level (1-4) a CPU with these /proc/cpuinfo flags supports: each level needs all of its own and every level's below.
# The sets are crates/update/src/cpu.rs's, so this script and the binary pick the same build (pni is SSE3, abm is LZCNT).
x86_level() {
    flags=" $1 "
    level=1
    for set in "cx16 popcnt pni ssse3 sse4_1 sse4_2" \
        "avx avx2 bmi1 bmi2 f16c fma abm movbe xsave" \
        "avx512f avx512bw avx512cd avx512dq avx512vl"; do
        for f in $set; do
            case "$flags" in
                *" $f "*) ;;
                *)
                    echo "$level"
                    return 0
                    ;;
            esac
        done
        level=$((level + 1))
    done
    echo "$level"
}

# The release list's version, if its third line is `version X.Y.Z` or a pre-release of it, X.Y.Z-alpha.N or X.Y.Z-beta.N; $1 is its
# signed lines (check_list).
manifest_version() {
    sed -n '3s/^version \([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$/\1/p
3s/^version \([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*-alpha\.[1-9][0-9]*\)$/\1/p
3s/^version \([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*-beta\.[1-9][0-9]*\)$/\1/p' "$1"
}

# The track the release list is of, if its fourth line is `track <name>`; $1 is its signed lines (check_list).
manifest_track() {
    sed -n '4s/^track \([a-z][a-z0-9-]*\)$/\1/p' "$1"
}

# Whether $1 is a track's name (release::Track::parse): lowercase letters, digits and -, a letter first, 20 at most, and no option's word.
is_track() {
    case " $NOTARB_OPTION_WORDS " in *" $1 "*) return 1 ;; esac
    case "$1" in
        [!abcdefghijklmnopqrstuvwxyz]* | *[!abcdefghijklmnopqrstuvwxyz0123456789-]* | ?????????????????????* | "") return 1 ;;
    esac
}

# The release list's seq, if its second line is `seq N`; $1 is its signed lines (check_list).
manifest_seq() {
    sed -n '2s/^seq \([0-9][0-9]*\)$/\1/p' "$1"
}

# Whether $1 is a seq as notarb writes one: decimal, no leading zero, from 1 to 20 digits (u64).
is_seq() {
    case "$1" in
        "" | 0* | *[!0-9]*) return 1 ;;
    esac
    [ "${#1}" -le 20 ]
}

# Whether the seq $1 is at least the seq $2, compared as decimals of any length (sh and awk numbers lose digits past 2^53).
seq_at_least() {
    LC_ALL=C awk -v a="$1" -v b="$2" 'BEGIN { exit !(length(a) > length(b) || (length(a) == length(b) && (a "") >= (b ""))) }'
}

# The seq recorded in the file $1, as notarb's swap::installed_seq reads it: the seq and one LF, nothing else. Fails if it is not.
seq_in() {
    n=$(cat "$1") || return 1
    is_seq "$n" && [ "$(wc -c <"$1" | tr -d ' ')" = $((${#n} + 1)) ] && [ "$(tail -c 1 "$1" | od -An -tx1 | tr -d ' \n')" = 0a ] || return 1
    echo "$n"
}

# "level size sha256" of this machine's build in the release list's signed lines $1: its OS and CPU and, on x86-64, the highest level listed at
# or below the CPU's ($4). Fails if there is none.
pick_line() {
    awk -v os="$2" -v arch="$3" -v cpu="${4:-0}" '
        $1 == "file" && $2 == os && $3 == arch && NF == 6 && $5 ~ /^[0-9]+$/ && $6 ~ /^[0-9a-f]+$/ && length($6) == 64 {
            if (arch == "aarch64" && $4 == "-") { best = 0; line = $4 " " $5 " " $6 }
            else if (arch == "x86_64" && $4 ~ /^v[1-4]$/) {
                n = substr($4, 2) + 0
                if (n <= cpu && n > best) { best = n; line = $4 " " $5 " " $6 }
            }
        }
        END { if (line == "") exit 1; print line }
    ' "$1"
}

# The build's file name: the same as notarb's own update::file_path makes, notarb-<os>-<arch>[-v<level>].
build_name() {
    if [ "$3" = - ]; then
        echo "notarb-$1-$2"
    else
        echo "notarb-$1-$2-$3"
    fi
}

# The bytes of the lowercase hex $1, on stdout.
unhex() {
    case "$1" in
        "" | *[!0-9a-f]*) return 1 ;;
    esac
    [ $((${#1} % 2)) = 0 ] || return 1
    # shellcheck disable=SC2059 # the format is octal escapes made just here from checked hex, and nothing else
    printf "$(printf '%s' "$1" | awk '{ for (i = 1; i < length($0); i += 2) printf "\\%03o", (index("0123456789abcdef", substr($0, i, 1)) - 1) * 16 + index("0123456789abcdef", substr($0, i + 1, 1)) - 1 }')"
}

# Whether the Ed25519 signature $2 by the key $1 (hex both) holds on the file $3, by OpenSSL 3; $4 is a folder to work in.
verify_openssl() {
    command -v openssl >/dev/null 2>&1 || return 2
    # the DER head of an Ed25519 public key (RFC 8410), the key's 32 bytes after it
    unhex "302a300506032b6570032100$1" >"$4/key.der" && unhex "$2" >"$4/sig.bin" || return 2
    openssl pkeyutl -verify -pubin -keyform DER -inkey "$4/key.der" -rawin -in "$3" -sigfile "$4/sig.bin" >/dev/null 2>&1
}

# The same check in Perl, RFC 8032's verification (section 5.1.7) with Math::BigInt, for a machine whose OpenSSL has no Ed25519
# (macOS's LibreSSL): S below the group order, both points decoded strictly and neither of small order, then [S]B = R + [k]A.
verify_perl() {
    command -v perl >/dev/null 2>&1 || return 2
    perl - "$1" "$2" "$3" <<'PERL'
use strict;
use warnings;
eval { require Digest::SHA; require Math::BigInt; 1 } or exit 2;
my ($pubhex, $sighex, $file) = @ARGV;
open(my $fh, '<:raw', $file) or exit 2;
my $msg = do { local $/; <$fh> };
$msg = '' unless defined $msg;
close $fh;
my $p = Math::BigInt->new(2)->bpow(255)->bsub(19);
my $L = Math::BigInt->new(2)->bpow(252)->badd('27742317777372353535851937790883648493');
sub md { my $x = $_[0] % $p; return $x }
sub inv { return $_[0]->copy->bmodpow($p - 2, $p) }
my $d = md(Math::BigInt->new(-121665) * inv(Math::BigInt->new(121666)));
my $I = Math::BigInt->new(2)->bmodpow(($p - 1) / 4, $p);
sub num { return Math::BigInt->new('0x' . unpack('H*', scalar reverse $_[0])) }
sub add {
    my ($X1, $Y1, $Z1, $T1) = @{$_[0]};
    my ($X2, $Y2, $Z2, $T2) = @{$_[1]};
    my $A = md(($Y1 - $X1) * ($Y2 - $X2));
    my $B = md(($Y1 + $X1) * ($Y2 + $X2));
    my $C = md($T1 * 2 * $d * $T2);
    my $D = md($Z1 * 2 * $Z2);
    my ($E, $F, $G, $H) = ($B - $A, $D - $C, $D + $C, $B + $A);
    return [md($E * $F), md($G * $H), md($F * $G), md($E * $H)];
}
sub mul {
    my ($k, $P) = @_;
    my $Q = [Math::BigInt->new(0), Math::BigInt->new(1), Math::BigInt->new(1), Math::BigInt->new(0)];
    for my $bit (split //, substr($k->as_bin, 2)) {
        $Q = add($Q, $Q);
        $Q = add($Q, $P) if $bit;
    }
    return $Q;
}
sub point {
    my $n = num($_[0]);
    my $sign = $n->copy->brsft(255);
    my $y = $n - $sign * Math::BigInt->new(2)->bpow(255);
    return undef if $y >= $p;
    my $u = md($y * $y - 1);
    my $v = md($d * $y * $y + 1);
    my $x = md($u * $v ** 3 * ($u * $v ** 7)->bmodpow(($p - 5) / 8, $p));
    my $vxx = md($v * $x * $x);
    if ($vxx != $u) {
        return undef if $vxx != md(-$u);
        $x = md($x * $I);
    }
    return undef if $x->is_zero && $sign->is_one;
    $x = $p - $x if ($x->is_odd ? 1 : 0) != ($sign->is_one ? 1 : 0);
    return [$x, $y, Math::BigInt->new(1), md($x * $y)];
}
my ($pub, $sig) = (pack('H*', $pubhex), pack('H*', $sighex));
exit 1 unless length($pub) == 32 && length($sig) == 64;
my $A = point($pub) or exit 1;
my $R = point(substr($sig, 0, 32)) or exit 1;
# as verify_strict: neither point of small order ([8]P has x = 0 only for those)
sub small { my $Q = $_[0]; $Q = add($Q, $Q) for 1 .. 3; return $Q->[0]->is_zero }
exit 1 if small($A) || small($R);
my $S = num(substr($sig, 32));
exit 1 unless $S < $L;
my $k = num(Digest::SHA::sha512(substr($sig, 0, 32) . $pub . $msg)) % $L;
my $Bx = Math::BigInt->new('15112221349535400772501151409588531511454012693041857206046113283949847762202');
my $By = Math::BigInt->new('46316835694926478169428394003475163141307993866256225615783033603165251855960');
my $left = mul($S, [$Bx, $By, Math::BigInt->new(1), md($Bx * $By)]);
my $right = add($R, mul($k, $A));
exit(md($left->[0] * $right->[2]) == md($right->[0] * $left->[2]) && md($left->[1] * $right->[2]) == md($right->[1] * $left->[2]) ? 0 : 1);
PERL
}

# Whether the check $1 tells a signature that holds from one that does not, on RFC 8032's TEST 2 (section 7.1: the message "r"):
# it takes the signature, refuses it with S changed, and refuses it with S + L for S (the point equation still holds there: only a
# check that S is below L refuses it); $2 is a folder to work in.
knows_ed25519() {
    known_key=3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c
    known_sig=92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00
    known_s_plus_l=92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69daf52db7415978abc61b2c2eb6aeebfca0387b2eaeb4302aeeb00d291612bb0c10
    printf r >"$2/known"
    "$1" "$known_key" "$known_sig" "$2/known" "$2" || return 1
    ! "$1" "$known_key" "${known_sig%00}01" "$2/known" "$2" || return 1
    ! "$1" "$known_key" "$known_s_plus_l" "$2/known" "$2"
}

# The first Ed25519 check here that knows the answer: OpenSSL's, else Perl's; $1 is a folder to work in. Fails if none does.
pick_verifier() {
    for verifier in verify_openssl verify_perl; do
        if knows_ed25519 "$verifier" "$1"; then
            echo "$verifier"
            return 0
        fi
    done
    return 1
}

# What check_list says of a list the publish key did not sign (release::UNSIGNED).
NOTARB_UNSIGNED="the release list's signature does not hold"

# Checks the release list $1 as notarb checks it, with the Ed25519 check $2, in the folder $3: plain text in one form, the publish
# key's signature on every line above the last, the format's first line. Then its signed lines are $3/signed, the only text of the
# list read after this. Says why it refuses.
check_list() {
    if [ "$(LC_ALL=C tr -d '\n -~' <"$1" | wc -c | tr -d ' ')" != 0 ] || [ "$(tail -c 1 "$1" | od -An -tx1 | tr -d ' \n')" != 0a ]; then
        echo >&2 "the release list is not plain text in its one canonical form"
        return 1
    fi
    list_sig=$(sed -n '$s/^sig \([0-9a-f]\{128\}\)$/\1/p' "$1")
    [ -n "$list_sig" ] || {
        echo >&2 "the release list's last line is not its signature"
        return 1
    }
    sed '$d' "$1" >"$3/signed"
    "$2" "$NOTARB_PUBLISH_KEY" "$list_sig" "$3/signed" "$3" || {
        echo >&2 "$NOTARB_UNSIGNED"
        return 1
    }
    [ "$(sed -n 1p "$3/signed")" = notarb-release-v2 ] || {
        echo >&2 "not notarb's release list of this format"
        return 1
    }
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d ' ' -f 1
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | cut -d ' ' -f 1
    else
        return 1
    fi
}

# $1 into the file $2: https only, across each redirect too and NOTARB_HOPS of them at most, TLS 1.2 or later, an HTTP error is a
# failure, and a body past $3 bytes is a failure (curl stops it as it arrives, or by its declared length on a curl before 8.4: the
# size is checked again after). $4: the seconds it may take, 300 unless given.
fetch() {
    curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --max-redirs "$NOTARB_HOPS" --max-time "${4:-300}" --max-filesize "$3" -o "$2" "$1"
}

# Whether the host says there is no file at $1 (404), and nothing less than that: a failure of any other kind is not that word. $2 is a file
# to work with.
not_there() {
    code=$(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -sSL --max-redirs "$NOTARB_HOPS" --max-time 30 --max-filesize "$NOTARB_MAX_MANIFEST" -o "$2" -w '%{http_code}' "$1" 2>/dev/null) && [ "$code" = 404 ]
}

# Ends the install where $1 could not be fetched; curl's own words are in $tmp/why.
not_fetched() {
    die "NotArb could not be downloaded. Nothing was installed." "Check this machine's internet connection, then run the line again.
If GitHub is down, www.githubstatus.com says so." "$1$(sed 's/^/, /' "$tmp/why" | tr -d '\n')"
}

# The commit of NOTARB_BRANCH in the file $1, git's list of the repository's branches and tags: its one line "<4 hex: its length><40
# hex> refs/heads/<branch>" (release::newest_commit). Fails unless there is exactly one. The first line's NUL and what follows it is
# another name's.
commit_in() {
    found=$(LC_ALL=C tr '\000' '\n' <"$1" | LC_ALL=C sed -n "s|^\(0000\)\{0,1\}[0-9a-f]\{4\}\([0-9a-f]\{40\}\) refs/heads/$NOTARB_BRANCH\$|\2|p")
    [ "${#found}" = 40 ] && echo "$found"
}

# Where the lists are read: the newest commit, else the branch, said. $1 is a folder to work in.
newest_commit() {
    # LIMIT: release::MAX_REFS, a line of some 60 bytes a release; STEP: 10 s, then the branch is read
    if fetch "$NOTARB_BASE/info/refs?service=git-upload-pack" "$1/refs" 262144 10 2>/dev/null && commit_in "$1/refs"; then return 0; fi
    [ -z "${details:-}" ] || say "GitHub did not name its newest version. Its last copy is read, up to 5 minutes old."
    echo "$NOTARB_BRANCH"
}

# The rc file of the user's shell ($1, as $SHELL names it) under home $2: bash's .bash_profile if it exists, else .bashrc.
rc_file() {
    case "${1##*/}" in
        zsh) echo "$2/.zshrc" ;;
        bash)
            if [ -f "$2/.bash_profile" ]; then
                echo "$2/.bash_profile"
            else
                echo "$2/.bashrc"
            fi
            ;;
        *) echo "$2/.profile" ;;
    esac
}

# NOTARB_SWITCH_LINE for the server this script was run for: one in a folder of its own is named in it, as notarb's own switch line names it
# (switch::unswitched::switch_line)
switch_line() {
    word=${NOTARB_HOME:-}
    case "$word" in *[!A-Za-z0-9/._+-]*) word="'$(printf '%s' "$word" | sed "s/'/'\\\\''/g")'" ;; esac
    printf '%s\n' "${NOTARB_SWITCH_LINE% | *} | ${word:+NOTARB_HOME=$word }${NOTARB_SWITCH_LINE##* | }"
}

# ~/.notarb/env, and one marked line sourcing it in the shell's rc (never twice); fish gets its own conf.d file.
add_to_path() {
    home="$1"
    shell="$2"
    # shellcheck disable=SC2016 # $HOME and $PATH are for the user's shell to expand, at each start
    printf '%s\n' 'case ":$PATH:" in' '    *":$HOME/.notarb/bin:"*) ;;' '    *) export PATH="$HOME/.notarb/bin:$PATH" ;;' 'esac' \
        >"$home/.notarb/env"
    if [ "${shell##*/}" = fish ]; then
        mkdir -p "$home/.config/fish/conf.d"
        # shellcheck disable=SC2016 # for fish to expand
        printf '%s\n' "$NOTARB_MARK" 'fish_add_path -g $HOME/.notarb/bin' >"$home/.config/fish/conf.d/notarb.fish"
        echo "$home/.config/fish/conf.d/notarb.fish"
        return 0
    fi
    rc=$(rc_file "$shell" "$home")
    if ! grep -qsF "$NOTARB_MARK" "$rc"; then
        # shellcheck disable=SC2016 # for the user's shell to expand
        printf '\n. "$HOME/.notarb/env" %s\n' "$NOTARB_MARK" >>"$rc"
    fi
    echo "$rc"
}

# `notarb login CODE` with the notarb at $1, answered at the terminal where there is one (stdin is this script, under curl | sh);
# exits with its code.
log_in() {
    ran=0
    # in a subshell: a redirection that fails on `:` ends the whole shell in dash
    if (: </dev/tty) 2>/dev/null; then
        "$1" login "$2" ${details:+--details} </dev/tty || ran=$?
    else
        "$1" login "$2" ${details:+--details} || ran=$?
    fi
    exit "$ran"
}

# Whether this Linux's C library starts the builds, else why not. $1: what `getconf GNU_LIBC_VERSION` says ("glibc 2.31"; nothing
# where there is no glibc); $2: the root folder, / outside the tests. A system that tells neither glibc nor musl goes on: the build
# is run before it is installed.
libc_problem() {
    case "$1" in
        "glibc "[0-9]*.[0-9]*)
            printf '%s.%s\n' "$NOTARB_MIN_GLIBC" "${1#glibc }" | awk -F . '{ exit !($3 < $1 || ($3 == $1 && $4 < $2)) }' || return 0
            echo "This Linux is too old for NotArb. It has glibc ${1#glibc }, and NotArb needs $NOTARB_MIN_GLIBC or newer."
            ;;
        *)
            for l in "$2"lib/ld-musl-*; do
                [ -e "$l" ] || continue
                echo "NotArb does not run on this Linux. It uses musl, as Alpine does, and NotArb needs glibc."
                return 0
            done
            ;;
    esac
}

# The version of the notarb at $1, by its own word; nothing where it does not say one.
version_of() {
    "$1" version 2>/dev/null </dev/null | sed -n '1s/^notarb \([0-9][0-9A-Za-z.-]*\) .*$/\1/p'
}

main() {
    set -eu
    switch=""
    code=""
    details=""
    for word; do
        shift
        if [ "$word" = --details ]; then details=1; else set -- "$@" "$word"; fi
    done
    track="main"
    case "${1:-}" in
        --*)
            if is_track "${1#--}"; then
                track=${1#--}
                shift
            fi
            ;;
    esac
    # never repeated: the line may hold a secret pasted by mistake
    case " $* " in *" --switch "*) case " $* " in *" --login "*) die "--switch and --login do not go together. Nothing was done." "Switch first, with --switch. Then log in with: notarb login CODE" ;; esac ;;
    esac
    wrong=""
    case "$#:${1:-}" in
        0:) ;;
        1:--switch) switch=1 ;;
        2:--login)
            code=$2
            case "$code" in -* | "") wrong=1 ;; esac
            ;;
        *) wrong=1 ;;
    esac
    [ -z "$wrong" ] || die "This installer does not know those words. Nothing was done." "Copy the whole line from the Add Server window and run it again." \
        "it takes --login CODE, --switch, --test and --details"
    [ -z "$switch" ] || [ "$track" = main ] || die "The move from the Java NotArb is to the main version. Nothing was done." "Run this line, without --$track:

$(switch_line)

Then, for the $track version: notarb update --$track"
    list="$track.txt"
    # one count of numbers runs through every track, and another's newest can be below main's: this copy knows a floor for main alone
    floor=$NOTARB_MIN_SEQ
    is_seq "$floor" || die "This copy of the installer was not published by NotArb. Nothing was installed." "Install with: $NOTARB_INSTALL_AT/unix"
    command -v curl >/dev/null 2>&1 || die "This installer needs curl. Nothing was installed." "Install curl, then run the line again."
    os=$(os_from_uname "$(uname -s)") || die "This installer is for macOS and Linux. Nothing was installed." "On Windows, use the line for Windows: $NOTARB_INSTALL_AT/windows"
    arm=""
    [ "$os" = macos ] && arm=$(sysctl -n hw.optional.arm64 2>/dev/null || true)
    [ -z "$switch" ] || [ "$os" = linux ] || die "--switch is for Linux. The Java NotArb on $os cannot be switched yet. Nothing was done."
    arch=$(arch_from_uname "$(uname -m)" "$arm") || die "NotArb does not run on this processor ($(uname -m)). Nothing was installed." "It runs on 64-bit Intel, AMD and ARM."
    if [ "$os" = linux ]; then
        old=$(libc_problem "$(getconf GNU_LIBC_VERSION 2>/dev/null || true)" /)
        [ -z "$old" ] || die "$old
Nothing was installed." "Use Debian 9, Ubuntu 18.04, RHEL 8, or a newer one."
    fi
    cpu=""
    if [ "$arch" = x86_64 ]; then
        if [ "$os" = linux ]; then
            flags=$(sed -n 's/^flags[[:space:]]*: //p' /proc/cpuinfo | head -n 1)
        else
            flags=$(sysctl -n machdep.cpu.features machdep.cpu.leaf7_features machdep.cpu.extfeatures 2>/dev/null | mac_flags)
        fi
        cpu=$(x86_level "$flags")
    fi

    tmp=$(mktemp -d) || die "A folder for the download could not be made. Nothing was installed." "Free some space on this machine, then run the line again."
    chmod 700 "$tmp"
    trap 'rm -rf "$tmp"; [ -z "${part:-}" ] || rm -f "$part"' EXIT
    verifier=$(pick_verifier "$tmp") ||
        die "This machine cannot check NotArb's signature. Nothing was installed." "Install OpenSSL 3, then run the line again." \
            "an Ed25519 check is needed: OpenSSL 3, or Perl with Digest::SHA and Math::BigInt"
    step "Looking for the newest NotArb..."
    at=$(newest_commit "$tmp")
    fetch "$NOTARB_BASE/raw/$at/$list" "$tmp/manifest" "$NOTARB_MAX_MANIFEST" 2>"$tmp/why" || {
        if [ "$track" != main ] && [ "$at" != "$NOTARB_BRANCH" ] && not_there "$NOTARB_BASE/raw/$at/$list" "$tmp/none"; then
            die "There is no version called $track. Nothing was installed." "For the main version, leave out --$track."
        fi
        not_fetched "$NOTARB_BASE/raw/$at/$list"
    }
    [ "$(wc -c <"$tmp/manifest" | tr -d ' ')" -le "$NOTARB_MAX_MANIFEST" ] || refuse "it did not pass NotArb's checks" "the release list is larger than any real one"
    why=$(check_list "$tmp/manifest" "$verifier" "$tmp" 2>&1) || {
        case "$why" in
            "$NOTARB_UNSIGNED") refuse "it is not signed by NotArb" "$why" ;;
            *) refuse "it did not pass NotArb's checks" "$why" ;;
        esac
    }
    version=$(manifest_version "$tmp/signed")
    [ -n "$version" ] || refuse "it did not pass NotArb's checks" "the release list names no version"
    [ "$(manifest_track "$tmp/signed")" = "$track" ] || refuse "it is another version than the one asked for" "the release list is not the $track version's"
    seq=$(manifest_seq "$tmp/signed")
    is_seq "$seq" || refuse "it did not pass NotArb's checks" "the release list names no release number"
    [ "$track" != main ] || seq_at_least "$seq" "$floor" ||
        refuse "it is older than the version this installer knows" "release $seq was offered, and this installer knows release $floor" \
            "If a new version came out in the last minutes, run the line again shortly."
    bin="$HOME/.notarb/bin"
    if [ -z "$switch" ] && [ -e "$bin/notarb.seq" ]; then
        had=$(seq_in "$bin/notarb.seq") || die "A file of the NotArb installed here is damaged. Nothing was installed." "Remove it, then run the line again:
$bin/notarb.seq"
        seq_at_least "$seq" "$had" || refuse "it is older than the NotArb installed here" "release $seq was offered, and release $had is installed"
    fi
    line=$(pick_line "$tmp/signed" "$os" "$arch" "$cpu") || die "NotArb $version does not run on this machine. Nothing was installed." "" "it has no build for $os $arch${cpu:+ v$cpu}"
    level=${line%% *}
    rest=${line#* }
    size=${rest%% *}
    sha=${rest#* }
    name=$(build_name "$os" "$arch" "$level")
    before=""
    here=""
    if [ -z "$switch" ] && [ -e "$bin/notarb" ]; then
        here=$(sha256_of "$bin/notarb" 2>/dev/null || true)
        [ "$here" = "$sha" ] || before=$(version_of "$bin/notarb" || true)
    fi
    if [ -n "$code" ] && [ -e "$bin/notarb" ]; then
        if [ "$here" = "$sha" ]; then
            unstep
        else
            step "Updating NotArb..."
            said=$("$bin/notarb" update "--$track" 2>&1) || {
                unstep
                printf '%s\n' "$said" >&2
                die "NotArb could not be updated, so this server was not logged in." "The reason is above. Then run the line again."
            }
            unstep
            [ -z "$details" ] || printf '%s\n' "$said" >&2
            # its update fetched the list again and held it to its own record alone; the host could answer that fetch with an older list
            now=$(seq_in "$bin/notarb.seq" 2>/dev/null) ||
                die "NotArb was updated, but did not record its version. This server was not logged in." "Run the line again." "$bin/notarb.seq"
            [ "$track" != main ] || seq_at_least "$now" "$floor" ||
                die "The NotArb installed here is older than the version this installer knows.
This server was not logged in." "If a new version came out in the last minutes, run the line again shortly." "release $now is installed, and this installer knows release $floor"
            say ""
            ticked "NotArb updated to $version"
        fi
        log_in "$bin/notarb" "$code"
    fi

    # the address is made from the signed version (release::build_path): a version is released once, so it is one set of bytes
    # forever (#31, #168)
    url="$NOTARB_BASE/releases/download/v$version/$name"
    step "Downloading NotArb $version..."
    fetch "$url" "$tmp/notarb" "$size" 2>"$tmp/why" || not_fetched "$url"
    step "Checking NotArb $version..."
    [ "$(wc -c <"$tmp/notarb" | tr -d ' ')" = "$size" ] || refuse "it is not the file NotArb signed" "$name is not the size the release list says"
    got=$(sha256_of "$tmp/notarb") || die "This machine cannot check the download. Nothing was installed." "Install sha256sum or shasum, then run the line again."
    [ "$got" = "$sha" ] || refuse "it is not the file NotArb signed" "$name is not the build the release list names"
    chmod 755 "$tmp/notarb"
    case "$("$tmp/notarb" version)" in
        "notarb $version "*) ;;
        *) refuse "it is another version than the one asked for" "the downloaded build is not notarb $version" ;;
    esac
    said=$("$tmp/notarb" update --check "--$track" --from "$NOTARB_BASE" 2>&1) || {
        unstep
        printf '%s\n' "$said" >&2
        die "Nothing was installed." "The reason is above. Try again later."
    }
    unstep
    [ -z "$details" ] || printf '%s\n' "$said" >&2
    if [ -n "$switch" ]; then
        # it says what it did or why not; the Java NotArb's folder keeps its own record of the release (notarb.seq)
        ran=0
        "$tmp/notarb" switch-from-java --seq "$seq" || ran=$?
        exit "$ran"
    fi

    # asked of the checked build before it is installed, with a code or without: on a machine that has the Java NotArb it says how to
    # switch that one instead, and this one is not put ahead of it on the PATH
    "$tmp/notarb" login --check || exit $?

    room="Check that this folder is yours and has space, then run the line again."
    mkdir -p "$bin"
    chmod 700 "$HOME/.notarb" "$bin"
    # written beside notarb under a name of its own, then renamed over it: a move from the temp folder is a copy when the two are on
    # different disks, and one cut short would leave notarb itself part-written (notarb-pub #29)
    part=$(mktemp "$bin/.notarb.XXXXXX") || die "NotArb could not be written. Nothing was installed." "$room" "$bin"
    if ! { cp "$tmp/notarb" "$part" && chmod 755 "$part" && printf '%s\n' "$seq" >"$bin/notarb.seq.new" && printf '%s\n' "$track" >"$bin/notarb.track.new"; }; then
        die "NotArb could not be written. Nothing was installed." "$room" "$bin"
    fi
    # on the disk before either name moves, so a crash never leaves a name over bytes that never landed
    sync
    mv -f "$part" "$bin/notarb" || die "NotArb could not be put in place. The NotArb that was there is unchanged." "$room" "$bin"
    # the binary first: a seq above the build in place would hold its own release back from it
    mv -f "$bin/notarb.seq.new" "$bin/notarb.seq" || die "NotArb $version is installed, but its version could not be recorded." "$room" "$bin/notarb.seq"
    mv -f "$bin/notarb.track.new" "$bin/notarb.track" || die "NotArb $version is installed, but the version it follows could not be recorded." "$room" "$bin/notarb.track"
    rc=$(add_to_path "$HOME" "${SHELL:-sh}")
    [ "$before" != "$version" ] || before=""
    say ""
    if [ -n "$before" ]; then ticked "NotArb updated to $version"; else ticked "NotArb $version installed"; fi
    if [ -n "$details" ]; then
        say ""
        say "Before    ${before:-none}"
        say "Build     $os $arch${cpu:+, this CPU is x86-64 v$cpu}"
        say "Program   $bin/notarb"
        say "          (use this full path in cron and services)"
        say "Terminal  notarb was added to $rc"
    fi
    [ -z "$code" ] || log_in "$bin/notarb" "$code"
    say ""
    # notarb-pub #170: a person whose AI wanted it is not sent to set up a server
    if [ -n "$before" ]; then
        say "If NotArb is running here: notarb restart"
    else
        say "Go back to your Dashboard, or to your AI."
    fi
    last
}

[ "${NOTARB_INSTALL_TEST:-}" = 1 ] || main "$@"
