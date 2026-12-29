#!/usr/bin/env bash
################################################################################
# @file_name: compile-glibc
# @version: 1.0.0
# @project_name: qb-compile
# @description: Compilation script for a private glibc and C++ runtime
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
# shellcheck disable=SC2154
################################################################################

################################################################################
# @description: Set the build environment. Both libraries are configured for the
#   private prefix and installed into a staging tree, so nothing is written to
#   the system. Each project chooses its own hardening flags, so the compiler
#   flags of the shell are cleared.
# @noargs
# @global: glibc_prefix, glibc_root, glibc_stage, glibc_src, glibc_install,
#   glibc_check
# @example: qbcompile::glibc::environment
# @break
################################################################################
qbcompile::glibc::environment() {
  local builds="${temp_dir:-/opt/qb-compile/builds}"
  declare -xg glibc_prefix="/usr/lib/quickbox/glibc"
  declare -xg glibc_root="${builds}/glibc_root"
  declare -xg glibc_stage="${glibc_root}${glibc_prefix}"
  declare -xg glibc_src="${builds}/glibc_src"
  declare -xg glibc_install="${builds}/glibc_install"
  declare -xg glibc_check="${builds}/glibc_check"
  umask 022
  rm -rf "${glibc_root}" "${glibc_src}" "${glibc_install}" "${glibc_check}"
  mkdir -p "${glibc_stage}/lib" "${glibc_src}" "${glibc_install}" "${glibc_check}" || {
    mflibs::shell::text::red "Failed to create the glibc build directories."
    exit 1
  }
  unset LD_LIBRARY_PATH LD_RUN_PATH LIBRARY_PATH CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH
  unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS GCONV_PATH LOCPATH
  export PATH="/usr/sbin:/usr/bin:/sbin:/bin" CC="/usr/bin/gcc" CXX="/usr/bin/g++" LC_ALL=C
}

################################################################################
# @description: Compile glibc for the private prefix.
#   Its loader reads no library cache: the system's cache names the system's own
#   libc, libm and libstdc++. It searches a fixed list instead, with the private
#   directory first and the system's library directories after it, so a program
#   needs no library path and no environment variable to get the private copies.
#   Locales, time zones and translations are read from the system.
# @noargs
# @example: qbcompile::glibc::libc
# @break
################################################################################
qbcompile::glibc::libc() {
  local build="${glibc_src}/build-glibc" multiarch="x86_64-linux-gnu"
  mkdir -p "${build}"
  cat >"${build}/configparms" <<EOF
complocaledir = /usr/lib/locale
localedir = /usr/share/locale
i18ndir = /usr/share/i18n
zonedir = /usr/share/zoneinfo
localtime-file = /etc/localtime
user-defined-trusted-dirs = /lib/${multiarch} /usr/lib/${multiarch} /lib /usr/lib /usr/local/lib/${multiarch} /usr/local/lib
EOF
  qbcompile::libvips::step "Configuring glibc" "${build}" "${glibc_src}/glibc/configure" \
    --prefix="${glibc_prefix}" --sysconfdir="${glibc_prefix}/etc" --localstatedir=/var \
    --with-pkgversion="QuickBox ${glibc_version}-${glibc_build_rev}" \
    --enable-stack-protector=strong --enable-fortify-source=2 --enable-bind-now \
    --disable-werror --disable-profile --disable-build-nscd --disable-timezone-tools
  qbcompile::libvips::step "Compiling glibc" "${build}" make -j"$(qbcompile::build::jobs)"
  qbcompile::libvips::step "Installing glibc" "${build}" make install install_root="${glibc_install}"
}

