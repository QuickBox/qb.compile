#!/usr/bin/env bash
################################################################################
# @file_name: compile-libvips
# @version: 1.0.1
# @project_name: qb-compile
# @description: Compilation script for libvips and its image decoders
#
# @author: Jason Matthews (JMSolo)
# @author_contact: https://quickbox.io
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
# shellcheck disable=SC2154,SC2016
################################################################################

################################################################################
# @description: Run one build step inside a directory, with its output in the
#   compilation log. A step that fails stops the build and shows the end of the
#   log.
# @arg $1 message naming the step
# @arg $2 directory to run in
# @arg $@ command and its arguments
# @example: qbcompile::libvips::step "Compiling libheif" "${src}" ninja -C build
# @break
################################################################################
qbcompile::libvips::step() {
  local label="$1" dir="$2"
  shift 2
  mflibs::shell::text::cyan "  ${label}..."
  printf '\n>>> %s: %s\n' "${label}" "$*" >>"${mflibs_log_location}"
  (cd "${dir}" && "$@") >>"${mflibs_log_location}" 2>&1 || {
    mflibs::shell::text::red "${label} failed. Last lines of ${mflibs_log_location}:"
    tail -n 25 "${mflibs_log_location}"
    exit 1
  }
}

################################################################################
# @description: Set the build environment. Components are configured for the
#   private prefix and installed into a staging tree, so nothing is written to
#   the system. Tools that only help the build (highway) go to a separate tree
#   that is not packaged. The compiler flags are the distro's own hardened
#   package flags, because these libraries read files from untrusted sources.
# @noargs
# @global: libvips_prefix, libvips_root, libvips_stage, libvips_deps, libvips_pc,
#   libvips_src and the compiler environment
# @example: qbcompile::libvips::environment
# @break
################################################################################
qbcompile::libvips::environment() {
  local builds="${temp_dir:-/opt/qb-compile/builds}"
  declare -xg libvips_prefix="/usr/lib/quickbox/libvips"
  declare -xg libvips_root="${builds}/libvips_root"
  declare -xg libvips_stage="${libvips_root}${libvips_prefix}"
  declare -xg libvips_deps="${builds}/libvips_deps"
  declare -xg libvips_pc="${builds}/libvips_pc"
  declare -xg libvips_src="${builds}/libvips_src"
  rm -rf "${libvips_root}" "${libvips_deps}" "${libvips_pc}" "${libvips_src}"
  mkdir -p "${libvips_stage}/lib" "${libvips_deps}" "${libvips_pc}" "${libvips_src}" || {
    mflibs::shell::text::red "Failed to create the libvips build directories."
    exit 1
  }
  umask 022
  unset LD_LIBRARY_PATH LD_RUN_PATH PKG_CONFIG_SYSROOT_DIR PKG_CONFIG_LIBDIR
  export PATH="/usr/sbin:/usr/bin:/sbin:/bin" CC="/usr/bin/gcc" CXX="/usr/bin/g++"
  export DEB_BUILD_MAINT_OPTIONS="hardening=+bindnow,-format optimize=-lto"
  export DEB_CFLAGS_MAINT_STRIP="-g" DEB_CXXFLAGS_MAINT_STRIP="-g"
  CFLAGS="$(dpkg-buildflags --get CFLAGS) -ffile-prefix-map=${builds}=."
  CXXFLAGS="$(dpkg-buildflags --get CXXFLAGS) -ffile-prefix-map=${builds}=."
  CPPFLAGS="-I${libvips_stage}/include $(dpkg-buildflags --get CPPFLAGS)"
  LDFLAGS="-L${libvips_stage}/lib $(dpkg-buildflags --get LDFLAGS) -Wl,--as-needed"
  export CFLAGS CXXFLAGS CPPFLAGS LDFLAGS
  export PKG_CONFIG_PATH="${libvips_pc}:${libvips_deps}/lib/pkgconfig"
}

################################################################################
# @description: Make the pkg-config files of the staged components usable by the
#   next component: the private prefix is rewritten to its place in the staging
#   tree. The staged files themselves are not changed.
# @noargs
# @example: qbcompile::libvips::refresh_pc
# @break
################################################################################
qbcompile::libvips::refresh_pc() {
  local pc
  for pc in "${libvips_stage}"/lib/pkgconfig/*.pc; do
    [[ -f ${pc} ]] || continue
    sed "s#${libvips_prefix}#${libvips_stage}#g" "${pc}" >"${libvips_pc}/${pc##*/}"
  done
}

