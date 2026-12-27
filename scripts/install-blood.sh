#!/usr/bin/env bash
# Deterministic, checksum-verified Blood toolchain installer for CI and local setups.
# Pins Blood v0.0.25 and verifies SHA-256 against the official anomalyco/blood release.
set -euo pipefail

BLOOD_VERSION="${BLOOD_VERSION:-0.0.25}"
INSTALL_DIR="${BLOOD_INSTALL_DIR:-${HOME}/.blood/toolchains/v${BLOOD_VERSION}}"
BIN_DIR="${BLOOD_BIN_DIR:-${HOME}/.blood/bin}"

OS="$(uname -s)"
ARCH="$(uname -m)"

case "${OS}/${ARCH}" in
    Linux/x86_64)
        ASSET="blood-${BLOOD_VERSION}-linux-x86_64.tar.gz"
        EXPECTED_SHA256="0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84"
        ;;
    Linux/aarch64|Linux/arm64)
        ASSET="blood-${BLOOD_VERSION}-linux-arm64.tar.gz"
        EXPECTED_SHA256="68a0dd09f4386ee8a39c4120857e015fc94afa1830ca98341bb7a0fb294b2249"
        ;;
    Darwin/arm64)
        ASSET="blood-${BLOOD_VERSION}-macos-arm64.tar.gz"
        EXPECTED_SHA256="d480f13c805a11a829297fd5dcc9cb0cef71fbcbbacae87725dd3edaabdbe566"
        ;;
    *)
        echo "error: unsupported platform ${OS}/${ARCH} for pinned Blood v${BLOOD_VERSION}" >&2
        exit 1
        ;;
esac

if [[ "${BLOOD_VERSION}" != "0.0.25" ]]; then
    echo "error: update pinned SHA-256 table in scripts/install-blood.sh before bumping BLOOD_VERSION" >&2
    exit 1
fi

if [[ -x "${INSTALL_DIR}/blood" ]]; then
    echo "Blood v${BLOOD_VERSION} already present in ${INSTALL_DIR}"
else
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "${TMP_DIR}"' EXIT

    URL="https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/${ASSET}"
    ARCHIVE="${TMP_DIR}/${ASSET}"

    echo "Downloading ${URL}..."
    curl --proto '=https' --tlsv1.2 -fsSL --retry 3 --retry-delay 2 -o "${ARCHIVE}" "${URL}"

    if command -v sha256sum >/dev/null 2>&1; then
        ACTUAL_SHA256="$(sha256sum "${ARCHIVE}" | awk '{print $1}')"
    else
        ACTUAL_SHA256="$(shasum -a 256 "${ARCHIVE}" | awk '{print $1}')"
    fi

    if [[ "${ACTUAL_SHA256}" != "${EXPECTED_SHA256}" ]]; then
        echo "error: SHA-256 mismatch for ${ASSET}" >&2
        echo "  expected: ${EXPECTED_SHA256}" >&2
        echo "  actual:   ${ACTUAL_SHA256}" >&2
        exit 1
    fi

    mkdir -p "${INSTALL_DIR}"
    tar -xzf "${ARCHIVE}" -C "${INSTALL_DIR}" --strip-components=1
    if [[ ! -x "${INSTALL_DIR}/blood" ]]; then
        # Handle archives without a top-level wrapper directory
        rm -rf "${INSTALL_DIR}"
        mkdir -p "${INSTALL_DIR}"
        tar -xzf "${ARCHIVE}" -C "${INSTALL_DIR}"
    fi
fi

mkdir -p "${BIN_DIR}"
ln -sfn "${INSTALL_DIR}" "${HOME}/.blood/default"
ln -sfn "${INSTALL_DIR}/blood" "${BIN_DIR}/blood"
if [[ -x "${INSTALL_DIR}/blood-dev" ]]; then
    ln -sfn "${INSTALL_DIR}/blood-dev" "${BIN_DIR}/blood-dev"
fi

if [[ -n "${GITHUB_PATH:-}" ]]; then
    echo "${BIN_DIR}" >> "${GITHUB_PATH}"
fi

"${BIN_DIR}/blood" --version
