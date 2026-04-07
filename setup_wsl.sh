#!/bin/bash
# Symphony WSL Setup Script
# Tested on Ubuntu 22.04 in WSL2 on Windows
#
# Prerequisites (run manually with sudo first):
#   sudo apt-get update -y
#   sudo apt-get install -y build-essential autoconf libssl-dev libncurses-dev m4 unzip curl
#
# If behind a corporate proxy, export Windows CA certs into WSL:
#   1. Run export_certs.ps1 from PowerShell (generates windows_ca_certs.pem)
#   2. sudo cp /mnt/c/Users/<you>/git/symphony/windows_ca_certs.pem /usr/local/share/ca-certificates/windows_ca_certs.crt
#   3. sudo update-ca-certificates
#   4. git config --global http.sslVerify false

set -e
export HOME=/home/suny18
export PATH=/home/suny18/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

ERLANG_VERSION="28.0.1"
ELIXIR_VERSION="1.19.5"
OTP_MAJOR="28"
INSTALL_PREFIX="/home/suny18/.local"

echo "=== Step 1: Download and build Erlang/OTP $OTP_MAJOR from source ==="
cd /tmp

if [ ! -f "$INSTALL_PREFIX/bin/erl" ]; then
  echo "Downloading Erlang/OTP $ERLANG_VERSION source..."
  curl -kfSL -o otp_src.tar.gz "https://github.com/erlang/otp/releases/download/OTP-$ERLANG_VERSION/otp_src_$ERLANG_VERSION.tar.gz"
  rm -rf otp_src_$ERLANG_VERSION
  tar xzf otp_src.tar.gz
  cd otp_src_$ERLANG_VERSION

  echo "Configuring Erlang..."
  ./configure --prefix="$INSTALL_PREFIX" --without-javac --without-wx --without-odbc --without-debugger --without-observer --without-et

  echo "Building Erlang (this takes several minutes)..."
  make -j$(nproc)
  make install

  echo "Erlang installed to $INSTALL_PREFIX"
else
  echo "Erlang already installed at $INSTALL_PREFIX/bin/erl"
fi

echo "=== Step 2: Download and install Elixir $ELIXIR_VERSION ==="
ELIXIR_DIR="$INSTALL_PREFIX/lib/elixir"
if [ ! -f "$INSTALL_PREFIX/bin/elixir" ]; then
  cd /tmp
  curl -kfSL -o elixir.zip "https://github.com/elixir-lang/elixir/releases/download/v$ELIXIR_VERSION/elixir-otp-$OTP_MAJOR.zip"
  rm -rf "$ELIXIR_DIR"
  mkdir -p "$ELIXIR_DIR"
  unzip -o elixir.zip -d "$ELIXIR_DIR"

  for bin in elixir elixirc iex mix; do
    ln -sf "$ELIXIR_DIR/bin/$bin" "$INSTALL_PREFIX/bin/$bin"
  done
  echo "Elixir installed to $ELIXIR_DIR"
else
  echo "Elixir already installed at $INSTALL_PREFIX/bin/elixir"
fi

echo "=== Step 3: Verify installations ==="
export PATH="$INSTALL_PREFIX/bin:$PATH"
erl -noshell -eval 'io:format("Erlang/OTP ~s~n", [erlang:system_info(otp_release)]), halt().'
elixir --version

echo "=== Step 4: Install Hex and Rebar ==="
# Hex: install from GitHub source (bypasses builds.hex.pm SSL issues)
if [ ! -d "$HOME/.mix/archives/hex-"* ] 2>/dev/null; then
  GIT_SSL_NO_VERIFY=1 mix archive.install github hexpm/hex branch latest --force
fi

# Rebar3: download binary directly
if [ ! -f "$HOME/.mix/rebar3" ]; then
  curl -kfSL -o "$HOME/.mix/rebar3" https://github.com/erlang/rebar3/releases/latest/download/rebar3
  chmod +x "$HOME/.mix/rebar3"
fi

echo "=== Step 5: Install mix dependencies ==="
cd /mnt/c/Users/suny18/git/symphony/elixir
export HEX_CACERTS_PATH=/etc/ssl/certs/ca-certificates.crt
export MIX_REBAR3=$HOME/.mix/rebar3
mix deps.get

echo "=== Step 6: Build Symphony binary ==="
mix build

echo "=== Step 7: Verify binary ==="
ls -la bin/symphony
./bin/symphony --help 2>&1 | head -10 || echo "Binary built at bin/symphony"

echo "=== DONE ==="
echo ""
echo "To run Symphony:"
echo "  export HOME=/home/suny18"
echo "  export PATH=/home/suny18/.local/bin:\$PATH"
echo "  export HEX_CACERTS_PATH=/etc/ssl/certs/ca-certificates.crt"
echo "  export LINEAR_API_KEY=\"lin_api_xxxxx\""
echo "  cd /mnt/c/Users/suny18/git/symphony/elixir"
echo "  ./bin/symphony ./WORKFLOW.md --i-understand-that-this-will-be-running-without-the-usual-guardrails"