################################################################################
# @description: Configure, compile and install one cmake component.
# @arg $1 component name
# @arg $2 install target: stage (packaged) or deps (build only)
# @arg $@ extra cmake arguments
# @example: qbcompile::libvips::cmake libheif stage -DWITH_DAV1D=ON
# @break
################################################################################
qbcompile::libvips::cmake() {
  local name="$1" target="$2" src="${libvips_src}/$1" prefix="${libvips_prefix}" destdir="${libvips_root}"
  shift 2
  if [[ ${target} == "deps" ]]; then
    prefix="${libvips_deps}"
    destdir=""
  fi
  # cmake does not read CPPFLAGS, so the include path and the fortify level go in
  # with the compiler flags.
  qbcompile::libvips::step "Configuring ${name}" "${src}" \
    env CFLAGS="${CFLAGS} ${CPPFLAGS}" CXXFLAGS="${CXXFLAGS} ${CPPFLAGS}" \
    cmake -S . -B build -G Ninja "$@" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${prefix}" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_PREFIX_PATH="${libvips_stage};${libvips_deps}" \
    -DCMAKE_SKIP_INSTALL_RPATH=ON \
    -DBUILD_TESTING=OFF
  qbcompile::libvips::step "Compiling ${name}" "${src}" ninja -C build -j "$(qbcompile::build::jobs)"
  qbcompile::libvips::step "Installing ${name}" "${src}" env DESTDIR="${destdir}" ninja -C build install
  qbcompile::libvips::refresh_pc
}

################################################################################
# @description: Configure, compile and install one autotools component.
# @arg $1 component name
# @arg $@ extra configure arguments
# @example: qbcompile::libvips::autotools libraw --disable-examples
# @break
################################################################################
qbcompile::libvips::autotools() {
  local name="$1" src="${libvips_src}/$1"
  shift
  qbcompile::libvips::step "Configuring ${name}" "${src}" ./configure \
    --prefix="${libvips_prefix}" --libdir="${libvips_prefix}/lib" \
    --disable-static --enable-shared --disable-dependency-tracking "$@"
  qbcompile::libvips::step "Compiling ${name}" "${src}" make -j"$(qbcompile::build::jobs)"
  qbcompile::libvips::step "Installing ${name}" "${src}" make install DESTDIR="${libvips_root}"
  # The .la files name the final prefix, which does not exist while the next
  # component links.
  find "${libvips_stage}/lib" -name '*.la' -delete
  qbcompile::libvips::refresh_pc
}

################################################################################
# @description: Configure, compile and install one meson component.
# @arg $1 component name
# @arg $@ extra meson options
# @example: qbcompile::libvips::meson dav1d -Denable_tools=false
# @break
################################################################################
qbcompile::libvips::meson() {
  local name="$1" src="${libvips_src}/$1"
  shift
  qbcompile::libvips::step "Configuring ${name}" "${src}" meson setup build \
    --buildtype=release --prefix="${libvips_prefix}" --libdir=lib "$@"
  qbcompile::libvips::step "Compiling ${name}" "${src}" ninja -C build -j "$(qbcompile::build::jobs)"
  qbcompile::libvips::step "Installing ${name}" "${src}" env DESTDIR="${libvips_root}" ninja -C build install
  qbcompile::libvips::refresh_pc
}

