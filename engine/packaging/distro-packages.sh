#!/usr/bin/env bash
# engine/packaging/distro-packages.sh --- Make csvdt into Fedora, Ubuntu and Arch packages.
# Copyright (C) 2026 Michael A Jones.  GPL-3.0-or-later; see LICENSE.
# Make build/packages/ at the top of this repository: a Fedora package (.rpm),
# an Ubuntu package (.deb) and an Arch package (.pkg.tar.zst) of csvdt, as
# Tuatara's tools/distro-packages.sh makes Tuatara's. Each holds the program
# as /usr/bin/csvdt, its manual page, written by the program itself (csvdt
# --generate-man), and in /usr/share/licenses/csvdt/ csvdt's licence and the
# licence texts of the crates, the Rust standard library and musl compiled into
# it. Each is made by its system's own tool (rpmbuild, dpkg-deb, makepkg) in a
# container of the image Tuatara pins in its tools/containers.sh, read from
# the Tuatara source tree tools/tuatara-source.sh finds; the containers are
# kept between runs. The program packaged is the one-file static build (the
# musl target), which runs on all three systems as it is, so the packages
# need nothing else and hold the binary that is released beside them. They
# are for this machine's processor (x86_64 or aarch64). Arch has no aarch64
# system of its own (Arch Linux ARM is another project), so on aarch64 there
# is no Arch package and Fedora and Ubuntu are made when none is named.
#
# --binary FILE packages FILE; without it this tree's program is built for the
# musl target of this processor (cargo build --release --locked), which needs
# that target installed. --licence FILE is csvdt's licence as the source the
# binary was built from holds it, this tree's engine/LICENSE without it.
# --third-party FILE gives the licence texts of what is compiled in, as
# .github/scripts/third-party-licences.py writes them; without it they are
# written for the musl target from this tree's Cargo.lock and the notice of
# the toolchain rustc names. The version is the one the binary
# reports, less its build metadata. The packager is TUATARA_PACKAGER ("Name
# <address>"), else the project's name with a no-reply address.
#
# --check installs each package made in a new container of its system's image,
# for this machine's processor, with nothing else installed but man and with
# the image's rule that leaves manual pages out lifted. There it runs csvdt
# --version, checks that the manual page is clean roff and that man shows it,
# and converts a small CSV file, checking the result; the container is removed
# after.
# Usage: engine/packaging/distro-packages.sh [--check] [--binary FILE] [--licence FILE]
#        [--third-party FILE] [fedora] [ubuntu] [arch]
# (all three when none is named, Fedora and Ubuntu on aarch64)
# shellcheck disable=SC2154  # fedora_image, ubuntu_image, arch_image: Tuatara's tools/containers.sh
set -euo pipefail
engine="$(cd "$(dirname "$0")/.." && pwd)"
root="$(dirname "$engine")"
usage="Usage: engine/packaging/distro-packages.sh [--check] [--binary FILE] [--licence FILE] [--third-party FILE]"
usage+=" [fedora] [ubuntu] [arch]"

check=""
binary=""
own_licence="$engine/LICENSE"
licence_texts=""
systems=()
while [ $# -gt 0 ]; do
  case "$1" in
    --check) check=t ;;
    --binary) binary="$(realpath "${2:?$usage}")"; shift ;;
    --licence) own_licence="$(realpath "${2:?$usage}")"; shift ;;
    --third-party) licence_texts="$(realpath "${2:?$usage}")"; shift ;;
    fedora|ubuntu|arch) systems+=("$1") ;;
    *) echo "$usage" >&2; exit 1 ;;
  esac
  shift
done
processor="$(uname -m)"
case "$processor" in
  x86_64) deb_processor=amd64 ;;
  aarch64) deb_processor=arm64 ;;
  *) echo "distro-packages.sh: no packages are made for $processor" >&2; exit 1 ;;
