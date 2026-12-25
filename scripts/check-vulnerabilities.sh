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
"$tools/osv-scanner" scan source -L Package.resolved || report "The dependency scan failed or found a vulnerability."

echo "== Secrets in the Git history"
"$tools/gitleaks" git . --no-banner --redact || report "The secret scan failed or found a secret."

echo "== Workflows"
"$tools/zizmor" --min-severity medium .github || report "The workflow check failed or found a problem."

rm -rf "$tools"
exit $failed
