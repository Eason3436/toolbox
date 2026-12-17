#!/usr/bin/env bash
# 安裝 quality.py 用的外部工具（CI 的 quality.yml 用；本機也可以跑）。說明：docs/quality/README.md「安裝工具」
#
#   bash scripts/quality/install_tools.sh <安裝資料夾>
#   export QUALITY_TOOLS_DIR="<安裝資料夾>/bin:<安裝資料夾>/swift/usr/bin"
#
# 版本全部固定，來源都驗證過才用：
# - ruff、zizmor：PyPI，只收 wheel，雜湊要跟 requirements-tools.txt 一致（pip --require-hashes）
# - jscpd：npm ci 照 jscpd/package-lock.json 的版本與 integrity 安裝，--ignore-scripts 不跑任何 lifecycle script
# - gitleaks、actionlint：go install 固定 tag，下載的模組由 Go checksum database（sum.golang.org）驗證
# - swift-format：swift.org 的官方 Linux 工具鏈，比對 SHA-256（2026-12-18 用 swift.org 的
#   PGP 金鑰「Swift 6.x Release Signing Key」驗過簽章），只解出 swift-format 和它需要的程式庫
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dest="${1:?用法：install_tools.sh <安裝資料夾>}"
mkdir -p "$dest/bin" "$dest/swift"
dest="$(cd "$dest" && pwd)"

GITLEAKS_VERSION="v8.28.0"
ACTIONLINT_VERSION="v1.7.7"
SWIFT_VERSION="6.4.4"
SWIFT_PLATFORM="ubuntu24.04"
SWIFT_SHA256="d43c5cd756284117b617ffc7a2bfa262073c2777eb13c26ef5f2fc68b6e28ef6"

python3 -m pip install --disable-pip-version-check --quiet --only-binary :all: --require-hashes \
  -r "$here/requirements-tools.txt"

npm ci --prefix "$here/jscpd" --ignore-scripts --no-audit --no-fund --loglevel error

export GOBIN="$dest/bin" GOSUMDB="sum.golang.org" GOPROXY="https://proxy.golang.org" GOFLAGS=""
go install "github.com/zricethezav/gitleaks/v8@$GITLEAKS_VERSION"
go install "github.com/rhysd/actionlint/cmd/actionlint@$ACTIONLINT_VERSION"

archive="$(mktemp -d)/swift.tar.gz"
platform_dir="${SWIFT_PLATFORM//./}"
curl --fail --silent --show-error --location --retry 3 -o "$archive" \
  "https://download.swift.org/swift-$SWIFT_VERSION-release/$platform_dir/swift-$SWIFT_VERSION-RELEASE/swift-$SWIFT_VERSION-RELEASE-$SWIFT_PLATFORM.tar.gz"
echo "$SWIFT_SHA256  $archive" | sha256sum --check --quiet -
tar -xzf "$archive" -C "$dest/swift" --strip-components=1 --wildcards \
  "*/usr/bin/swift-format" "*/usr/lib/swift/linux/*.so"
rm -f "$archive"