################################################################################
# @description: Build every component in dependency order.
# @noargs
# @example: qbcompile::libvips::components
# @break
################################################################################
qbcompile::libvips::components() {
  local patch

  # SIMD library, linked statically into jpegli, libjxl and libvips with its
  # symbols kept private. Ubuntu 22.04 ships one that is too old.
  qbcompile::libvips::cmake highway deps \
    -DCMAKE_CXX_VISIBILITY_PRESET=hidden -DCMAKE_VISIBILITY_INLINES_HIDDEN=ON \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DHWY_FORCE_STATIC_LIBS=ON \
    -DHWY_ENABLE_CONTRIB=OFF -DHWY_ENABLE_EXAMPLES=OFF -DHWY_ENABLE_TESTS=OFF

  # HEVC decoder. Releases before 1.0.16 decode HDR HEIC photos wrongly.
  if qbcompile::libvips::included libde265; then
    qbcompile::libvips::cmake libde265 stage \
      -DENABLE_SDL=OFF -DENABLE_DECODER=OFF -DENABLE_ENCODER=OFF
  fi

  # AV1 decoder. libheif needs the settings introduced in 1.0.
  if qbcompile::libvips::included dav1d; then
    qbcompile::libvips::meson dav1d \
      -Denable_tools=false -Denable_tests=false -Dxxhash_muxer=disabled
  fi

  # JPEG. libjpeg.so.62 with the libjpeg-turbo API; the private copy only serves
  # this package.
  for patch in "${libvips_src}"/jpegli-patches/*.patch; do
    qbcompile::libvips::step "Applying ${patch##*/}" "${libvips_src}/jpegli" git apply "${patch}"
  done
  qbcompile::libvips::cmake jpegli stage \
    -DBUILD_SHARED_LIBS=ON \
    -DJPEGLI_ENABLE_DOXYGEN=OFF -DJPEGLI_ENABLE_MANPAGES=OFF \
    -DJPEGLI_ENABLE_BENCHMARK=OFF -DJPEGLI_ENABLE_TOOLS=OFF \
    -DJPEGLI_ENABLE_DEVTOOLS=OFF -DJPEGLI_ENABLE_FUZZERS=OFF \
    -DJPEGLI_ENABLE_JNI=OFF -DJPEGLI_ENABLE_OPENEXR=OFF \
    -DJPEGLI_ENABLE_SJPEG=OFF -DJPEGLI_ENABLE_SKCMS=OFF \
    -DJPEGLI_FORCE_SYSTEM_HWY=ON -DJPEGLI_FORCE_SYSTEM_LCMS2=ON \
    -DJPEGLI_ENABLE_JPEGLI_LIBJPEG=ON -DJPEGLI_INSTALL_JPEGLI_LIBJPEG=ON \
    -DJPEGLI_ENABLE_HWY_AVX3=ON -DJPEGLI_ENABLE_HWY_AVX3_ZEN4=ON \
    -DJPEGLI_LIBJPEG_LIBRARY_SOVERSION="62" -DJPEGLI_LIBJPEG_LIBRARY_VERSION="62.3.0" \
    -DLIBJPEG_TURBO_VERSION_NUMBER=2001005
  # jpegli installs no pkg-config file and libvips asks for one.
  cat >"${libvips_pc}/libjpeg.pc" <<EOF