################################################################################
# @description: Compile the C++ runtime (libstdc++ and libgcc_s). The compiler
#   itself is built only to produce these two libraries and is not packaged.
# @noargs
# @example: qbcompile::glibc::cxx_runtime
# @break
################################################################################
qbcompile::glibc::cxx_runtime() {
  local build="${glibc_src}/build-gcc" flags="-O2 -g0 -fstack-protector-strong"
  mkdir -p "${build}"
  qbcompile::libvips::step "Configuring the C++ runtime" "${build}" \
    env CFLAGS="-O2 -g0" CXXFLAGS="-O2 -g0" \
    "${glibc_src}/gcc/configure" --prefix="${glibc_prefix}" \
    --enable-languages=c,c++ --disable-bootstrap --disable-multilib --disable-nls \
    --disable-lto --disable-plugin --disable-libsanitizer --disable-libgomp \
    --disable-libquadmath --disable-libssp --disable-libatomic --disable-libitm \
    --disable-libvtv --disable-libcc1 --enable-libstdcxx-time=yes \
    --with-libstdcxx-zoneinfo=/usr/share/zoneinfo --with-system-zlib \
    --with-pkgversion="QuickBox"
  qbcompile::libvips::step "Compiling the C++ runtime" "${build}" \
    make -j"$(qbcompile::build::jobs)" CFLAGS_FOR_TARGET="${flags}" CXXFLAGS_FOR_TARGET="${flags}" \
    LDFLAGS_FOR_TARGET="-Wl,-z,relro,-z,now" \
    all-gcc all-target-libgcc all-target-libstdc++-v3
  qbcompile::libvips::step "Installing the C++ runtime" "${build}" \
    make DESTDIR="${glibc_install}" install-target-libgcc install-target-libstdc++-v3
}

################################################################################
# @description: Fill the staging tree with what a running program loads: the
#   loader, every shared library of glibc, its character set converters and the
#   C++ runtime. All libraries lie in one directory, which the loader searches
#   first. Programs, headers and static libraries are left out.
# @noargs
# @example: qbcompile::glibc::collect
# @break
################################################################################
qbcompile::glibc::collect() {
  local installed="${glibc_install}${glibc_prefix}" stage="${glibc_stage}" file name mode
  # Each library becomes one real file under the name programs ask for.
  for file in "${installed}"/lib/lib*.so.[0-9]* "${installed}/lib/ld-linux-x86-64.so.2" \
    "${installed}/lib64/libstdc++.so.6" "${installed}/lib64/libgcc_s.so.1"; do
    cp -L "${file}" "${stage}/lib/" || {
      mflibs::shell::text::red "${file##*/} was not built; refusing to package."
      exit 1
    }
  done
  cp -r "${installed}/lib/gconv" "${stage}/lib/" || {
    mflibs::shell::text::red "The character set converters were not built."
    exit 1
  }
  while IFS= read -r -d '' file; do
    name="${file##*/}"
    mode=0644
    [[ ${name} == ld-linux-x86-64.so.2 || ${name} == libc.so.6 ]] && mode=0755
    if readelf -h "${file}" >/dev/null 2>&1; then
      strip --strip-unneeded "${file}" || {
        mflibs::shell::text::red "Failed to strip ${name}."
        exit 1
      }
    fi
    chmod "${mode}" "${file}"
  done < <(find "${stage}/lib" -type f -print0)
  # An index of the converters, so that programs do not read every list.
  qbcompile::libvips::step "Indexing the character sets" "${glibc_src}/build-glibc" \
    ./elf/ld.so --library-path "${stage}/lib" ./iconv/iconvconfig --prefix="${glibc_root}"

  mkdir -p "${stage}/share/doc/glibc" "${stage}/share/doc/gcc"
  if ! cp "${glibc_src}/glibc/"{COPYING,COPYING.LIB,LICENSES} "${stage}/share/doc/glibc/" ||
    ! cp "${glibc_src}/gcc/"{COPYING3,COPYING.RUNTIME} "${stage}/share/doc/gcc/"; then
    mflibs::shell::text::red "The license files are missing."
    exit 1
  fi
  # Exact sources of this build
  cat >"${stage}/share/doc/SOURCES" <<EOF
glibc ${glibc_version}: https://ftp.gnu.org/gnu/glibc/glibc-${glibc_version}.tar.xz
  with the changes from commit ${glibc_base_commit}
  to commit ${glibc_branch_commit}
  of branch release/${glibc_version}/master in https://sourceware.org/git/glibc.git
libstdc++ and libgcc ${glibc_gcc_version}: https://ftp.gnu.org/gnu/gcc/gcc-${glibc_gcc_version}/gcc-${glibc_gcc_version}.tar.xz
EOF
}

