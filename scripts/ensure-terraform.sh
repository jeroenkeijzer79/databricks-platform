#!/usr/bin/env bash
# Zorgt dat de gevraagde Terraform-versie beschikbaar is op een Linux-agent.
# Voor CI-tools zonder eigen Terraform-installatiestap (of self-hosted agents).
#   scripts/ensure-terraform.sh            gebruikt TERRAFORM_VERSION of de default hieronder
set -euo pipefail

VERSION="${TERRAFORM_VERSION:-1.9.8}"
DEST="${TERRAFORM_INSTALL_DIR:-$HOME/.local/bin}"

if command -v terraform >/dev/null && terraform version -json 2>/dev/null | grep -q "\"terraform_version\": *\"$VERSION\""; then
  echo "Terraform $VERSION is al aanwezig."
  exit 0
fi

case "$(uname -m)" in
  x86_64) arch=amd64 ;;
  aarch64|arm64) arch=arm64 ;;
  *) echo "Onbekende architectuur $(uname -m)" >&2; exit 1 ;;
esac

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
base="https://releases.hashicorp.com/terraform/${VERSION}"
curl -fsSLo "$tmp/tf.zip" "$base/terraform_${VERSION}_linux_${arch}.zip"
curl -fsSLo "$tmp/SHA256SUMS" "$base/terraform_${VERSION}_SHA256SUMS"
( cd "$tmp" && grep "linux_${arch}.zip" SHA256SUMS | sed "s/terraform_${VERSION}_linux_${arch}.zip/tf.zip/" | sha256sum -c - )

mkdir -p "$DEST"
unzip -oq "$tmp/tf.zip" terraform -d "$DEST"
chmod +x "$DEST/terraform"
echo "Terraform $VERSION geïnstalleerd in $DEST"

# Pad doorgeven aan volgende stappen van de CI-tool
if [[ -n "${GITHUB_PATH:-}" ]]; then echo "$DEST" >> "$GITHUB_PATH"; fi
if [[ -n "${TF_BUILD:-}" ]]; then echo "##vso[task.prependpath]$DEST"; fi