Name: libjpeg
Description: libjpeg API provided by jpegli
Version: 2.1.5
Libs: -L${libvips_stage}/lib -ljpeg
Cflags: -I${libvips_stage}/include
EOF

  qbcompile::libvips::cmake libjxl stage \
    -DBUILD_SHARED_LIBS=ON \
    -DJPEGXL_ENABLE_DOXYGEN=OFF -DJPEGXL_ENABLE_MANPAGES=OFF \
    -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF \
    -DJPEGXL_ENABLE_TOOLS=OFF -DJPEGXL_ENABLE_JNI=OFF \
    -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_SJPEG=OFF \
    -DJPEGXL_ENABLE_PLUGINS=OFF -DJPEGXL_ENABLE_SKCMS=ON \
    -DJPEGXL_FORCE_SYSTEM_BROTLI=ON -DJPEGXL_FORCE_SYSTEM_HWY=ON \
    -DJPEGXL_ENABLE_HWY_AVX3=ON -DJPEGXL_ENABLE_HWY_AVX3_ZEN4=ON

  # HEIC and AVIF, every codec compiled in. HEVC encoding is left out.
  qbcompile::libvips::cmake libheif stage --preset=release-noplugins \
    -DWITH_LIBDE265=ON -DWITH_DAV1D=ON \
    -DWITH_AOM_ENCODER=ON -DWITH_AOM_DECODER=OFF \
    -DWITH_X265=OFF -DWITH_X264=OFF \
    -DWITH_LIBSHARPYUV=ON -DENABLE_PARALLEL_TILE_DECODING=ON \
    -DWITH_EXAMPLES=OFF -DWITH_GDK_PIXBUF=OFF -DBUILD_DOCUMENTATION=OFF

  # Ultra HDR JPEG
  qbcompile::libvips::cmake libultrahdr stage \
    -DBUILD_SHARED_LIBS=ON \
    -DUHDR_BUILD_EXAMPLES=OFF -DUHDR_BUILD_TESTS=OFF \
    -DUHDR_BUILD_BENCHMARK=OFF -DUHDR_BUILD_FUZZERS=OFF \
    -DUHDR_BUILD_JAVA=OFF -DUHDR_ENABLE_HEIF=OFF \
    -DUHDR_MAX_DIMENSION=65500

  # Camera raw
  qbcompile::libvips::step "Preparing libraw" "${libvips_src}/libraw" autoreconf --install
  qbcompile::libvips::autotools libraw --disable-examples --enable-jpeg --enable-zlib --enable-lcms

  # BMP and PSD, which libvips has no loader for. Every other format has a native
  # libvips loader, so nothing else is compiled in.
  qbcompile::libvips::autotools imagemagick \
    --sysconfdir="${libvips_prefix}/etc" \
    --without-modules --without-utilities --without-magick-plus-plus --without-perl \
    --without-x --disable-docs --disable-opencl \
    --with-threads --with-zlib --with-jpeg --with-png --with-lcms \
    --without-autotrace --without-bzlib --without-djvu --without-dmr --without-dps \
    --without-fftw --without-flif --without-fontconfig --without-fpx --without-freetype \
    --without-gslib --without-gvc --without-heic --without-jbig --without-jxl \
    --without-lqr --without-lzma --without-openexr --without-openjp2 --without-pango \
    --without-raqm --without-raw --without-rsvg --without-thorvg --without-tiff --without-uhdr \
    --without-webp --without-wmf --without-xml --without-zip --without-zstd

  # Automatic features are off, so a missing library is a configure error and an
  # unrelated library on the build host is never picked up.
  qbcompile::libvips::meson libvips \
    -Dauto_features=disabled -Dmodules=disabled -Dintrospection=disabled \
    -Dexamples=false -Dtests=false -Dman=false -Dpo=false -Dtools=true \
    -Dexif=enabled -Dheif=enabled -Dhighway=enabled -Djpeg=enabled \
    -Djpeg-xl=enabled -Dlcms=enabled -Dmagick=enabled -Dopenjpeg=enabled \
    -Dpng=enabled -Draw=enabled -Drsvg=enabled -Dtiff=enabled \
    -Duhdr=enabled -Dwebp=enabled -Dzlib=enabled
}

################################################################################
# @description: Oldest distro release of a component that is good enough. A
#   component without one is always built here.
# @arg $1 component name
# @output: version, or nothing
# @example: qbcompile::libvips::minimum libde265
# @break
################################################################################
qbcompile::libvips::minimum() {
  case "$1" in
  libde265) printf '1.0.16' ;;
  dav1d) printf '1.0.0' ;;
  esac
}

################################################################################
# @description: Whether a component is built here. libde265 and dav1d are taken
#   from the distro when its release is new enough.
# @arg $1 component name
# @return: 0 when the component is built, 1 when the distro package is used
# @example: qbcompile::libvips::included dav1d
# @break
################################################################################
qbcompile::libvips::included() {
  local minimum candidate
  minimum=$(qbcompile::libvips::minimum "$1")
  [[ -n ${minimum} ]] || return 0
  candidate=$(apt-cache policy "lib${1#lib}-dev" 2>/dev/null | awk '$1 == "Candidate:" { print $2 }')
  [[ -z ${candidate} || ${candidate} == "(none)" ]] && return 0
  dpkg --compare-versions "${candidate}" lt "${minimum}"
}

################################################################################
# @description: List the ELF files of the staging tree.
# @noargs
# @output: one path per line
# @example: qbcompile::libvips::elf_files
# @break
################################################################################
qbcompile::libvips::elf_files() {
  local file
  while IFS= read -r -d '' file; do
    readelf -h "${file}" >/dev/null 2>&1 && printf '%s\n' "${file}"
  done < <(find "${libvips_stage}" -type f -print0 | sort -z)
}

