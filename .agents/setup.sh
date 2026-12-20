#!/usr/bin/env bash
set -euo pipefail

# Non-interactive, idempotent environment setup for Cosmos Gen3.
# Invoked automatically via .agents/environment.json from the repository root.

export DEBIAN_FRONTEND=noninteractive
export DOTNET_CLI_TELEMETRY_OPTOUT=1
export DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# Ensure ~/.bashrc executes exports even in non-interactive shells (BASH_ENV).
if [ "$(uname -s)" = "Linux" ]; then
  touch "$HOME/.bashrc"
  sed -i '/case \$- in/,/esac/d' "$HOME/.bashrc" 2>/dev/null || true
fi

persist_bashrc() {
  local line="$1"
  if [ "$(uname -s)" = "Linux" ]; then
    grep -qxF "$line" "$HOME/.bashrc" || echo "$line" >> "$HOME/.bashrc"
  fi
}

# 1. Ensure .NET 11.0 SDK is installed (required by global.json).
if [ -x "$HOME/.dotnet/dotnet" ] && "$HOME/.dotnet/dotnet" --list-sdks 2>/dev/null | grep -q '^11\.0\.'; then
  export DOTNET_ROOT="$HOME/.dotnet"
  export PATH="$HOME/.dotnet:$HOME/.dotnet/tools:$PATH"
  persist_bashrc 'export DOTNET_ROOT="$HOME/.dotnet"'
  persist_bashrc 'export PATH="$HOME/.dotnet:$HOME/.dotnet/tools:$PATH"'
elif command -v dotnet >/dev/null 2>&1 && dotnet --list-sdks 2>/dev/null | grep -q '^11\.0\.'; then
  export PATH="$HOME/.dotnet/tools:$PATH"
  persist_bashrc 'export PATH="$HOME/.dotnet/tools:$PATH"'
else
  echo "=== Installing .NET 11.0 SDK into $HOME/.dotnet ==="
  mkdir -p "$HOME/.dotnet"
  TMP_DOTNET_INSTALL="$(mktemp)"
  trap 'rm -f "$TMP_DOTNET_INSTALL"' EXIT
  curl -fsSL https://dot.net/v1/dotnet-install.sh -o "$TMP_DOTNET_INSTALL"
  chmod +x "$TMP_DOTNET_INSTALL"
  "$TMP_DOTNET_INSTALL" --channel 11.0 --install-dir "$HOME/.dotnet" --no-path
  rm -f "$TMP_DOTNET_INSTALL"
  trap - EXIT
  export DOTNET_ROOT="$HOME/.dotnet"
  export PATH="$HOME/.dotnet:$HOME/.dotnet/tools:$PATH"
  persist_bashrc 'export DOTNET_ROOT="$HOME/.dotnet"'
  persist_bashrc 'export PATH="$HOME/.dotnet:$HOME/.dotnet/tools:$PATH"'
fi

# 2. Ensure required git submodules (dotnet/runtime and uacpi) are initialized.
echo "=== Ensuring git submodules are initialized ==="
git submodule update --init --recursive --depth 1

# 3. Ensure Cosmos native toolchain bundles (llvm-tools, xorriso, qemu, gdb) are installed.
TOOLS_DIR="$HOME/.cosmos/tools"
mkdir -p "$TOOLS_DIR"
TOOLCHAIN_PATH_LINE='export PATH="$HOME/.cosmos/tools/llvm-tools/bin:$HOME/.cosmos/tools/xorriso:$HOME/.cosmos/tools/qemu:$HOME/.cosmos/tools/gdb/bin:$PATH"'
export PATH="$TOOLS_DIR/llvm-tools/bin:$TOOLS_DIR/xorriso:$TOOLS_DIR/qemu:$TOOLS_DIR/gdb/bin:$PATH"
persist_bashrc "$TOOLCHAIN_PATH_LINE"

MISSING_ASSETS=()
[ -x "$TOOLS_DIR/llvm-tools/bin/clang" ] && [ -x "$TOOLS_DIR/llvm-tools/bin/ld.lld" ] || MISSING_ASSETS+=(llvm-tools)
[ -x "$TOOLS_DIR/xorriso/xorriso" ] || MISSING_ASSETS+=(xorriso)
[ -x "$TOOLS_DIR/qemu/qemu-system-x86_64" ] && [ -x "$TOOLS_DIR/qemu/qemu-system-aarch64" ] || MISSING_ASSETS+=(qemu)
[ -x "$TOOLS_DIR/gdb/bin/gdb-multiarch" ] || MISSING_ASSETS+=(gdb)

NEED_COSMOS_TOOL_INSTALL=0
if [ "${#MISSING_ASSETS[@]}" -gt 0 ]; then
  if [ "$(uname -s)" = "Linux" ] && [ "$(uname -m)" = "x86_64" ] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    echo "=== Downloading Cosmos toolchain bundles (${MISSING_ASSETS[*]}) via gh ==="
    TMP_TOOLS_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_TOOLS_DIR"' EXIT
    for asset in "${MISSING_ASSETS[@]}"; do
      gh release download tools-latest --repo CosmosOS/Cosmos --pattern "${asset}-*-linux-x64.tar.gz" --dir "$TMP_TOOLS_DIR"
      tar xzf "$TMP_TOOLS_DIR"/${asset}-*-linux-x64.tar.gz -C "$TOOLS_DIR"
    done
    rm -rf "$TMP_TOOLS_DIR"
    trap - EXIT
  else
    NEED_COSMOS_TOOL_INSTALL=1
  fi
fi

# 4. Build local Cosmos NuGet packages, restore solution, and install global tools.
SDK_VERSION="$(sed -nE 's/.*"Cosmos\.Sdk"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' global.json | head -n1)"
LOCAL_PACKAGES_READY=0
if [ -n "$SDK_VERSION" ] \
  && [ -f "artifacts/package/release/Cosmos.Sdk.${SDK_VERSION}.nupkg" ] \
  && [ -f "artifacts/package/release/Cosmos.Build.Templates.${SDK_VERSION}.nupkg" ] \
  && [ -f "artifacts/limine/limine.c" ] \
  && dotnet nuget list source 2>/dev/null | grep -Fq "$REPO_ROOT/artifacts/package/release" \
  && command -v cosmos >/dev/null 2>&1 \
  && command -v cosmos.patcher >/dev/null 2>&1; then
  LOCAL_PACKAGES_READY=1
fi

if [ "$LOCAL_PACKAGES_READY" -eq 0 ]; then
  echo "=== Building Cosmos packages and installing global tools ==="
  ./.devcontainer/postCreateCommand.sh
else
  echo "=== Cosmos packages (${SDK_VERSION}) and global tools already ready ==="
fi

# Fallback if gh was unavailable or unauthenticated above: install bundles via cosmos CLI.
if [ "$NEED_COSMOS_TOOL_INSTALL" -eq 1 ]; then
  echo "=== Installing Cosmos toolchain bundles via cosmos CLI ==="
  cosmos install --tools -y
fi

# 5. Verify all required build and emulation tools are resolvable.
cosmos check
for bin in dotnet clang ld.lld xorriso qemu-system-x86_64 qemu-system-aarch64 cosmos cosmos.patcher; do
  command -v "$bin" >/dev/null 2>&1 || { echo "ERROR: required tool '$bin' not found on PATH" >&2; exit 1; }
done