esac
if [ ${#systems[@]} -eq 0 ]; then
  systems=(fedora ubuntu)
  [ "$processor" = aarch64 ] || systems+=(arch)
elif [ "$processor" = aarch64 ] && [[ " ${systems[*]} " = *" arch "* ]]; then
  echo "distro-packages.sh: Arch has no aarch64 system to make a package for" >&2
  exit 1
fi

. "$root/tools/tuatara-source.sh"
tuatara_source "$root"
# shellcheck source=/dev/null
. "$TUATARA_SOURCE/tools/containers.sh"
# every podman command below comes after this: with another HOME or data
# directory podman would lose the containers running on this account
own_environment_p

target="$processor-unknown-linux-musl"
out="$root/build/packages"
stage="$out/root"
mkdir -p "$out"
if [ -z "$binary" ]; then
  (cd "$engine" && cargo build --release --locked --target "$target")
  binary="$engine/target/$target/release/csvdt"
fi
# a binary that asks for a dynamic loader would run only where its C library
# is, which the packages do not ask for
# (a here-string: under pipefail a grep that stops early can fail a pipe)
if command -v readelf >/dev/null && grep -q 'program interpreter' <<<"$(readelf -l "$binary")"; then
  echo "distro-packages.sh: $binary is linked dynamically; package the static build of $target" >&2
  exit 1
fi
if [ -z "$licence_texts" ]; then
  licence_texts="$out/THIRD-PARTY-LICENSES.txt"
  python3 "$root/.github/scripts/third-party-licences.py" "$target" "$licence_texts" \
    --manifest-path "$engine/Cargo.toml" --rust-std "$(rustc --print sysroot)/share/doc/rust"
fi

# "csvdt 1.4.1+2026.12.bff6b7c (IANA tzdata 2026f)": the whole line names the
# build in each package's record of it, the number alone is the version
full_version="$("$binary" --version)"
version="$(awk '{ print $2 }' <<<"$full_version" | cut -d+ -f1)"
release=1
packager="${TUATARA_PACKAGER:-Tuatara Editor <tuatara-editor@users.noreply.github.com>}"
url=https://github.com/Tuatara-Editor/tuatara-csvdt
rpm_file="csvdt-$version-$release.$processor.rpm"
deb_file="csvdt_$version-${release}_$deb_processor.deb"
arch_file="csvdt-$version-$release-$processor.pkg.tar.zst"
package_file() { case "$1" in fedora) echo "$rpm_file" ;; ubuntu) echo "$deb_file" ;; arch) echo "$arch_file" ;; esac; }
summary="Parse CSV files and convert the timestamps in them"
description="csvdt reads and writes CSV, and converts the timestamps inside it: a Unix
epoch to RFC3339, an RFC3339 timestamp to UTC or to an explicit offset or to
a named time zone, a timestamp split into date and time, and durations
between rows or between two columns of one row. Time zone rules come from
the IANA database compiled into the binary, so the same TZ gives the same
answer wherever it runs; csvdt --version names the release built in."
# csvdt's licence, then each licence expression of the licence texts (a crate's
# or musl's "Licence:" line, and the standard library's MIT OR Apache-2.0), a
# choice of licences with its terms in order and kept in parentheses
licences=()
while IFS= read -r expression; do
  expression="${expression//\// OR }"
  if [[ "$expression" = *" OR "* && "$expression" != *[\(\)]* && "$expression" != *" AND "* ]]; then
    expression="($(sort <<<"${expression// OR /$'\n'}" | paste -sd '|'))"
    expression="${expression//|/ OR }"
  elif [[ "$expression" = *" "* ]]; then
    expression="($expression)"
  fi
  licences+=("$expression")
done < <({ sed -n 's/^Licence: //p' "$licence_texts"; echo "MIT OR Apache-2.0"; } | sort -u)
licence="GPL-3.0-or-later"
while IFS= read -r term; do licence="$licence AND $term"; done < <(printf '%s\n' "${licences[@]}" | sort -u)

rm -rf "$stage"
mkdir -p "$stage/usr/bin" "$stage/usr/share/man/man1" "$stage/usr/share/licenses/csvdt"
install -m 0755 "$binary" "$stage/usr/bin/csvdt"
# gzipped, as each system's packages have their pages
"$binary" --generate-man | gzip -9n > "$stage/usr/share/man/man1/csvdt.1.gz"
cp "$own_licence" "$stage/usr/share/licenses/csvdt/LICENSE"
cp "$licence_texts" "$stage/usr/share/licenses/csvdt/THIRD-PARTY-LICENSES.txt"
chmod -R u=rwX,go=rX "$stage"

# $1 a container, $2 a place in it: the staged files copied there
put_stage() {
  podman exec "$1" rm -rf "$2"
  podman exec "$1" mkdir -p "$2"
  podman cp "$stage/." "$1:$2/root"
}

fedora() {
  local container=csvdt-package-fedora
  pinned_container "$container" "$fedora_image" 'dnf -y -q install rpm-build >/dev/null'
  refresh_container "$container" 'dnf -y -q upgrade --refresh >/dev/null'
  put_stage "$container" /tmp/package
  # the binary is built already: no debug package, no stripping, nothing
  # rpmbuild would do to it after %install
  podman exec -i "$container" sh -c 'cat > /tmp/package/csvdt.spec' <<EOF
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none
Name: csvdt
Version: $version
Release: $release
Summary: $summary
License: $licence
URL: $url
Packager: $packager
ExclusiveArch: $processor
# The Emacs front end was a subpackage up to 1.4.1 and has a repository of
# its own now. It required this package at the same version-release, so
# without this an update would stop on it.
Obsoletes: emacs-csvdt < 1.4.2

%description
$description

%install
cp -a /tmp/package/root/. %{buildroot}/

%files
/usr/bin/csvdt
/usr/share/man/man1/csvdt.1*
%license /usr/share/licenses/csvdt

%changelog
* $(LC_ALL=C date -u '+%a %b %d %Y') $packager - $version-$release
- $full_version
EOF
  podman exec "$container" rpmbuild -bb --quiet --define "_topdir /tmp/package/rpm" /tmp/package/csvdt.spec
  rm -f "$out"/csvdt-*.rpm
  podman cp "$container:/tmp/package/rpm/RPMS/$processor/$rpm_file" "$out/"
}

ubuntu() {
  local container=csvdt-package-ubuntu deb=/tmp/package/root
  pinned_container "$container" "$ubuntu_image" 'true'
  refresh_container "$container" \
    'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -qq >/dev/null'
  put_stage "$container" /tmp/package
  # the note on standard input, whatever it holds
  podman exec -i "$container" sh -c "mkdir -p $deb/DEBIAN $deb/usr/share/doc/csvdt &&
    { cat $deb/usr/share/licenses/csvdt/LICENSE; echo; cat; } > $deb/usr/share/doc/csvdt/copyright" \
    <<<"The licences of the crates, the Rust standard library and musl compiled into csvdt are in
/usr/share/licenses/csvdt/THIRD-PARTY-LICENSES.txt."
  podman exec -i "$container" sh -c "cat > $deb/DEBIAN/control" <<EOF
Package: csvdt
Version: $version-$release
Architecture: $deb_processor
Maintainer: $packager
Installed-Size: $(du -sk "$stage" | cut -f1)
Section: utils
Priority: optional
Homepage: $url
Description: $summary
 ${description//$'\n'/$'\n' }
EOF
  podman exec "$container" dpkg-deb --root-owner-group -Zzstd --build "$deb" "/tmp/package/$deb_file" >/dev/null
  rm -f "$out"/csvdt_*.deb
  podman cp "$container:/tmp/package/$deb_file" "$out/"
}

arch() {
  local container=csvdt-package-arch
  pinned_container "$container" "$arch_image" 'pacman -Syu --noconfirm --needed -q fakeroot >/dev/null &&
    useradd --create-home packager'
  refresh_container "$container" 'pacman -Syu --noconfirm -q >/dev/null'
  put_stage "$container" /tmp/package
  podman exec -i "$container" sh -c 'cat > /tmp/package/PKGBUILD' <<EOF
pkgname=csvdt
pkgver=$version
pkgrel=$release
pkgdesc="$summary"
arch=($processor)
url="$url"
license=('${licence// AND /' '}')
options=('!strip' '!debug')

package() {
  cp -a "\$startdir/root/." "\$pkgdir/"
}
EOF
  podman exec "$container" chown -R packager /tmp/package
  podman exec --user packager --workdir /tmp/package --env PACKAGER="$packager" "$container" \
    makepkg --nodeps --noconfirm >/dev/null
  rm -f "$out"/csvdt-*.pkg.tar.zst
  podman cp "$container:/tmp/package/$arch_file" "$out/"
}

# $1 a system, $2 its image, $3 the command that installs its package
# /tmp/package/FILE there with man: installed in a new container of this
# processor's image, then run; the container is removed whether it passes or
# not. The image is named with its processor because a pinned digest names
# every processor's image, and the store may hold another's.
check_package() {
  local container="csvdt-check-$1" file status=0
  file=$(package_file "$1")
  podman rm -f -t 0 "$container" >/dev/null 2>&1 || true
  podman run -d --name "$container" --arch "$deb_processor" "$2" sleep infinity >/dev/null
  podman exec "$container" mkdir -p /tmp/package &&
  podman cp "$out/$file" "$container:/tmp/package/$file" &&
  podman exec "$container" sh -c "$3" >/dev/null &&
  podman exec "$container" sh -c '
    set -e
    csvdt --version
    page=/usr/share/man/man1/csvdt.1.gz
    [ -f $page ] || { echo "the manual page is not installed" >&2; exit 1; }
    # groff warns rather than fails on most of what it cannot read, so
    # anything it says at all is a fault in the page
    said=$(zcat $page | groff -ww -man -Tutf8 -z 2>&1)
    [ -z "$said" ] || { echo "the manual page is not clean roff: $said" >&2; exit 1; }
    # kept formatting: man would otherwise filter the page through col,
    # which the Fedora image lacks; read whole, so that man fails on its own
    # faults and not on a reader that stopped early
    MAN_KEEP_FORMATTING=1 man -P cat csvdt > /tmp/csvdt.txt
    grep -q "parse CSV files and convert" /tmp/csvdt.txt ||
      { echo "man csvdt does not show the page" >&2; exit 1; }
    converted=$(printf "when,what\n1700000000,a\n" | csvdt -H -p -r0)
    [ "$converted" = "$(printf "when,<to_rfc3339,what\n1700000000,2023-11-14T22:13:20+00:00,a")" ] ||
      { echo "csvdt converted the CSV to: $converted" >&2; exit 1; }' || status=$?
  podman rm -f -t 0 "$container" >/dev/null
  if [ "$status" -ne 0 ]; then
    echo "$1: $file failed its check" >&2
    exit 1
  fi
  echo "$1: $file installs and runs"
}

for system in "${systems[@]}"; do
  "$system"
done
rm -rf "$stage"
if [ -n "$check" ]; then
  for system in "${systems[@]}"; do
    case "$system" in
      # tsflags cleared: the Fedora image sets nodocs, which leaves manual
      # pages out of every install
      fedora) check_package fedora "$fedora_image" \
        "dnf -y -q --setopt=tsflags= --setopt=install_weak_deps=False install /tmp/package/$rpm_file man-db" ;;
      # the minimal image leaves manual pages out and puts a note in man's
      # place; both undone, as its unminimize does
      ubuntu) check_package ubuntu "$ubuntu_image" \
        "sed -i '\\|^path-exclude=/usr/share/man/|d' /etc/dpkg/dpkg.cfg.d/excludes &&
                rm -f /usr/bin/man && dpkg-divert --quiet --local --rename --remove /usr/bin/man &&
                apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
                /tmp/package/$deb_file man-db" ;;
      arch) check_package arch "$arch_image" "sed -i '\\|^NoExtract *= *usr/share/man/|d' /etc/pacman.conf &&
              pacman -Sy --noconfirm -q && pacman -U --noconfirm /tmp/package/$arch_file &&
              pacman -S --noconfirm --needed -q man-db" ;;
    esac
  done
fi
for system in "${systems[@]}"; do
  echo "$out/$(package_file "$system")"
done
