#!/usr/bin/env bash
################################################################################
# @file_name: get
# @version: 1.0.20
# @project_name: qb-compile
# @description: Get context for qb-compile script
#
# @author: Jason Matthews (JMSolo)
# @author_contact: v3.quickbox.io
#
# @save_tasks:
#  automated_versioning: true
#  automated_documentation: true
#
# @build_tasks:
#  automated_comment_strip: true
#  automated_encryption: false
#
# @license: MIT (Included in LICENSE)
# Copyright (C) 2026, QuickBox.IO
# All rights reserved.
################################################################################
# shellcheck disable=SC2154
################################################################################

################################################################################
# @description: Function to get the latest version of qb-compile
# @noargs
# @output: Latest version of qb-compile
# @example: qbcompile::get::latest_version
# @break
################################################################################
qbcompile::get::latest_version() {
  # Get the latest version of the script
  mflibs::shell::text::blue "Checking for updates..."
  # Read the version from the main script on GitHub
  local latest_version
  latest_version=$(curl -fsSL "https://raw.githubusercontent.com/${QBCOMPILE_REPO:-QuickBox/qb.compile}/${QBCOMPILE_REF:-main}/qb-compile.sh" | grep -m 1 -oP '# @version:\s*\K[0-9.]+') || { mflibs::shell::text::red "Failed to extract version from qb-compile script." && exit 1; }
  # Get the current script version
  script_version=$(grep -m 1 -oP '# @version:\s*\K[0-9.]+' "${script_path}" || { mflibs::shell::text::red "Failed to extract version from qb-compile script." && exit 1; })
  # Check if the latest version is available
  if [[ -n ${latest_version} ]]; then
    mflibs::shell::text::white::sl "Latest version: "
    mflibs::shell::text::green::bold "${latest_version}"
    mflibs::shell::text::white::sl "Current version: "
    mflibs::shell::text::green::bold "${script_version}"
    mflibs::shell::misc::nl
    if [[ ${latest_version} != "${script_version}" ]]; then
      mflibs::shell::text::yellow "A new version of the script is available."
      # Update the script
      qbcompile::update
      mflibs::shell::misc::nl
    else
      mflibs::shell::text::green "You are running the latest version of the script."
      mflibs::shell::misc::nl
    fi
  else
    mflibs::shell::text::yellow "Failed to get the latest version."
    mflibs::shell::misc::nl
  fi
}

################################################################################
# @description: Function to get the latest stable version of CMake from GitHub
# @return: latest cmake version as a string
# @example: qbcompile::get::cmake_version
# @break
################################################################################
qbcompile::get::cmake_version() {
  mflibs::shell::text::blue "Fetching the latest stable CMake version..."
  # Use GitHub API to fetch release versions and filter out beta/rc versions
  cmake_version=$(curl -s https://api.github.com/repos/Kitware/CMake/releases | jq -r '.[].tag_name' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1)
  declare -xg cmake_version
  # Remove leading 'v' from the version string
  cmake_version="${cmake_version#v}"
  if [[ -z ${cmake_version} ]]; then
    mflibs::shell::text::red "Failed to fetch the latest CMake version from GitHub."
    exit 1
  fi
  mflibs::shell::text::green "Latest CMake version: ${cmake_version}"
}

################################################################################
# Backwards-compatible shim: populate global deluge_version
# Older legacy calls use `qbcompile::get::deluge_version` but modern code
# exposes `qbcompile::utils::get::deluge_version`. Provide a small shim that
# prefers the modern function and falls back to config/versions files.
# @noargs
# @example: qbcompile::get::deluge_version
# @return: deluge_version global variable
# @break
################################################################################
qbcompile::get::deluge_version() {
  # Simple strategy: prefer modern helper, then DELUGE_VERSION env var,
  # then query GitHub releases for the latest tag, finally fall back to
  # the bundled versions file in the repo if present.
  if declare -F qbcompile::utils::get::deluge_version >/dev/null 2>&1; then
    qbcompile::utils::get::deluge_version && return 0 || return $?
  fi
  if [[ -n "${DELUGE_VERSION:-}" ]]; then
    deluge_version="${DELUGE_VERSION}"
    return 0
  fi
  if command -v curl >/dev/null 2>&1; then
    local raw_tags sel_line sel_norm sel_raw
    raw_tags=$(curl -fsS --max-time 10 "https://api.github.com/repos/deluge-torrent/deluge/tags" 2>/dev/null | grep -Po '"name"\s*:\s*"\K[^" ]+' || true)
    # Build a list of normalized<TAB>raw, exclude pre-release/dev tags, sort by normalized and pick last
    sel_line=$(printf '%s\n' "${raw_tags}" | grep -Ei -v 'dev|alpha|beta|rc' | awk '{raw=$0; norm=$0; sub(/^v/,"",norm); sub(/^deluge-/,"",norm); print norm "\t" raw}' | sort -t$'\t' -k1,1V | tail -n1 || true)
    if [[ -n "${sel_line}" ]]; then
      sel_norm=$(printf '%s' "${sel_line}" | cut -f1)
      sel_raw=$(printf '%s' "${sel_line}" | cut -f2)
      deluge_version=${sel_norm}
      declare -xg deluge_tag=${sel_raw}
      return 0
    fi
  fi
  local vf
  vf="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-${0}}")" 2>/dev/null && pwd -P)/../src/lib/qbcompile/utils/versions.sh"
  if [[ -f "${vf}" ]]; then
    local ver
    ver=$(sed -nE 's/.*deluge_version\s*=\s*"([^"]+)".*/\1/p' "${vf}" | head -n1 || true)
    if [[ -n "${ver}" ]]; then
      declare -xg deluge_version="${ver}"
      return 0
    fi
  fi
  return 1
}