################################################################################
# @description: Write and compile the two test programs. They are ordinary
#   programs of the build host whose interpreter is the private loader.
# @noargs
# @example: qbcompile::glibc::test_programs
# @break
################################################################################
qbcompile::glibc::test_programs() {
  cat >"${glibc_check}/check.c" <<'EOF'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <gnu/libc-version.h>
#include <iconv.h>
#include <langinfo.h>
#include <locale.h>
#include <math.h>
#include <netdb.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <wchar.h>

static int failed;
static void check(int ok, const char *what)
{
  printf("%s %s\n", ok ? "ok" : "FAILED", what);
  failed |= !ok;
}

/* Arguments: expected version, private directory, host name, UTF-8 locales. */
int main(int argc, char **argv)
{
  static const char *const own[] = {"/libc.so", "/libm.so", "/ld-linux", "/libstdc++", "/libgcc_s", "/libresolv"};
  struct addrinfo hints = {.ai_socktype = SOCK_STREAM}, *found = NULL;
  char text[512], *in = "\x93\xfa\x96\x7b", *out = text;
  size_t in_left = 4, out_left = sizeof text, n;
  wchar_t wide[8];
  struct tm local;
  time_t summer = 1751371200;
  iconv_t converter;
  FILE *maps;
  int i, rc;

  check(!strcmp(gnu_get_libc_version(), argv[1]), "version of the running glibc");
  check(floor(sqrt(atof("17"))) == 4, "math");
  check(getpwnam("root") != NULL, "account lookup");
  getpwnam("no-such-account");
  rc = getaddrinfo(argv[3], "443", &hints, &found);
  check(rc == 0 && found, rc ? gai_strerror(rc) : "DNS name");
  for (i = 4; i < argc; i++) {
    int ok = setlocale(LC_ALL, argv[i]) && !strcmp(nl_langinfo(CODESET), "UTF-8") &&
             mbstowcs(wide, "\xe6\x97\xa5\xc3\xa9", 8) == 2 && wide[0] == 0x65e5 &&
             strcoll("a", "b") < 0;
    snprintf(text, sizeof text, "locale %s", argv[i]);
    check(ok, text);
  }
  converter = iconv_open("UTF-8", "SHIFT_JIS");
  check(converter != (iconv_t)-1 && iconv(converter, &in, &in_left, &out, &out_left) != (size_t)-1 &&
            !memcmp(text, "\xe6\x97\xa5\xe6\x9c\xac", 6), "character set conversion");
  setenv("TZ", "Europe/Paris", 1);
  tzset();
  localtime_r(&summer, &local);
  check(local.tm_hour == 14, "time zone data");
  check(dlopen("libz.so.1", RTLD_NOW) != NULL, "a library of the system");
  check(dlopen("libstdc++.so.6", RTLD_NOW) != NULL, "the C++ library by name");
  maps = fopen("/proc/self/maps", "r");
  check(maps != NULL, "list of loaded libraries");
  while (maps && fgets(text, sizeof text, maps)) {
    char *path = strchr(text, '/'), *name = strrchr(text, '/');
    if (!path)
      continue;
    path[strcspn(path, "\n")] = 0;
    for (n = 0; n < sizeof own / sizeof *own; n++)
      if (!strncmp(name, own[n], strlen(own[n])) && strncmp(path, argv[2], strlen(argv[2]))) {
        printf("%s\n", path);
        check(0, "private copy in use");
      }
  }
  return failed;
}
EOF
  cat >"${glibc_check}/check.cc" <<'EOF'
#include <algorithm>
#include <iostream>
#include <locale>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

int main()
{
  std::string caught;
  std::thread worker([&] {
    try {
      std::vector<int>().at(3);
    } catch (const std::out_of_range &) {
      caught = "exception";
    }
  });
  worker.join();
  std::vector<std::string> names{"b", "a"};
  std::sort(names.begin(), names.end());
  std::ostringstream text;
  text.imbue(std::locale("C.UTF-8"));
  text << caught << ' ' << names[0] << ' ' << 1.5;
  std::cout << text.str() << std::endl;
  return text.str() == "exception a 1.5" ? 0 : 1;
}
EOF
  qbcompile::libvips::step "Compiling the C test program" "${glibc_check}" \
    "${CC}" -O2 check.c -o check-c -lm -ldl "-Wl,--dynamic-linker=${glibc_prefix}/lib/ld-linux-x86-64.so.2"
  qbcompile::libvips::step "Compiling the C++ test program" "${glibc_check}" \
    "${CXX}" -O2 -pthread check.cc -o check-cc "-Wl,--dynamic-linker=${glibc_prefix}/lib/ld-linux-x86-64.so.2"
}