################################################################################
# @description: Reduce the staging tree to what a package user needs: the vips
#   tools, the libvips libraries and headers, and the private libraries they
#   load. Each file is stripped and then given a path to the private libraries
#   relative to itself.
# @noargs
# @example: qbcompile::libvips::trim
# @break
################################################################################
qbcompile::libvips::trim() {
  local stage="${libvips_stage}" file soname name link
  local -a queue=(libvips.so.42 libvips-cpp.so.42)
  local -A keep=()

  while [[ ${#queue[@]} -gt 0 ]]; do
    soname="${queue[0]}"
    queue=("${queue[@]:1}")
    [[ -n ${keep[${soname}]:-} || ! -e "${stage}/lib/${soname}" ]] && continue
    keep["${soname}"]=1
    while read -r name; do
      queue+=("${name}")
    done < <(qbcompile::libcurl::needed "${stage}/lib/${soname}")
  done
  if [[ -z ${keep["libvips.so.42"]:-} || -z ${keep["libvips-cpp.so.42"]:-} ]]; then
    mflibs::shell::text::red "libvips.so.42 or libvips-cpp.so.42 was not built; refusing to package."
    exit 1
  fi
  # Each kept library becomes one real file named by its soname.
  mkdir -p "${stage}/lib.keep/pkgconfig"
  for soname in "${!keep[@]}"; do
    cp -L "${stage}/lib/${soname}" "${stage}/lib.keep/${soname}"
    chmod 0644 "${stage}/lib.keep/${soname}"
  done
  for link in libvips libvips-cpp; do
    ln -s "${link}.so.42" "${stage}/lib.keep/${link}.so"
  done
  cp "${stage}/lib/pkgconfig/"{vips,vips-cpp}.pc "${stage}/lib.keep/pkgconfig/"
  cp -r "${stage}"/lib/ImageMagick-* "${stage}/lib.keep/"
  rm -rf "${stage:?}/lib"
  mv "${stage}/lib.keep" "${stage}/lib"

  find "${stage}/include" -mindepth 1 -maxdepth 1 ! -name vips -exec rm -rf {} +
  find "${stage}/bin" -mindepth 1 -maxdepth 1 ! -name vips ! -name vipsheader ! -name vipsthumbnail ! -name vipsedit -exec rm -rf {} +
  find "${stage}/share" -mindepth 1 -maxdepth 1 ! -name 'ImageMagick-*' -exec rm -rf {} +
  find "${stage}" -mindepth 1 -maxdepth 1 ! -name bin ! -name etc ! -name include ! -name lib ! -name share -exec rm -rf {} +

  # Stripping goes first: strip can damage a file whose path was already edited.
  while read -r file; do
    strip --strip-unneeded "${file}" || {
      mflibs::shell::text::red "Failed to strip ${file}."
      exit 1
    }
    name="\$ORIGIN"
    [[ ${file} == "${stage}/bin/"* ]] && name="\$ORIGIN/../lib"
    patchelf --set-rpath "${name}" "${file}" || {
      mflibs::shell::text::red "Failed to set the library path of ${file}."
      exit 1
    }
  done < <(qbcompile::libvips::elf_files)
}

################################################################################
# @description: Write the files that are ours: the pkg-config files, the
#   ImageMagick policy and the licenses. The pkg-config files name only glib, so
#   a program builds against this package without the development packages of
#   every image format, and they add the private library path to what they link.
# @noargs
# @example: qbcompile::libvips::configuration
# @break
################################################################################
qbcompile::libvips::configuration() {
  local stage="${libvips_stage}" pc dir name license policy_dir
  for pc in vips vips-cpp; do
    sed -i -E \
      -e '/^(Requires|Libs)\.private:/d' \
      -e "s#^Libs:.*#Libs: -L\\\${libdir} -Wl,-rpath,\\\${libdir} -l${pc}#" \
      "${stage}/lib/pkgconfig/${pc}.pc"
    if grep -q "${libvips_root}" "${stage}/lib/pkgconfig/${pc}.pc" || ! grep -qxF -- "Libs: -L\${libdir} -Wl,-rpath,\${libdir} -l${pc}" "${stage}/lib/pkgconfig/${pc}.pc"; then
      mflibs::shell::text::red "${pc}.pc was not rewritten correctly."
      exit 1
    fi
  done

  policy_dir=$(find "${stage}/etc" -mindepth 1 -maxdepth 1 -type d -name 'ImageMagick-*' | head -n 1)
  [[ -n ${policy_dir} ]] || {
    mflibs::shell::text::red "The ImageMagick configuration directory is missing."
    exit 1
  }
  cat >"${policy_dir}/policy.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE policymap [
<!ELEMENT policymap (policy)*>
<!ATTLIST policymap xmlns CDATA #FIXED "">
<!ELEMENT policy EMPTY>
<!ATTLIST policy xmlns CDATA #FIXED "">
<!ATTLIST policy domain NMTOKEN #REQUIRED>
<!ATTLIST policy name NMTOKEN #IMPLIED>
<!ATTLIST policy pattern CDATA #IMPLIED>
<!ATTLIST policy rights NMTOKEN #IMPLIED>
<!ATTLIST policy stealth NMTOKEN #IMPLIED>
<!ATTLIST policy value CDATA #IMPLIED>
]>
<!-- libvips uses this ImageMagick for BMP and PSD only. JPEG and PNG can be
     read, because a BMP file may hold a picture in either format. No other
     format, no external program and no file list is allowed. The last rule
     that matches wins. -->
<policymap>
  <policy domain="delegate" rights="none" pattern="*"/>
  <policy domain="filter" rights="none" pattern="*"/>
  <policy domain="path" rights="none" pattern="@*"/>
  <policy domain="coder" rights="none" pattern="*"/>
  <policy domain="coder" rights="read|write" pattern="{BMP,BMP2,BMP3,DIB,PSD,PSB}"/>
  <policy domain="coder" rights="read" pattern="{JPEG,PNG}"/>
</policymap>
EOF

  mkdir -p "${stage}/share/doc"
  for dir in "${libvips_src}"/*/; do
    dir="${dir%/}"
    name="${dir##*/}"
    [[ ${name} == *-patches ]] && continue
    for license in "${dir}"/{LICENSE,COPYING,COPYRIGHT}*; do
      [[ -f ${license} ]] || continue
      mkdir -p "${stage}/share/doc/${name}"
      cp "${license}" "${stage}/share/doc/${name}/"
    done
    [[ -d "${stage}/share/doc/${name}" ]] || {
      mflibs::shell::text::red "No license file found for ${name}."
      exit 1
    }
  done
  cp "${libvips_src}/libjxl/third_party/skcms/LICENSE" "${stage}/share/doc/libjxl/LICENSE.skcms"
  cp "${libvips_src}/jpegli/third_party/libjpeg-turbo/LICENSE.md" "${stage}/share/doc/jpegli/LICENSE.libjpeg-turbo.md"
  # Exact sources of this build
  for name in "${libvips_sources[@]}"; do
    [[ -d "${libvips_src}/${name%%|*}" ]] && printf '%s\n' "${name}"
  done >"${stage}/share/doc/SOURCES"
}

################################################################################
# @description: Check the finished staging tree before it is packaged: nothing
#   lies outside the private prefix, every library resolves and the private
#   copies are the ones in use, and the staged vips reads HEIC, BMP and PSD,
#   reads and writes AVIF, JPEG, JXL and WebP, and refuses ICO, which shows that
#   the packaged ImageMagick policy is the one in force.
# @noargs
# @example: qbcompile::libvips::verify
# @break
################################################################################
qbcompile::libvips::verify() {
  local stage="${libvips_stage}" vips="${libvips_stage}/bin/vips" file line soname path stray version loader check
  check="${temp_dir:-/opt/qb-compile/builds}/libvips_check"

  stray=$(find "${libvips_root}" ! -type d ! -path "${stage}/*" -print -quit)
  [[ -z ${stray} ]] || {
    mflibs::shell::text::red "${stray} lies outside ${libvips_prefix}; refusing to package."
    exit 1
  }

  while read -r file; do
    while read -r line; do
      soname="${line%% *}"
      path="${line#*=> }"
      if [[ ${line} == *"not found"* ]]; then
        mflibs::shell::text::red "${file##*/}: ${soname} is not found."
        exit 1
      fi
      if [[ -e "${stage}/lib/${soname}" && $(readlink -f "${path%% (*}") != "$(readlink -f "${stage}/lib/${soname}")" ]]; then
        mflibs::shell::text::red "${file##*/}: ${soname} resolves to ${path%% (*} instead of the private copy."
        exit 1
      fi
    done < <(ldd "${file}" | sed 's/^[[:space:]]*//' | grep '=>')
  done < <(qbcompile::libvips::elf_files)

  version=$("${vips}" --version 2>&1)
  [[ ${version} == "vips-${libvips_version}"* ]] || {
    mflibs::shell::text::red "The built vips reports '${version}', expected ${libvips_version}."
    exit 1
  }
  for loader in dcrawload gifload heifload jp2kload jpegload jxlload magickload pngload svgload tiffload uhdrload webpload; do
    "${vips}" -l foreign 2>/dev/null | grep -qE "\(${loader}(_base)?\)" || {
      mflibs::shell::text::red "The built vips has no ${loader}."
      exit 1
    }
  done

  rm -rf "${check}"
  mkdir -p "${check}"
  # The build runs in its own shell, so this does not reach another module.
  MAGICK_CONFIGURE_PATH=$(find "${stage}/etc" -mindepth 1 -maxdepth 1 -type d -name 'ImageMagick-*' | head -n 1)
  export MAGICK_CONFIGURE_PATH
  qbcompile::libvips::step "Checking HEIC" "${check}" "${vips}" copy "${libvips_src}/libheif/examples/example.heic" heic.jpg
  qbcompile::libvips::step "Checking AVIF" "${check}" "${vips}" copy "${libvips_src}/libheif/examples/example.avif" avif.jpg
  qbcompile::libvips::step "Checking BMP" "${check}" "${vips}" copy "${libvips_src}/libvips/test/test-suite/images/MARBLES.BMP" bmp.jpg
  qbcompile::libvips::step "Writing PSD" "${check}" "${vips}" magicksave avif.jpg out.psd
  qbcompile::libvips::step "Checking PSD" "${check}" "${vips}" copy out.psd psd.jpg
  qbcompile::libvips::step "Writing AVIF" "${check}" "${vips}" heifsave heic.jpg out.avif --compression av1
  qbcompile::libvips::step "Checking written AVIF" "${check}" "${vips}" copy out.avif avifout.jpg
  qbcompile::libvips::step "Writing JXL" "${check}" "${vips}" copy avif.jpg out.jxl
  qbcompile::libvips::step "Checking JXL" "${check}" "${vips}" copy out.jxl jxl.jpg
  qbcompile::libvips::step "Writing WebP" "${check}" "${vips}" copy avif.jpg out.webp
  qbcompile::libvips::step "Checking WebP" "${check}" "${vips}" copy out.webp webp.jpg
  for file in heic avif avifout bmp psd jxl webp; do
    [[ $("${stage}/bin/vipsheader" -f vips-loader "${check}/${file}.jpg" 2>/dev/null) == "jpegload" ]] || {
      mflibs::shell::text::red "The built vips did not turn ${file} into a JPEG."
      exit 1
    }
  done
  [[ $("${vips}" magickload "${libvips_src}/libvips/test/test-suite/images/favicon.ico" "${check}/ico.png" 2>&1) == *IsCoderAuthorized* ]] || {
    mflibs::shell::text::red "The ImageMagick policy did not refuse an ICO file."
    exit 1
  }
  rm -rf "${check}"
  mflibs::shell::text::green "libvips ${libvips_version}: private libraries in use, every format check passed."
}

################################################################################
# @description: Runtime Depends of the whole staging tree: the packages that own
#   every library its files need and it does not carry itself. libde265 gets its
#   oldest good release, because Debian 13 ships an older one with the same
#   library name next to its security update.
# @noargs
# @output: comma separated package list
# @example: qbcompile::libvips::depends
# @break
################################################################################
qbcompile::libvips::depends() {
  local file soname packages bounded
  packages=$(
    while read -r file; do qbcompile::libcurl::needed "${file}"; done < <(qbcompile::libvips::elf_files) | sort -u |
      while read -r soname; do [[ -e "${libvips_stage}/lib/${soname}" ]] || printf '%s\n' "${soname}"; done |
      qbcompile::libcurl::owners quickbox-libvips
  ) || {
    printf '%s\n' "${packages}"
    return 1
  }
  bounded="libde265-0 (>= $(qbcompile::libvips::minimum libde265))"
  printf '%s\n' "${packages/libde265-0/${bounded}}"
}

################################################################################
# @description: Build, check and package libvips. Runs in its own shell, because
#   it sets compiler flags and a search path the other modules must not inherit.
# @noargs
# @example: (qbcompile::libvips::build)
# @break
################################################################################
qbcompile::libvips::build() {
  qbcompile::libvips::environment
  qbcompile::download::libvips_sources
  qbcompile::libvips::components
  qbcompile::libvips::trim
  qbcompile::libvips::configuration
  qbcompile::libvips::verify

  local depends installed_size partial
  depends=$(qbcompile::libvips::depends) || {
    mflibs::shell::text::red "Failed to read the runtime dependencies: ${depends}"
    exit 1
  }
  installed_size=$(du -sk "${libvips_root}" | awk '{print $1}')
  mkdir -p "${libvips_root}/DEBIAN"
  cat >"${libvips_root}/DEBIAN/control" <<EOF
Package: quickbox-libvips
Version: ${libvips_version}-${libvips_build_rev}
Section: libs
Priority: optional
Architecture: amd64
Maintainer: ${maintainer}
Depends: ${depends}
Recommends: libglib2.0-dev
Installed-Size: ${installed_size}
Description: libvips image library with private image decoders
 libvips with its own copies of the HEIC, AVIF, JPEG XL, Ultra HDR, JPEG, camera
 raw, BMP and PSD decoders. Everything is kept in ${libvips_prefix} and
 the libvips and codec packages of the distribution are left alone. To build
 against it, add ${libvips_prefix}/lib/pkgconfig to PKG_CONFIG_PATH.
EOF
  qbcompile::verify::payload "${libvips_root}" "quickbox-libvips" "libvips.so.42"
  # The package is written next to the build and moved into place only when it is
  # complete, so a failed run never leaves a package behind.
  partial="${temp_dir:-/opt/qb-compile/builds}/${libvips_deb_file##*/}"
  qbcompile::libvips::step "Packaging quickbox-libvips" "${libvips_root}" dpkg-deb --root-owner-group --build "${libvips_root}" "${partial}"
  qbcompile::verify::deb "${partial}"
  mv -f "${partial}" "${libvips_deb_file}" || {
    mflibs::shell::text::red "Failed to store ${libvips_deb_file##*/}."
    exit 1
  }
}

################################################################################
# @description: Function to compile libvips and its image decoders and create the
#   quickbox-libvips .deb package
# @noargs
# @example: qbcompile::compile::libvips
# @break
################################################################################
qbcompile::compile::libvips() {
  declare -xg mflibs_log_location="/opt/qb-compile/logs/libvips_compile.log"
  [[ -f "${mflibs_log_location}" ]] && mv -f "${mflibs_log_location}" "${mflibs_log_location}.previous"
  touch "${mflibs_log_location}"
  qbcompile::get::libvips_version
  declare -xg libvips_deb_storage libvips_deb_file
  libvips_deb_storage="${deb_storage}/${codename}/binary-amd64/libvips"
  libvips_deb_file="${libvips_deb_storage}/quickbox-libvips_${libvips_version}-${libvips_build_rev}_amd64.deb"
  mkdir -p "${libvips_deb_storage}"
  qbcompile::check_existing_deb_or_binary "${libvips_deb_file}" || return 0
  declare -xgi skip_compilation_processes=0
  # Create a screen session for the compilation process log
  screen -dmS libvips_compile bash -c "tail -f ${mflibs_log_location}"
  mflibs::shell::text::white::sl "libvips compilation log: "
  mflibs::shell::text::cyan "screen -r libvips_compile"
  mflibs::shell::text::blue "Initiating compilation for libvips..."
  (qbcompile::libvips::build) || {
    screen -S libvips_compile -X quit >/dev/null
    exit 1
  }
  declare -xg libvips_deb_md5_hash
  libvips_deb_md5_hash=$(md5sum "${libvips_deb_file}" | awk '{ print $1 }')
  mflibs::shell::text::green "MD5 checksum of the quickbox-libvips package: ${libvips_deb_md5_hash}"
  # Close the screen session
  screen -S libvips_compile -X quit >/dev/null
}
