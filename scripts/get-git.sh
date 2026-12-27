#!/bin/bash
# Puts libgit2, and what it needs to talk SSH (libssh2, OpenSSL), in Frameworks/git-<system>. For the iPhone and its simulator, or with
# "here" for this computer, which has to have OpenSSL itself.
set -euo pipefail
cd "$(dirname "$0")/.."
OPENSSL=3.5.10 SSH2=1.11.1 GIT2=1.9.8
work=$(mktemp -d)
get() { mkdir "$work/$1" && curl -fsSL --retry 5 --retry-delay 15 "$2" | tar xz --strip-components 1 -C "$work/$1"; }
get ssh2 "https://github.com/libssh2/libssh2/releases/download/libssh2-$SSH2/libssh2-$SSH2.tar.gz"
get git2 "https://github.com/libgit2/libgit2/archive/refs/tags/v$GIT2.tar.gz"

# build <folder in Frameworks> [how to find the system, for cmake]
build() {
  local out="$PWD/Frameworks/$1" at="$work/$1"; shift
  cmake -S "$work/ssh2" -B "$at-ssh2" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$out" -DCMAKE_INSTALL_LIBDIR=lib "$@" \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DCRYPTO_BACKEND=OpenSSL -DENABLE_ZLIB_COMPRESSION=OFF > /dev/null
  ninja -C "$at-ssh2" install | tail -1
  PKG_CONFIG_LIBDIR=/nowhere cmake -S "$work/git2" -B "$at-git2" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$out" -DCMAKE_INSTALL_LIBDIR=lib "$@" \
    -DLIBSSH2_INCLUDE_DIR="$out/include" -DLIBSSH2_LIBRARY="$out/lib/libssh2.a" -DGIT_SSH_LIBSSH2_MEMORY_CREDENTIALS=1 \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_CLI=OFF -DUSE_SSH=libssh2 -DUSE_HTTPS=OFF -DUSE_NTLMCLIENT=OFF -DUSE_GSSAPI=OFF -DUSE_ICONV=OFF \
    -DREGEX_BACKEND=builtin -DUSE_HTTP_PARSER=builtin -DDEPRECATE_HARD=ON > /dev/null
  ninja -C "$at-git2" install | tail -1
}

if [ "${1:-}" = here ]; then
  build "git-$([ "$(uname)" = Darwin ] && echo macosx || echo linux)"
  exit
fi

get openssl "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL/openssl-$OPENSSL.tar.gz"
for sdk in iphoneos iphonesimulator; do
  out="$PWD/Frameworks/git-$sdk"
  target=ios64-xcrun oldest=-mios-version-min=18.0
  if [ $sdk = iphonesimulator ]; then target=iossimulator-arm64-xcrun oldest=-mios-simulator-version-min=18.0; fi
  mkdir "$work/openssl-$sdk"
  # only its cryptography is used, and only what SSH asks for
  (cd "$work/openssl-$sdk" && "$work/openssl/Configure" $target no-shared no-tests no-apps no-docs no-engine no-module no-legacy no-ssl3 no-dtls no-quic no-cmp no-cms no-ts no-ct no-ocsp \
    no-ml-kem no-ml-dsa no-slh-dsa no-sm2 no-sm3 no-sm4 no-aria no-camellia no-idea no-seed no-whirlpool --prefix="$out" --libdir=lib $oldest > /dev/null \
    && make -s -j"$(sysctl -n hw.ncpu)" build_generated libcrypto.a > /dev/null && mkdir -p "$out/lib" "$out/include" && cp libcrypto.a "$out/lib" && cp -R "$work/openssl/include/openssl" include/openssl "$out/include")
  build "git-$sdk" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_OSX_SYSROOT=$sdk -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
    -DOPENSSL_INCLUDE_DIR="$out/include" -DOPENSSL_CRYPTO_LIBRARY="$out/lib/libcrypto.a" -DOPENSSL_SSL_LIBRARY="$out/lib/libcrypto.a"
done