################################################################################
# @description: Run a command that sees the staging tree at the private prefix.
#   The loader has that path built in, so the libraries can only be tested
#   there. The mount is visible to this command alone.
# @arg $@ command and its arguments
# @example: qbcompile::glibc::in_place /usr/lib/quickbox/glibc/lib/ld-linux-x86-64.so.2 --version
# @break
################################################################################
qbcompile::glibc::in_place() {
  # shellcheck disable=SC2016
  unshare --mount --propagation private bash -c \
    'mount --bind "$1" "$2" && shift 2 && exec "$@"' in_place "${glibc_stage}" "${glibc_prefix}" "$@"
}

################################################################################
# @description: Check the finished staging tree before it is packaged: nothing
#   lies outside the private prefix, no file is set-uid or set-gid, the symbol
#   versions newer programs ask for are there, the loader starts, and a C and a
#   C++ program run on it with DNS, UTF-8 locales, a character set, a time zone
#   and a library of the system.
# @noargs
# @example: qbcompile::glibc::verify
# @break
################################################################################
qbcompile::glibc::verify() {
  local loader="${glibc_prefix}/lib/ld-linux-x86-64.so.2" stray diagnostics line
  local -a locales=()

  stray=$(find "${glibc_root}" ! -type d ! -path "${glibc_stage}/*" -print -quit)
  [[ -z ${stray} ]] || {
    mflibs::shell::text::red "${stray} lies outside ${glibc_prefix}; refusing to package."
    exit 1
  }
  stray=$(find "${glibc_root}" ! -type l -perm /7022 -print -quit)
  [[ -z ${stray} ]] || {
    mflibs::shell::text::red "${stray} is set-uid, set-gid, sticky or writable by others; refusing to package."
    exit 1
  }
  if ! readelf -W --version-info "${glibc_stage}/lib/libc.so.6" | grep -q "Name: GLIBC_2\.38\b" ||
    ! readelf -W --version-info "${glibc_stage}/lib/libstdc++.so.6" | grep -q 'Name: GLIBCXX_3\.4\.32\b'; then
    mflibs::shell::text::red "GLIBC_2.38 or GLIBCXX_3.4.32 is missing from the built libraries."
    exit 1
  fi

  mapfile -t locales < <(locale -a 2>/dev/null | grep -iE '\.utf-?8$')
  [[ ${#locales[@]} -gt 0 ]] || {
    mflibs::shell::text::red "This host has no UTF-8 locale to test with."
    exit 1
  }
  qbcompile::glibc::test_programs
  (
    trap 'rmdir "${glibc_prefix}" "${glibc_prefix%/*}" 2>/dev/null' EXIT
    mkdir -p "${glibc_prefix}"
    qbcompile::libvips::step "Checking the loader" "${glibc_check}" qbcompile::glibc::in_place "${loader}" --version
    diagnostics=$(qbcompile::glibc::in_place "${loader}" --list-diagnostics) || exit 1
    for line in "path.system_dirs[0x0]=\"${glibc_prefix}/lib/\"" \
      'path.system_dirs[0x1]="/lib/x86_64-linux-gnu/"' "path.sysconfdir=\"${glibc_prefix}/etc\""; do
      grep -qxF "${line}" <<<"${diagnostics}" || {
        mflibs::shell::text::red "The loader does not report ${line}"
        exit 1
      }
    done
    qbcompile::libvips::step "Checking a C program" "${glibc_check}" \
      qbcompile::glibc::in_place ./check-c "${glibc_version}" "${glibc_prefix}/lib/" www.gnu.org "${locales[@]}"
    qbcompile::libvips::step "Checking a C++ program" "${glibc_check}" qbcompile::glibc::in_place ./check-cc
  ) || exit 1
  mflibs::shell::text::green "glibc ${glibc_version}: every check passed, ${#locales[@]} UTF-8 locale(s) tested."
}

################################################################################
# @description: Build, check and package glibc. Runs in its own shell, because it
#   sets a search path the other modules must not inherit.
# @noargs
# @example: (qbcompile::glibc::build)
# @break
################################################################################
qbcompile::glibc::build() {
  qbcompile::glibc::environment
  qbcompile::download::glibc_sources
  qbcompile::glibc::libc
  qbcompile::glibc::cxx_runtime
  qbcompile::glibc::collect
  qbcompile::glibc::verify

  local installed_size partial
  installed_size=$(du -sk "${glibc_root}" | awk '{print $1}')
  mkdir -p "${glibc_root}/DEBIAN"
  cat >"${glibc_root}/DEBIAN/control" <<EOF
Package: quickbox-glibc
Version: ${glibc_version}-${glibc_build_rev}
Section: libs
Priority: optional
Architecture: amd64
Maintainer: ${maintainer}
Installed-Size: ${installed_size}
Description: private C and C++ runtime for programs that need a newer glibc
 glibc ${glibc_version} with the fixes of its release branch, and libstdc++ and libgcc
 from GCC ${glibc_gcc_version}. Everything is kept in ${glibc_prefix} and the libc6
 and libstdc++6 packages of the distribution are left alone. Only a program whose
 interpreter is ${glibc_prefix}/lib/ld-linux-x86-64.so.2 uses it.
EOF
  qbcompile::verify::payload "${glibc_root}" "quickbox-glibc" "libc.so.6"
  # The package is written next to the build and moved into place only when it is
  # complete, so a failed run never leaves a package behind.
  partial="${temp_dir:-/opt/qb-compile/builds}/${glibc_deb_file##*/}"
  qbcompile::libvips::step "Packaging quickbox-glibc" "${glibc_root}" dpkg-deb --root-owner-group --build "${glibc_root}" "${partial}"
  qbcompile::verify::deb "${partial}"
  mv -f "${partial}" "${glibc_deb_file}" || {
    mflibs::shell::text::red "Failed to store ${glibc_deb_file##*/}."
    exit 1
  }
}

################################################################################
# @description: Function to compile glibc and its C++ runtime and create the
#   quickbox-glibc .deb package
# @noargs
# @example: qbcompile::compile::glibc
# @break
################################################################################
qbcompile::compile::glibc() {
  declare -xg mflibs_log_location="/opt/qb-compile/logs/glibc_compile.log"
  [[ -f "${mflibs_log_location}" ]] && mv -f "${mflibs_log_location}" "${mflibs_log_location}.previous"
  touch "${mflibs_log_location}"
  qbcompile::get::glibc_version
  declare -xg glibc_deb_storage glibc_deb_file
  glibc_deb_storage="${deb_storage}/${codename}/binary-amd64/glibc"
  glibc_deb_file="${glibc_deb_storage}/quickbox-glibc_${glibc_version}-${glibc_build_rev}_amd64.deb"
  mkdir -p "${glibc_deb_storage}"
  qbcompile::check_existing_deb_or_binary "${glibc_deb_file}" || return 0
  declare -xgi skip_compilation_processes=0
  # Create a screen session for the compilation process log
  screen -dmS glibc_compile bash -c "tail -f ${mflibs_log_location}"
  mflibs::shell::text::white::sl "glibc compilation log: "
  mflibs::shell::text::cyan "screen -r glibc_compile"
  mflibs::shell::text::blue "Initiating compilation for glibc..."
  (qbcompile::glibc::build) || {
    screen -S glibc_compile -X quit >/dev/null
    exit 1
  }
  declare -xg glibc_deb_md5_hash
  glibc_deb_md5_hash=$(md5sum "${glibc_deb_file}" | awk '{ print $1 }')
  mflibs::shell::text::green "MD5 checksum of the quickbox-glibc package: ${glibc_deb_md5_hash}"
  # Close the screen session
  screen -S glibc_compile -X quit >/dev/null
}
