#!/bin/bash
# Checks the dependencies for known vulnerabilities, the Git history for secrets and the workflows for unsafe settings.
# Meant for CI on Linux x86-64: it downloads the tools and checks their SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."

tools=$(mktemp -d)
fetch() { # <url> <sha256> <file>
    curl -sSfL --retry 3 -o "$tools/$3" "https://github.com/$1"
    echo "$2  $tools/$3" | sha256sum --check --quiet
}
fetch google/osv-scanner/releases/download/v2.8.1/osv-scanner_linux_amd64 \
    57f5f728d1d2e5fe74c38e9e900d3ce707316b206360cfc3a798eb997d183b1f osv-scanner
fetch gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz \
    551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb gitleaks.tar.gz
fetch zizmorcore/zizmor/releases/download/v1.33.1/zizmor-x86_64-unknown-linux-gnu.tar.gz \
    3e6a301c7a820a2501915f5a9de8c0486da82bdec7965f068477538a98743d43 zizmor.tar.gz
tar -xzf "$tools/gitleaks.tar.gz" -C "$tools" gitleaks
tar -xzf "$tools/zizmor.tar.gz" -C "$tools"
chmod +x "$tools/osv-scanner"

failed=0
report() {
    echo "::error::$1"
    failed=1
}

echo "== Dependencies"
# A scan that finds nothing in an old Sparkle with known vulnerabilities is broken, not clean.
mkdir "$tools/old"
sed 's/"version" : "[0-9][0-9.]*"/"version" : "2.6.0"/' Package.resolved > "$tools/old/Package.resolved"
"$tools/osv-scanner" scan source -L "$tools/old/Package.resolved" > "$tools/old.txt" 2>&1 || true
if ! grep -q GHSA-wc9m-r3v6-9p5h "$tools/old.txt"; then
    cat "$tools/old.txt"
    report "The dependency scan does not recognize a known vulnerability."
fi
# The same for the crates of the Windows app. OSV does not know WinSparkle, whose version windows/package.sh sets.
cat > "$tools/old/Cargo.lock" <<'LOCK'
version = 3

[[package]]
name = "smallvec"
version = "1.6.0"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "1a55ca5f3b68e41c979bf8c46a6f1da892ca4db8f94023ce0bd32407573b1ac0"
LOCK
"$tools/osv-scanner" scan source -L "$tools/old/Cargo.lock" > "$tools/old.txt" 2>&1 || true
if ! grep -qE 'GHSA-43w2-9j62-hq99|RUSTSEC-2021-0003' "$tools/old.txt"; then
    cat "$tools/old.txt"
    report "The dependency scan does not recognize a known vulnerability in a crate."
fi
# And for the packages of the sensor service. OSV does not know PawnIO, whose version windows/package.sh sets either.
cat > "$tools/old/packages.lock.json" <<'LOCK'
{"version": 1, "dependencies": {".NETFramework,Version=v4.7.2": {"Newtonsoft.Json": {"type": "Direct", "requested": "[12.0.3, )", "resolved": "12.0.3"}}}}
LOCK
"$tools/osv-scanner" scan source -L "$tools/old/packages.lock.json" > "$tools/old.txt" 2>&1 || true
if ! grep -q GHSA-5crp-9r3c-p9vr "$tools/old.txt"; then
    cat "$tools/old.txt"
    report "The dependency scan does not recognize a known vulnerability in a NuGet package."
fi
"$tools/osv-scanner" scan source -L Package.resolved -L windows/Cargo.lock -L windows/sensors/packages.lock.json || report "The dependency scan failed or found a vulnerability."

echo "== Secrets in the Git history"
# Gitleaks reports no leaks if it cannot read the repository, so it has to find four throwaway keys and to see commits.
# On its own, it also skips what only a merge commit adds. "-m" shows that.
all_commits='--full-history --all -m'
git init --quiet "$tools/leak"
echo "seed=$(openssl rand -base64 32)" > "$tools/leak/key"
# Right behind the public key, which it has to ignore.
{ cat windows/update-key.txt; openssl rand -base64 32; } > "$tools/leak/pair"
echo "token = \"ghp_$(openssl rand -hex 18)\"" > "$tools/leak/token"
git -C "$tools/leak" add .
leak() { git -C "$tools/leak" -c user.name=test -c user.email=test@localhost "$@"; }
leak commit --quiet --message test
leak branch side
leak commit --quiet --allow-empty --message main
leak switch --quiet side
leak commit --quiet --allow-empty --message side
leak merge --quiet --no-commit --no-ff -
echo "token = \"glpat-$(openssl rand -hex 10)\"" > "$tools/leak/merged"
leak add .
leak commit --quiet --message merge
"$tools/gitleaks" git "$tools/leak" --config .gitleaks.toml --log-opts="$all_commits" --no-banner --redact --verbose > "$tools/leak.txt" 2>&1 || true
if ! grep -q 'File: *key$' "$tools/leak.txt" || ! grep -q 'File: *pair$' "$tools/leak.txt" || ! grep -q 'RuleID: *github-pat' "$tools/leak.txt" ||
    ! grep -q 'RuleID: *gitlab-pat' "$tools/leak.txt"; then
    cat "$tools/leak.txt"
    report "The secret scan does not recognize a key."
fi
"$tools/gitleaks" git . --log-opts="$all_commits" --no-banner --no-color --redact 2>&1 | tee "$tools/leaks.txt" || report "The secret scan failed or found a secret."
grep -qE '\b[1-9][0-9]* commits scanned' "$tools/leaks.txt" || report "The secret scan has not read the Git history."

echo "== Workflows"
"$tools/zizmor" --min-severity medium .github || report "The workflow check failed or found a problem."

rm -rf "$tools"
exit $failed