################################################################################
# @description: Function to get the latest stable version of gcc from the official GNU mirror
# @return: latest gcc version as a string
# @example: qbcompile::get::gcc_version
# @break
################################################################################
qbcompile::get::gcc_version() {
  mflibs::shell::text::blue "Fetching the latest stable GCC version..."
  # Check the current GCC version, if gcc --version is less than 13.2.0, then fetch the latest version
  #declare -xg current_gcc_version
  #current_gcc_version=$(gcc --version | head -n 1 | grep -oP 'gcc \([A-Za-z]+ \K[0-9]+\.[0-9]+\.[0-9]+' | sort -V | tail -n 1)
  declare -xg gcc_version #gcc_version_path gcc_version_major
  #if [[ -n ${current_gcc_version} ]] && dpkg --compare-versions "${current_gcc_version}" lt "13.2.0"; then
  # Use the GNU mirror to fetch the latest GCC version
  #gcc_version=$(curl -s https://ftp.gnu.org/gnu/gcc/ | grep -oP 'gcc-\K[0-9]+\.[0-9]+\.[0-9]+' | sort -V | tail -n 1)
  gcc_version="13.2.0"
  #else
  #	gcc_version="${current_gcc_version}"
  #fi
  if [[ -z ${gcc_version} ]]; then
    mflibs::shell::text::red "Failed to fetch the latest GCC version from the GNU mirror."
    exit 1
  fi
  #gcc_version_major=$(echo "${gcc_version}" | cut -d. -f1)
  #gcc_version_path=$(echo "${gcc_version}" | cut -d. -f1-2)
  #gcc_version_path="12.2"
  mflibs::shell::text::green "Latest GCC version: ${gcc_version}"
}

################################################################################
# @description: Function to get the libcurl version built into libtorrent 0.16
#   on hosts whose system libcurl is too old for it. The version is pinned so a
#   change is a reviewed edit here. Raise libcurl_generation with every change of
#   the pinned version: it moves the libtorrent and rTorrent packages that carry
#   libcurl to a new build revision, so installs are offered the new libcurl.
# @noargs
# @output: libcurl version, libcurl package generation
# @example: qbcompile::get::libcurl_version
# @break
################################################################################
qbcompile::get::libcurl_version() {
  declare -xg libcurl_version="8.23.0" libcurl_generation=1
  mflibs::shell::text::cyan "Using libcurl version: ${libcurl_version}"
}

