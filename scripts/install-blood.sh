#!/usr/bin/env bash
# Deterministic, checksum-verified Blood toolchain installer for CI and local setups.
# Pins Blood v0.0.26 and verifies SHA-256 against the official anomalyco/blood release.
set -euo pipefail

BLOOD_VERSION="${BLOOD_VERSION:-0.0.26}"
INSTALL_DIR="${BLOOD_INSTALL_DIR:-${HOME}/.blood/toolchains/v${BLOOD_VERSION}}"
BIN_DIR="${BLOOD_BIN_DIR:-${HOME}/.blood/bin}"

OS="$(uname -s)"
ARCH="$(uname -m)"

case "${OS}/${ARCH}" in
    Linux/x86_64)
        ASSET="blood-${BLOOD_VERSION}-linux-x86_64.tar.gz"
        EXPECTED_SHA256="48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6"
        ;;
    Linux/aarch64|Linux/arm64)
        ASSET="blood-${BLOOD_VERSION}-linux-arm64.tar.gz"
        EXPECTED_SHA256="5dfb7513c951b806aa32caf6c2bfedefd07e509571634624f5f27062ad219870"
        ;;
    Darwin/arm64)
        ASSET="blood-${BLOOD_VERSION}-macos-arm64.tar.gz"
        EXPECTED_SHA256="d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028"
        ;;
    *)
        echo "error: unsupported platform ${OS}/${ARCH} for pinned Blood v${BLOOD_VERSION}" >&2
        exit 1
        ;;
esac

if [[ "${BLOOD_VERSION}" != "0.0.26" ]]; then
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
