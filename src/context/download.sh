#!/usr/bin/env bash
################################################################################
# @file_name: download
# @version: 1.0.15
# @project_name: qb-compile
# @description: Download context for qb-compile script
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
# @description: Download a GitHub branch or tag archive and unpack its contents
#   (without the top-level directory) into a destination directory.
# @arg $1: repository (owner/name)
# @arg $2: branch or tag
# @arg $3: destination directory
# @example: qbcompile::download::github_archive QuickBox/qb.compile main /tmp/qbcompile
# @break
################################################################################
qbcompile::download::github_archive() {
  local repo="$1" ref="$2" dest="$3" work
  [[ ${repo} =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { mflibs::shell::text::red "Invalid repository: ${repo}" && return 1; }
  [[ ${ref} =~ ^[A-Za-z0-9._/-]+$ ]] || { mflibs::shell::text::red "Invalid branch or tag: ${ref}" && return 1; }
  work=$(mktemp -d -t qbcompile-archive-XXXX)
  curl -fsSL -o "${work}/archive.zip" "https://github.com/${repo}/archive/${ref}.zip" || { rm -rf "${work}" && return 1; }
  unzip -q "${work}/archive.zip" -d "${work}/unpacked" || { rm -rf "${work}" && return 1; }
  mkdir -p "${dest}"
  # GitHub archives hold a single top-level directory (<name>-<ref>)
  cp -a "${work}"/unpacked/*/. "${dest}/" || { rm -rf "${work}" && return 1; }
  rm -rf "${work}"
}

################################################################################
# @description: Function to download the latest qb-compile from GitHub. Set
#   QBCOMPILE_REPO (owner/name) and QBCOMPILE_REF (branch or tag) to use a fork.
# @noargs
# @example: qbcompile::download::qb-compile
# @break
################################################################################
qbcompile::download::qb-compile() {
  if [[ ! -d /opt/qb-compile ]]; then
    sudo mkdir -p /opt/qb-compile
  fi
  mflibs::shell::text::blue "Downloading the latest qb-compile project..."
  local tmp_dir
  tmp_dir=$(mktemp -d -t qbcompile-XXXX)
  qbcompile::download::github_archive "${QBCOMPILE_REPO:-QuickBox/qb.compile}" "${QBCOMPILE_REF:-main}" "${tmp_dir}/qb-compile" || { mflibs::shell::text::red "Failed to download qb-compile archive." && exit 1; }
  # Properly rsync the unpacked project to /opt/qb-compile
  mflibs::shell::text::blue "Deploying qb-compile to /opt/qb-compile..."
  # Install rsync if not present
  if ! command -v rsync >/dev/null 2>&1; then
    mflibs::shell::text::yellow "rsync not found. Installing rsync..."
    if ! (sudo apt-get update && sudo apt-get install -y rsync); then
      mflibs::shell::text::red "Failed to install rsync."
      exit 1
    fi
  fi
  rsync -a --exclude='.git/' "${tmp_dir}/qb-compile/" "/opt/qb-compile/" || { mflibs::shell::text::red "Failed to deploy qb-compile to /opt/qb-compile." && exit 1; }
  # Clean up
  rm -rf "${tmp_dir}"
  mflibs::shell::text::green "qb-compile downloaded to /opt/qb-compile"
}

################################################################################
# @description: Function to download the libcurl source tarball and verify its
#   signature against the curl release key (Daniel Stenberg). The key is fetched
#   from its published location, and only a good signature from the pinned
#   primary key fingerprint is accepted.
# @noargs
# @example: qbcompile::download::libcurl_tarball
# @break
################################################################################
qbcompile::download::libcurl_tarball() {
  local curl_release_fpr="27EDEAF22F3ABCEB50DB9A125CC908FDB71E12C2"
  local tarball="${temp_dir:-/opt/qb-compile/builds}/curl-${libcurl_version}.tar.xz"
  local gnupg_home status
  mflibs::shell::text::blue "Downloading libcurl ${libcurl_version} source..."
  rm -f "${tarball}" "${tarball}.asc"
  if ! curl -fsSL -o "${tarball}" "https://curl.se/download/curl-${libcurl_version}.tar.xz" ||
    ! curl -fsSL -o "${tarball}.asc" "https://curl.se/download/curl-${libcurl_version}.tar.xz.asc"; then
    mflibs::shell::text::red "Failed to download the libcurl ${libcurl_version} tarball or its signature."
    exit 1
  fi
  gnupg_home=$(mktemp -d -t qbcompile-gnupg-XXXX)
  chmod 0700 "${gnupg_home}"
  if ! curl -fsSL "https://daniel.haxx.se/mykey.asc" | gpg --batch --quiet --homedir "${gnupg_home}" --import >/dev/null 2>&1; then
    rm -rf "${gnupg_home}"
    mflibs::shell::text::red "Failed to import the curl release key."
    exit 1
  fi
  status=$(gpg --batch --homedir "${gnupg_home}" --status-fd 1 --verify "${tarball}.asc" "${tarball}" 2>/dev/null || true)
  gpgconf --homedir "${gnupg_home}" --kill all >/dev/null 2>&1 || true
  rm -rf "${gnupg_home}"
  if ! grep -q '^\[GNUPG:\] GOODSIG ' <<<"${status}" ||
    [[ $(awk '$2 == "VALIDSIG" { print $NF; exit }' <<<"${status}") != "${curl_release_fpr}" ]]; then
    mflibs::shell::text::red "libcurl ${libcurl_version} signature is not a good signature from the curl release key; refusing to build."
    exit 1
  fi
  mflibs::shell::text::green "Verified curl-${libcurl_version}.tar.xz against the curl release key."
}

################################################################################
# @description: Fetch one commit of a GitHub repository, without its history, and
#   confirm that exact commit is checked out. Submodules are fetched at the
#   commit the repository records for them.
# @arg $1: repository (owner/name)
# @arg $2: full commit id
# @arg $3: destination directory
# @arg $@: optional submodule paths
# @return: 0 on success, 1 otherwise
# @example: qbcompile::download::pinned_commit libvips/libvips "${commit}" "${dir}"
# @break
################################################################################
qbcompile::download::pinned_commit() {
  local repo="$1" commit="$2" dest="$3" attempt fetched=false
  shift 3
  [[ ${commit} =~ ^[0-9a-f]{40}$ ]] || return 1
  for attempt in 1 2 3; do
    rm -rf "${dest}"
    if git init -q "${dest}" &&
      git -C "${dest}" remote add origin "https://github.com/${repo}.git" &&
      timeout 900 git -C "${dest}" fetch -q --depth 1 origin "${commit}" &&
      git -C "${dest}" checkout -q --detach FETCH_HEAD &&
      { [[ $# -eq 0 ]] || timeout 900 git -C "${dest}" submodule update --init --depth 1 -- "$@"; }; then
      fetched=true
      break
    fi
    sleep $((attempt * 5))
  done
  [[ ${fetched} == true && $(git -C "${dest}" rev-parse HEAD) == "${commit}" ]]
}

################################################################################
# @description: Download a GNU release tarball and check its signature. The key
#   comes from the GNU keyring, and only a good signature by the pinned primary
#   key is accepted. A key that expired after it signed is accepted too.
# @arg $1: path below https://ftp.gnu.org/gnu/
# @arg $2: primary key fingerprint of the release manager
# @arg $3: destination directory, which also keeps the keyring
# @return: 0 on success, 1 otherwise
# @example: qbcompile::download::gnu_tarball "glibc/glibc-2.41.tar.xz" "${fpr}" "${dir}"
# @break
################################################################################
qbcompile::download::gnu_tarball() {
  local path="$1" fingerprint="$2" dest="$3" mirror status
  local file="${dest}/${path##*/}" keyring="${dest}/gnu-keyring.gpg"
  for mirror in https://ftp.gnu.org/gnu https://ftpmirror.gnu.org; do
    if curl -fsSL --retry 3 --max-time 300 -o "${keyring}" "${mirror}/gnu-keyring.gpg" &&
      curl -fsSL --retry 3 --max-time 900 -o "${file}" "${mirror}/${path}" &&
      curl -fsSL --retry 3 --max-time 60 -o "${file}.sig" "${mirror}/${path}.sig"; then
      status=$(gpgv --status-fd 1 --keyring "${keyring}" "${file}.sig" "${file}" 2>/dev/null || true)
      if grep -qE '^\[GNUPG:\] (GOODSIG|EXPKEYSIG) ' <<<"${status}" &&
        [[ $(awk '$2 == "VALIDSIG" { print $NF; exit }' <<<"${status}") == "${fingerprint}" ]]; then
        return 0
      fi
    fi
  done
  return 1
}

################################################################################
# @description: Function to download the sources of the private glibc package:
#   the signed glibc and GCC releases, and the fixes of the glibc release branch
#   as the difference between two pinned commits, applied to the signed release.
# @noargs
# @example: qbcompile::download::glibc_sources
# @break
################################################################################
qbcompile::download::glibc_sources() {
  local repo="${glibc_src}/release-branch" patch="${glibc_src}/release-branch.patch" url commit
  local glibc="glibc-${glibc_version}" gcc="gcc-${glibc_gcc_version}"
  mflibs::shell::text::cyan "  Downloading ${glibc} and ${gcc}..."
  if ! qbcompile::download::gnu_tarball "glibc/${glibc}.tar.xz" "${glibc_release_fpr}" "${glibc_src}" ||
    ! qbcompile::download::gnu_tarball "gcc/${gcc}/${gcc}.tar.xz" "${glibc_gcc_release_fpr}" "${glibc_src}"; then
    mflibs::shell::text::red "Failed to download ${glibc} or ${gcc}, or its signature is not from the pinned release key."
    exit 1
  fi
  mflibs::shell::text::green "Verified ${glibc}.tar.xz and ${gcc}.tar.xz against the GNU release keys."
  mkdir -p "${glibc_src}/glibc" "${glibc_src}/gcc"
  qbcompile::libvips::step "Unpacking ${glibc}" "${glibc_src}" tar -xf "${glibc}.tar.xz" -C glibc --strip-components=1
  qbcompile::libvips::step "Unpacking ${gcc}" "${glibc_src}" tar -xf "${gcc}.tar.xz" -C gcc --strip-components=1

  git init -q "${repo}"
  for commit in "${glibc_base_commit}" "${glibc_branch_commit}"; do
    # The GitHub mirror can be some days behind.
    for url in https://sourceware.org/git/glibc.git https://github.com/bminor/glibc.git; do
      timeout 900 git -C "${repo}" fetch -q --depth 1 "${url}" "${commit}" >>"${mflibs_log_location}" 2>&1 && break
    done
    git -C "${repo}" cat-file -e "${commit}^{commit}" 2>/dev/null || {
      mflibs::shell::text::red "Failed to download glibc commit ${commit}."
      exit 1
    }
  done
  git -C "${repo}" diff --binary "${glibc_base_commit}" "${glibc_branch_commit}" >"${patch}"
  [[ -s ${patch} ]] || {
    mflibs::shell::text::red "The glibc release branch has no changes; check the pinned commits."
    exit 1
  }
  qbcompile::libvips::step "Applying the release branch fixes" "${glibc_src}/glibc" \
    patch --strip=1 --fuzz=0 --input="${patch}"
  # The patch holds the generated configure scripts too; they must not look older
  # than the files they come from.
  find "${glibc_src}/glibc" -name configure -exec touch {} +
}

################################################################################
# @description: Function to download the source of libvips and every component
#   built with it, at the pins in qbcompile::get::libvips_version.
# @noargs
# @example: qbcompile::download::libvips_sources
# @break
################################################################################
qbcompile::download::libvips_sources() {
  local entry name repo commit release submodules sum file
  local -a modules
  for entry in "${libvips_sources[@]}"; do
    IFS='|' read -r name repo commit release submodules <<<"${entry}"
    qbcompile::libvips::included "${name}" || continue
    read -ra modules <<<"${submodules}"
    mflibs::shell::text::cyan "  Downloading ${name} ${release}..."
    qbcompile::download::pinned_commit "${repo}" "${commit}" "${libvips_src}/${name}" "${modules[@]}" >>"${mflibs_log_location}" 2>&1 || {
      mflibs::shell::text::red "Failed to download ${name} at commit ${commit}."
      exit 1
    }
  done
  mkdir -p "${libvips_src}/jpegli-patches"
  for entry in "${libvips_patches[@]}"; do
    IFS='|' read -r name sum <<<"${entry}"
    file="${libvips_src}/jpegli-patches/${name}"
    if ! curl -fsSL --retry 3 --max-time 60 -o "${file}" "${libvips_patch_url}/${name}" ||
      ! sha256sum --status -c - <<<"${sum}  ${file}"; then
      mflibs::shell::text::red "Failed to download ${name}, or its checksum does not match."
      exit 1
    fi
  done
  mflibs::shell::text::green "Downloaded the libvips sources."
}

################################################################################
# @description: Function to download the latest libtorrent tarball
# @noargs
# @example: qbcompile::download::libtorrent_tarball
# @break
################################################################################
qbcompile::download::libtorrent_tarball() {
  mflibs::shell::text::blue "Downloading libtorrent tarball..."
  # Set the libtorrent version
  qbcompile::get::libtorrent_version 2>&1
  # Find which rtorrent release contains this libtorrent version
  mflibs::shell::text::cyan "Searching for rtorrent release containing libtorrent ${libtorrent_version}..."
  local rtorrent_release_tag
  rtorrent_release_tag=$(curl -s https://api.github.com/repos/rakshasa/rtorrent/releases | jq -r --arg ltver "libtorrent-${libtorrent_version}.tar.gz" '.[] | select(.assets[].name == $ltver) | .tag_name' | head -n 1)
  if [[ -z "${rtorrent_release_tag}" ]]; then
    mflibs::shell::text::red "Failed to find rtorrent release containing libtorrent ${libtorrent_version}"
    mflibs::shell::text::yellow "Available libtorrent versions in rtorrent releases:"
    curl -s https://api.github.com/repos/rakshasa/rtorrent/releases | jq -r '.[] | "\(.tag_name): " + (.assets[] | select(.name | startswith("libtorrent")) | .name)' | head -20
    exit 1
  fi
  mflibs::shell::text::cyan "Found in rtorrent release: ${rtorrent_release_tag}"
  # Download from rtorrent releases
  local libtorrent_tarball_url="https://github.com/rakshasa/rtorrent/releases/download/${rtorrent_release_tag}/libtorrent-${libtorrent_version}.tar.gz"
  mflibs::shell::text::cyan "Downloading from: ${libtorrent_tarball_url}"
  wget "${libtorrent_tarball_url}" -O "${temp_dir:-/opt/qb-compile/builds}/libtorrent-${libtorrent_version}.tar.gz" 2>&1 | sudo tee -a "${mflibs_log_location}" >/dev/null
  if [[ ${PIPESTATUS[0]} -ne 0 ]]; then
    mflibs::shell::text::red "Failed to download libtorrent tarball."
    exit 1
  fi
  mflibs::shell::text::green "Downloaded libtorrent-${libtorrent_version}.tar.gz"
}

################################################################################
# @description: Function to download the latest stable qBittorrent tarball
# @noargs
# @example: qbcompile::download::qbittorrent_tarball
# @break
################################################################################
qbcompile::download::qbittorrent_tarball() {
  # Fetch the latest stable qBittorrent version
  if ! qbcompile::get::qbittorrent_version || [[ -z ${latest_qbittorrent_tag} ]]; then
    mflibs::shell::text::red "Failed to get the latest stable qBittorrent version." && exit 1
  fi
  [[ -d "qBittorrent-${latest_qbittorrent_tag}" ]] && rm -rf "qBittorrent-${latest_qbittorrent_tag}"
  mflibs::shell::text::blue "Downloading qBittorrent source archive for version ${latest_qbittorrent_tag}..."
  local tarball_url="https://github.com/qbittorrent/qBittorrent/archive/refs/tags/${latest_qbittorrent_tag}.tar.gz"
  curl -L -o "qBittorrent-${latest_qbittorrent_tag}.tar.gz" "${tarball_url}" 2>&1 | sudo tee -a "${mflibs_log_location}" >/dev/null
  if [[ ${PIPESTATUS[0]} -ne 0 ]]; then
    mflibs::shell::text::red "Failed to download the qBittorrent tarball."
    exit 1
  fi
  mflibs::shell::text::green "Downloaded qBittorrent-${latest_qbittorrent_tag}.tar.gz"
  mflibs::log "tar -xzf qBittorrent-${latest_qbittorrent_tag}.tar.gz"
  cd "qBittorrent-${latest_qbittorrent_tag}" || { mflibs::shell::text::red "Failed to enter qBittorrent directory." && exit 1; }
}

################################################################################
# @description: Function to download the latest rtorrent tarball
# @noargs
# @example: qbcompile::download::rtorrent_tarball
# @break
################################################################################
qbcompile::download::rtorrent_tarball() {
  mflibs::shell::text::blue "Downloading the latest rTorrent tarball..."
  # Set the version
  qbcompile::get::rtorrent_version 2>&1
  # Define the URL for the rTorrent tarball
  local rtorrent_tarball_url="https://github.com/rakshasa/rtorrent/releases/download/v${rtorrent_version}/rtorrent-${rtorrent_version}.tar.gz"
  # Download the rTorrent tarball
  wget "${rtorrent_tarball_url}" -O "${temp_dir:-/opt/qb-compile/builds}/rtorrent-${rtorrent_version}.tar.gz" 2>&1 | sudo tee -a "${mflibs_log_location}" >/dev/null
  [[ ${PIPESTATUS[0]} -eq 0 ]] || { mflibs::shell::text::red "Failed to download rTorrent tarball." && exit 1; }
  mflibs::shell::text::green "Downloaded rtorrent-${rtorrent_version}.tar.gz"
}