################################################################################
# @description: Function to get the latest stable libtorrent version
# @noargs
# @output: libtorrent version
# @example: qbcompile::get::libtorrent_version
# @break
################################################################################
qbcompile::get::libtorrent_version() {
  # Check if a custom version is set
  if [[ ${custom_libtorrent_version} == "source" ]]; then
    declare -xg libtorrent_version libtorrent_compact_version
    libtorrent_version="0.16.6"
    libtorrent_compact_version="166"
    return 0
  elif [[ -n "${custom_libtorrent_version}" ]]; then
    declare -xg libtorrent_version libtorrent_compact_version
    libtorrent_version="${custom_libtorrent_version}"
    # Compact version removes leading `0` and decimal points for use in versioned filenames
    libtorrent_compact_version=$(echo "${libtorrent_version}" | sed 's/\.//g; s/^0*//') || { mflibs::shell::text::red "Failed to create compact libtorrent version." && exit 1; }
    mflibs::shell::text::cyan "Using custom libtorrent version: ${libtorrent_version}"
    return 0
  fi
  mflibs::shell::text::blue "Fetching the latest stable libtorrent version..."
  # Step 1: Fetch the tags from the libtorrent GitHub repository
  local api_url="https://api.github.com/repos/rakshasa/libtorrent/tags"
  local curl_output
  curl_output=$(curl -s "${api_url}") || { mflibs::shell::text::red "Failed to fetch tags from libtorrent repository." && exit 1; }
  # Step 2: Filter for stable versions (excluding RC and beta)
  local jq_output
  jq_output=$(echo "${curl_output}" | jq -r '.[] | select(.name | test("rc|beta") | not) | .name') || { mflibs::shell::text::red "Error parsing JSON response for libtorrent version." && exit 1; }
  # Step 3: Get the latest stable version
  declare -xg latest_libtorrent_tag
  latest_libtorrent_tag=$(echo "${jq_output}" | head -n 1) || { mflibs::shell::text::red "Failed to retrieve the latest stable libtorrent tag." && exit 1; }
  # Extract the version number from the tag
  declare -xg libtorrent_version libtorrent_compact_version
  libtorrent_version=$(echo "${latest_libtorrent_tag}" | grep -Po '\d+\.\d+\.\d+') || { mflibs::shell::text::red "Failed to extract libtorrent version from the tag." && exit 1; }
  # Compact version removes leading `0` and decimal points for use in versioned filenames
  libtorrent_compact_version=$(echo "${libtorrent_version}" | sed 's/\.//g; s/^0*//') || { mflibs::shell::text::red "Failed to create compact libtorrent version." && exit 1; }
  # Step 4: Output the latest stable version
  mflibs::shell::text::cyan "Latest libtorrent version from rakshasa: ${libtorrent_version}"
}

################################################################################
# @description: Function to get the latest stable libtorrent-rasterbar version
# @noargs
# @output: libtorrent-rasterbar version
# @example: qbcompile::get::libtorrent_rasterbar_version
# @break
################################################################################
qbcompile::get::libtorrent_rasterbar_version() {
  # Check if a custom version is set (pins both libtorrent-rasterbar and python3-libtorrent)
  if [[ -n "${custom_libtorrent_rasterbar_version}" ]]; then
    declare -xg libtorrent_rasterbar_version
    libtorrent_rasterbar_version="${custom_libtorrent_rasterbar_version}"
    mflibs::shell::text::cyan "Using custom libtorrent-rasterbar version: ${libtorrent_rasterbar_version}"
    return 0
  fi
  # Pin the default to the 2.0.x stable line. qBittorrent and Deluge share one
  # libtorrent-rasterbar package on a server, and Deluge 2.2 does not run on 2.1.x,
  # so the shared package stays on 2.0.x for both. Pinning the
  # exact patch also keeps the compiled package in lockstep with the qBittorrent
  # binary's embedded lt-version token, avoiding intra-2.0 drift. Override with
  # --rasterbar-version.
  declare -xg libtorrent_rasterbar_version
  libtorrent_rasterbar_version="2.0.16"
  mflibs::shell::text::cyan "Using pinned stable libtorrent-rasterbar version: ${libtorrent_rasterbar_version}"
}

