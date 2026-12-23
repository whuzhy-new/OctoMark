#!/bin/bash
# Shared by build, packaging and publishing. Only the publisher needs a signing key.
sparkle_version=2.11.1
sparkle_digest=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
sparkle_dir="$PWD/.build/sparkle-$sparkle_version"
sparkle_account=studio.octomark.mac
sparkle_public_key='WzLSAP/JZb4kqruoFpfIdQc/hjcfdsO1JNIFTmfIdtQ='
sparkle_releases=https://github.com/whuzhy-new/OctoMark/releases

prepare_sparkle() {
    local archive="$sparkle_dir/sdk.tar.xz"
    local url="https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz"
    mkdir -p "$sparkle_dir"
    if [[ ! -f "$archive" ]]; then
        curl --fail --location --silent --show-error --retry 3 --proto '=https' --proto-redir '=https' "$url" -o "$archive.partial"
        mv "$archive.partial" "$archive"
    fi
    if ! echo "$sparkle_digest  $archive" | shasum -a 256 -c - >/dev/null; then
        echo "Sparkle 校验失败，请移除 $archive 后重新构建。" >&2
        return 1
    fi
    if [[ ! -d "$sparkle_dir/Sparkle.framework" || ! -x "$sparkle_dir/bin/sign_update" ]]; then
        tar -xf "$archive" -C "$sparkle_dir"
    fi
    codesign --verify --deep --strict "$sparkle_dir/Sparkle.framework"
}