################################################################################
# @description: Function to get the libtorrent-rasterbar version linked into the
#               qBittorrent hard-disk build (--qbittorrent-hdd)
# @noargs
# @output: hdd_rasterbar_version (defaults to 1.2.20; --hdd-rasterbar-version overrides)
# @example: qbcompile::get::hdd_rasterbar_version
# @break
################################################################################
qbcompile::get::hdd_rasterbar_version() {
  declare -xg hdd_rasterbar_version
  hdd_rasterbar_version="${custom_hdd_rasterbar_version:-1.2.20}"
  # The value names a git tag, a directory and the artifact filename: digits and dots only.
  if [[ ! ${hdd_rasterbar_version} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    mflibs::shell::text::red "Invalid --hdd-rasterbar-version: ${hdd_rasterbar_version}"
    return 1
  fi
  mflibs::shell::text::cyan "Using libtorrent-rasterbar ${hdd_rasterbar_version} for the hard-disk qBittorrent build"
}

################################################################################
# @description: Function to get the latest stable qBittorrent version
# @noargs
# @output: Latest stable version tag and tarball URL
# @example: qbcompile::get::qbittorrent_version
# @break
################################################################################
qbcompile::get::qbittorrent_version() {
  mflibs::shell::text::blue "Fetching the latest stable qBittorrent version..."
  local api_url="https://api.github.com/repos/qbittorrent/qBittorrent/tags"
  local curl_output
  if ! curl_output=$(curl -s "${api_url}"); then
    mflibs::shell::text::red "Error fetching tags from GitHub." && return 1
  fi
  [[ -z ${curl_output} ]] && { mflibs::shell::text::red "Error fetching tags from GitHub." && return 1; }
  local jq_output
  if ! jq_output=$(echo "${curl_output}" | jq -r '.[] | select(.name | test("rc|beta") | not) | .name'); then
    mflibs::shell::text::red "Error parsing JSON response." && return 1
  fi
  [[ -z ${jq_output} ]] && { mflibs::shell::text::red "Error parsing JSON response." && return 1; }
  declare -xg latest_qbittorrent_tag
  latest_qbittorrent_tag=$(echo "${jq_output}" | head -n 1)
  [[ -z ${latest_qbittorrent_tag} ]] && { mflibs::shell::text::red "No valid tags found." && return 1; }
  declare -xg qbittorrent_version
  qbittorrent_version=$(echo "${latest_qbittorrent_tag}" | grep -Po '\d+\.\d+\.\d+')
  [[ -z ${qbittorrent_version} ]] && { mflibs::shell::text::red "Failed to extract qBittorrent version from the tag." && return 1; }
  mflibs::shell::text::cyan "Latest qBittorrent version: ${qbittorrent_version}"
}

################################################################################
# @description: Function to fetch the latest Qt version and subversion and download the archive
# @noargs
# @example: qbcompile::get::qt_version
# @break
################################################################################
qbcompile::get::qt_version() {
  # Base URL for Qt official releases (change this to a faster mirror)
  declare -xg qt_base_url="https://ftp.fau.de/qtproject/official_releases/qt/"
  # Fetch the latest release (e.g., 6.8)
  declare -xg qt_latest_release
  qt_latest_release=$(curl -s "${qt_base_url}" | grep -Po 'href="\K([0-9]+\.[0-9]+)/' | sort -V | tail -n 1)
  # Check if release is empty or failed to retrieve
  if [[ -z ${qt_latest_release} ]]; then
    mflibs::shell::text::red "Failed to fetch the latest Qt release version."
    return 1
  fi
  # Fetch the latest sub-version (e.g., 6.8.0)
  declare -xg qt_latest_version
  qt_latest_version=$(curl -s "${qt_base_url}${qt_latest_release}" | grep -Po 'href="\K([0-9]+\.[0-9]+\.[0-9]+)' | sort -V | tail -n 1)
  # Check if version is empty or failed to retrieve
  if [[ -z ${qt_latest_version} ]]; then
    mflibs::shell::text::red "Failed to fetch the latest Qt sub-version."
    return 1
  fi
}

################################################################################
# @description: Function to fetch the latest Qt version and subversion and download the archive
# @noargs
# @example: qbcompile::get::qt_latest_release
# @break
################################################################################
qbcompile::get::qt_latest_release() {
  qbcompile::get::qt_version
  # Build the download URL for qt-everywhere-src
  local download_url="${qt_base_url}${qt_latest_release}${qt_latest_version}/single/qt-everywhere-src-${qt_latest_version}.tar.xz"
  mflibs::shell::text::blue "Downloading Qt source from:"
  mflibs::shell::text::cyan "${download_url}"
  # Download the Qt source tarball
  if [[ -f "${temp_dir:-/opt/qb-compile/builds}/qt-everywhere-src-${qt_latest_version}.tar.xz" ]]; then
    mflibs::shell::text::yellow "Qt source package already exists. Skipping download."
  else
    wget "${download_url}" -O "${temp_dir:-/opt/qb-compile/builds}/qt-everywhere-src-${qt_latest_version}.tar.xz" 2>&1 | sudo tee -a "${mflibs_log_location}" >/dev/null
    [[ ${PIPESTATUS[0]} -eq 0 ]] || { mflibs::shell::text::red "Failed to download Qt source." && exit 1; }
  fi
}

################################################################################
# @description: Function to get the glibc release, the state of its release
#   branch and the GCC release that supplies the C++ runtime. All are pinned, so
#   a change is a reviewed edit here. The release branch carries the security
#   fixes: move glibc_branch_commit to its newest commit and raise
#   glibc_build_rev together. glibc 2.41 is the newest release that GCC 11 and
#   binutils 2.38 can compile (2.42 needs GCC 12.1 and binutils 2.39).
# @noargs
# @output: glibc version, package build revision, source pins
# @example: qbcompile::get::glibc_version
# @break
# shellcheck disable=SC2034
################################################################################
qbcompile::get::glibc_version() {
  declare -xg glibc_version="2.41" glibc_build_rev="1build1"
  # Commit of the release itself, and the release branch commit to build
  declare -xg glibc_base_commit="74f59e9271cbb4071671e5a474e7d4f1622b186f"
  declare -xg glibc_branch_commit="e9c59a2443274c9745ec8fee847601ceba682b8d"
  declare -xg glibc_gcc_version="15.3.0"
  # Primary keys of the release managers who signed these two releases
  declare -xg glibc_release_fpr="35B17DF5752577CA0C541CEB94BFDF4484AD142F"
  declare -xg glibc_gcc_release_fpr="13975A70E63C361C73AE69EF6EEB81F8981C74C7"
  mflibs::shell::text::cyan "Using glibc version: ${glibc_version} (C++ runtime from GCC ${glibc_gcc_version})"
}

################################################################################
# @description: Function to get the libvips version and the exact source of every
#   component built with it. The set is pinned, so a change is a reviewed edit
#   here. Raise libvips_build_rev when a component changes and libvips does not.
# @noargs
# @output: libvips version, package build revision, component sources
# @example: qbcompile::get::libvips_version
# @break
# shellcheck disable=SC2034
################################################################################
qbcompile::get::libvips_version() {
  declare -xg libvips_version="8.19.0" libvips_build_rev="1build2"
  # name | repository | commit | release | submodules the build needs
  declare -ag libvips_sources=(
    "highway|google/highway|457c891775a7397bdb0376bb1031e6e027af1c48|1.2.0|"
    "libde265|strukturag/libde265|ba62bf4cfb3242f3bf0a45617ff09e35236e4d82|1.1.3|"
    "dav1d|videolan/dav1d|fea5342874fecce9020b0580073962b1e4999b15|1.6.0|"
    "jpegli|google/jpegli|031a0077f5799a6041004267fc12b956c1f52a20|2026-06-01|third_party/libjpeg-turbo"
    "libjxl|libjxl/libjxl|5a7da83447212fe4900fc29ce97430b881caa67e|0.13.0|third_party/skcms"
    "libheif|strukturag/libheif|12a259a5882dd99d45ec5fc77e296a3b620d1e2e|1.23.7|"
    "libultrahdr|google/libultrahdr|e5f5a022fe96fc4dc2ee35c19f733a50df807abe|2.0.2|"
    "libraw|LibRaw/LibRaw|a9a14b1970d188c25dade81f8326ff00a6e33649|0.23.0-dev-20261108|"
    "imagemagick|ImageMagick/ImageMagick|78c281cbc555634425fc09879061b6529f5201c7|7.1.2-39|"
    "libvips|libvips/libvips|137905684a6826c2a52430a5e513f87f52c524a6|8.19.0|"
  )
  # jpegli fixes for real photos that the pinned commit does not have yet: an
  # empty Huffman table marker, a damaged color profile, and the marker order.
  # name | sha256
  declare -xg libvips_patch_url="https://raw.githubusercontent.com/immich-app/base-images/a4cc864343114699ab0dba5ae62a6072c5cc926a/server/sources/jpegli-patches"
  declare -ag libvips_patches=(
    "jpegli-empty-dht-marker.patch|c7466c180896f61af82a15ff4c93ed53dec583f0b519f64538e6fb8b3533f007"
    "jpegli-icc-warning.patch|d5b5187fddfc7c609c44adec70bfa90a1e1e78ff6002709773ac73c329933b9e"
    "jpegli-marker-list-order.patch|ea223659b1a324979a0f43e313e4ea35695f41915ccfc88ef9c787ef5f28fcd1"
  )
  mflibs::shell::text::cyan "Using libvips version: ${libvips_version}"
}

################################################################################
# @description: Function to get the latest rTorrent version
# @noargs
# @output: rTorrent version
# @example: qbcompile::get::rtorrent_version
# @break
################################################################################
qbcompile::get::rtorrent_version() {
  # Check if a custom version is set
  if [[ -n "${custom_rtorrent_version}" ]]; then
    declare -xg rtorrent_version
    rtorrent_version="${custom_rtorrent_version}"
    mflibs::shell::text::cyan "Using custom rTorrent version: ${rtorrent_version}"
    return 0
  fi

  mflibs::shell::text::blue "Fetching the latest rTorrent version..."
  # Fetch the tags from the rTorrent GitHub repository
  local api_url="https://api.github.com/repos/rakshasa/rtorrent/tags"
  local curl_output
  curl_output=$(curl -s "${api_url}") || { mflibs::shell::text::red "Failed to fetch tags from rTorrent repository." && exit 1; }
  # Filter for versions (excluding RC and beta)
  local jq_output
  jq_output=$(echo "${curl_output}" | jq -r '.[] | select(.name | test("rc|beta") | not) | .name') || { mflibs::shell::text::red "Error parsing JSON response for rTorrent version." && exit 1; }
  # Get the latest version
  declare -xg latest_rtorrent_tag
  latest_rtorrent_tag=$(echo "${jq_output}" | head -n 1) || { mflibs::shell::text::red "Failed to retrieve the latest rTorrent tag." && exit 1; }
  # Extract the version number
  declare -xg rtorrent_version
  rtorrent_version=$(echo "${latest_rtorrent_tag}" | grep -Po '\d+\.\d+\.\d+') || { mflibs::shell::text::red "Failed to extract rTorrent version from the tag." && exit 1; }
  # Output the latest version
  mflibs::shell::text::cyan "Latest rTorrent version: ${rtorrent_version}"
}

################################################################################
# @description: Function to get the latest stable transmission version
# @noargs
# @output: transmission version
# @example: qbcompile::get::transmission_version
# @break
################################################################################
qbcompile::get::transmission_version() {
  mflibs::shell::text::blue "Fetching the latest stable Transmission version..."
  local api_url="https://api.github.com/repos/transmission/transmission/tags"
  local curl_output
  curl_output=$(curl -s "${api_url}") || { mflibs::shell::text::red "Failed to fetch tags from Transmission repository." && exit 1; }
  local jq_output
  jq_output=$(echo "${curl_output}" | jq -r '.[] | select(.name | test("rc|beta") | not) | .name') || { mflibs::shell::text::red "Error parsing JSON response for Transmission version." && exit 1; }
  declare -xg latest_transmission_tag
  latest_transmission_tag=$(echo "${jq_output}" | head -n 1) || { mflibs::shell::text::red "Failed to retrieve the latest stable Transmission tag." && exit 1; }
  declare -xg transmission_version
  transmission_version=$(echo "${latest_transmission_tag}" | grep -Po '\d+\.\d+\.\d+') || { mflibs::shell::text::red "Failed to extract Transmission version from the tag." && exit 1; }
  mflibs::shell::text::cyan "Latest Transmission version: ${transmission_version}"
}

################################################################################
# @description: Function to get the latest (advanced) xmlrpc-c version
# @noargs
# @output: xmlrpc-c version
# @example: qbcompile::get::xmlrpc_c_version
# @break
################################################################################
qbcompile::get::xmlrpc_c_version() {
  mflibs::shell::text::blue "Fetching the latest xmlrpc-c version and revision..."
  declare -xg xmlrpc_latest_revision xmlrpc_c_version
  # Fetch the latest version of xmlrpc-c from the advanced tree of SourceForge
  xmlrpc_latest_revision=$(svn info https://svn.code.sf.net/p/xmlrpc-c/code/advanced | grep "Revision:" | awk '{print $2}')
  xmlrpc_c_version=$(curl -s https://sourceforge.net/p/xmlrpc-c/code/HEAD/tree/advanced/version.mk?format=raw | awk -F ' = ' '
/XMLRPC_MAJOR_RELEASE/ { major = $2 }
/XMLRPC_MINOR_RELEASE/ { minor = $2 }
/XMLRPC_POINT_RELEASE/ { point = $2 }
END { printf "%s.%s.%s", major, minor, point }
' | sed 's/ //g')
  # Output the latest xmlrpc-c version and revision
  mflibs::shell::text::cyan "Latest xmlrpc-c version: ${xmlrpc_c_version} (Revision: ${xmlrpc_latest_revision})"
}
