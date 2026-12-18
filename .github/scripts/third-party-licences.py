#!/usr/bin/env python3
"""Writes the licence texts of the crates compiled into csvdt for one target.

    third-party-licences.py TARGET OUTPUT [--manifest-path Cargo.toml]
                            [--rust-std DIRECTORY]

MIT and the other licences csvdt's dependencies use require their notice to
travel with a binary, so a release carries this file.  It is built from
`cargo metadata --locked --filter-platform TARGET`, which needs the lock file
to be current and the crate sources to be downloaded (cargo does that), but not
a toolchain for TARGET.

Only what ends up in the binary is listed: the packages reachable from csvdt
through normal dependencies.  Build-script and dev dependencies are tools of
the build and are not followed.  Neither are proc-macro crates, nor anything
reached only through them: a proc-macro runs in the compiler and what it
leaves in the binary is code csvdt's own crates generated.  jiff-static is
the one csvdt meets, and it is behind a feature csvdt does not enable.
csvdt itself is left out, since the release carries its LICENSE.

The Rust standard library is compiled in as well, and its notice is not a
crate's.  With --rust-std, the file ends with it: DIRECTORY is a copy of the
share/doc/rust directory of the toolchain that built the binary, holding
COPYRIGHT-library.html and the licences/ texts it names by identifier.  The
notice is written as text, then the text of every licence and exception its
in-tree section names.  The out-of-tree section carries its dependencies'
texts itself.  A licence named with no text stops the run, as for a crate.

A target ending in -musl links musl's C library into the binary as well, and
the toolchain carries no notice for it: the file then ends with musl's own
COPYRIGHT, kept beside this script (musl-COPYRIGHT, from musl 1.2.5, the
version Rust's musl targets bundle).

For each crate the file gives the name, version, licence expression and the
full text of every licence file the crate ships (LICENSE*, COPYING*,
UNLICENSE*, NOTICE*, and the file named by `license-file`), read from the
source directory cargo unpacked.  If a licence the expression names has no
file, the script lists the crate and the licence and exits 1: the text is not
supplied from memory.  An expression naming a licence this script cannot
recognise in a file fails the same way, and is dealt with by adding it to
LICENCES.
"""
import argparse
import html.parser
import json
import os
import re
import subprocess
import sys

# SPDX identifier -> (pattern for a file's name, pattern for its text).  A
# licence is shipped if some file of the crate matches either: the name for
# LICENSE-MIT, the text for a plain LICENSE that holds the Boost text.
LICENCES = {
    "MIT": (r"mit", r"permission is hereby granted, free of charge"),
    "Apache-2.0": (r"apache", r"apache license\s+version 2\.0"),
    "Unlicense": (r"unlicense", r"this is free and unencumbered software"),
    "BSL-1.0": (r"bsl|boost", r"boost software license"),
    "Unicode-3.0": (r"unicode", r"unicode license v3"),
    "BSD-2-Clause": (r"bsd", r"redistribution and use in source and binary"),
    "BSD-3-Clause": (r"bsd", r"neither the name of"),
    "ISC": (r"isc", r"permission to use, copy, modify, and/or distribute"),
    "Zlib": (r"zlib", r"this software is provided 'as-is'"),
    "0BSD": (r"0bsd", r"permission to use, copy, modify, and/or distribute"),
    "CC0-1.0": (r"cc0", r"cc0 1\.0 universal"),
    "MPL-2.0": (r"mpl", r"mozilla public license"),
}

FILE_NAME = re.compile(r"^(licen[cs]e|copying|unlicense|notice)", re.I)


def licence_ids(expression, exceptions=False):
    """The licence identifiers named by the SPDX EXPRESSION, sorted.

    Operators and parentheses are dropped, and so are "WITH" exceptions
    unless EXCEPTIONS is set; crates.io also still holds old expressions that
    join with "/", read here as OR.
    """
    words = [w for w in re.split(r"[\s()/]+", expression or "") if w]
    ids = set()
    for index, word in enumerate(words):
        # The word after WITH is an exception to the licence before it.
        if word in ("AND", "OR", "WITH"):
            continue
        if exceptions or index == 0 or words[index - 1] != "WITH":
            ids.add(word)
    return sorted(ids)


def binary_crates(metadata):
    """The packages of `cargo metadata` output METADATA that the binary holds.

    The packages reachable from the root through normal dependencies, never
    entering a proc-macro crate.  The root is not part of the result.
    """
    packages = {p["id"]: p for p in metadata["packages"]}
    nodes = {n["id"]: n for n in metadata["resolve"]["nodes"]}
    root = metadata["resolve"]["root"]
    seen = {root}
    todo = [root]
    while todo:
        for dep in nodes[todo.pop()]["deps"]:
            if not any(kind["kind"] is None for kind in dep["dep_kinds"]):
                continue
            package = packages[dep["pkg"]]
            kinds = {k for target in package["targets"] for k in target["kind"]}
            if "proc-macro" in kinds or dep["pkg"] in seen:
                continue
            seen.add(dep["pkg"])
            todo.append(dep["pkg"])
    seen.discard(root)
    return sorted((packages[i] for i in seen),
                  key=lambda p: (p["name"], p["version"]))


def licence_files(package):
    """The licence files of PACKAGE as a sorted list of (name, text).

    Taken from the top of the directory holding its Cargo.toml, plus the
    file its `license-file` names.  The text is read as UTF-8; a file that is
    not, or is empty, raises ValueError naming it.  A `license-file` that
    resolves, through `..` or a link, to a place outside the directory raises
    ValueError too: a crate does not get to choose which file of the machine
    ends up in the published text.
    """
    directory = os.path.dirname(package["manifest_path"])
    names = {n for n in os.listdir(directory)
             if FILE_NAME.match(n) and os.path.isfile(os.path.join(directory, n))}
    if package.get("license_file"):
        named = os.path.join(directory, package["license_file"])
        inside = os.path.realpath(directory)
        if os.path.commonpath([inside, os.path.realpath(named)]) != inside:
            raise ValueError(f"{package['name']} {package['version']}: "
                             f"license-file {package['license_file']} is "
                             "outside the crate's own directory")
        names.add(os.path.relpath(named, directory))
    files = []
    for name in sorted(names):
        path = os.path.join(directory, name)
        try:
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
        except (OSError, UnicodeDecodeError) as error:
            raise ValueError(f"{package['name']} {package['version']}: "
                             f"cannot read {name}: {error}")
        if not text.strip():
            raise ValueError(f"{package['name']} {package['version']}: "
                             f"{name} is empty")
        files.append((name, text))
    return files


def missing_licences(package, files):
    """The licences PACKAGE claims that none of its FILES holds, sorted.

    FILES is `licence_files` output.  A licence this script does not know
    counts as missing, since nothing can be said about it.
    """
    missing = []
    for licence in licence_ids(package["license"]):
        patterns = LICENCES.get(licence)
        found = patterns is not None and any(
            re.search(patterns[0], name, re.I)
            or re.search(patterns[1], re.sub(r"\s+", " ", text), re.I)
            for name, text in files)
        if not found:
            missing.append(licence)
    return missing


def render(packages):
    """The text of the output file for the PACKAGES.

    Raises ValueError listing every crate that lacks a licence file or whose
    file cannot be read.
    """
    problems = []
    sections = []
    for package in packages:
        label = f"{package['name']} {package['version']}"
        try:
            files = licence_files(package)
        except ValueError as error:
            problems.append(str(error))
            continue
        missing = missing_licences(package, files)
        if missing:
            problems.append(f"{label}: no licence file for "
                            + ", ".join(missing)
                            + f" (licence: {package['license']})")
            continue
        parts = [f"{'=' * 72}\n{label}\nLicence: {package['license']}\n"]
        for name, text in files:
            parts.append(f"\n--- {name} ---\n\n{text.rstrip()}\n")
        sections.append("".join(parts))
    if problems:
        raise ValueError("\n".join(problems))
    # Nothing about the target, so that targets holding the same crates give
    # the same file and the release can carry one copy.
    header = (f"Licences of the third-party crates compiled into csvdt.\n"
              f"{len(packages)} crates, each with the text of the licence "
              f"files it ships.\n\n")
    return header + "\n".join(sections)


class _Text(html.parser.HTMLParser):
    """An HTML document's text: a line break at each block, a <pre> as laid
    out, every other run of whitespace one space, and nothing of the <head>."""

    BLOCKS = {"p", "div", "li", "ul", "ol", "h1", "h2", "h3", "h4", "br", "pre", "tr"}

    def __init__(self):
        super().__init__()
        self.parts, self.pre, self.head = [], 0, 0

    def handle_starttag(self, tag, attrs):
        if tag in self.BLOCKS:
            self.parts.append("\n")
        self.pre += tag == "pre"
        self.head += tag == "head"

    def handle_endtag(self, tag):
        if tag in self.BLOCKS:
            self.parts.append("\n")
        self.pre -= tag == "pre" and self.pre > 0
        self.head -= tag == "head" and self.head > 0

    def handle_data(self, data):
        if not self.head:
            self.parts.append(data if self.pre else re.sub(r"\s+", " ", data))

    def text(self):
        lines = (line.rstrip() for line in "".join(self.parts).split("\n"))
        return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip() + "\n"


def rust_std_section(directory):
    """The Rust standard library's part of the output, from DIRECTORY, a copy
    of a toolchain's share/doc/rust.  Raises ValueError where the notice is
    missing or names a licence whose text is not there."""
    try:
        with open(os.path.join(directory, "COPYRIGHT-library.html"), encoding="utf-8") as handle:
            notice = handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise ValueError(f"Rust standard library: cannot read its notice: {error}")
    start = notice.find('id="in-tree-files"')
    end = notice.find('id="out-of-tree-dependencies"')
    if start < 0 or end < start:
        raise ValueError("Rust standard library: the notice has no in-tree section")
    in_tree = _Text()
    in_tree.feed(notice[start:end])
    ids = set()
    for expression in re.findall(r"License:\s*(.+)", in_tree.text()):
        ids.update(licence_ids(expression, exceptions=True))
    texts, problems = [], []
    for licence in sorted(ids):
        path = os.path.join(directory, "licenses", f"{licence}.txt")
        try:
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
        except (OSError, UnicodeDecodeError):
            text = ""
        if not text.strip():
            problems.append(f"Rust standard library: no text for {licence}")
        texts.append(f"\n--- {licence} ---\n\n{text.rstrip()}\n")
    if problems:
        raise ValueError("\n".join(problems))
    whole = _Text()
    whole.feed(notice)
    return (f"{'=' * 72}\nThe Rust standard library\n"
            f"Licences: {', '.join(sorted(ids))}, and those of the "
            f"dependencies listed in its notice\n\n"
            f"--- COPYRIGHT-library.html, as text ---\n\n{whole.text()}"
            + "".join(texts))


MUSL_COPYRIGHT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "musl-COPYRIGHT")


def musl_section(path=MUSL_COPYRIGHT):
    """musl's part of the output for a -musl target: its COPYRIGHT, read from
    PATH, under a "Licence: MIT" line as a crate's is.  Raises ValueError where
    the file cannot be read or does not hold the MIT text."""
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise ValueError(f"musl: cannot read its COPYRIGHT: {error}")
    if not re.search(LICENCES["MIT"][1], text, re.IGNORECASE):
        raise ValueError("musl: its COPYRIGHT does not hold the MIT text")
    return (f"{'=' * 72}\nmusl, the C library linked into the static Linux binary\n"
            f"Licence: MIT\n\n--- COPYRIGHT ---\n\n{text.rstrip()}\n")


def metadata_for(target, manifest_path):
    """`cargo metadata` output for TARGET, from the locked dependency set."""
    result = subprocess.run(
        ["cargo", "metadata", "--locked", "--format-version", "1",
         "--filter-platform", target, "--manifest-path", manifest_path],
        check=True, stdout=subprocess.PIPE, text=True)
    return json.loads(result.stdout)


def main(argv):
    parser = argparse.ArgumentParser(description="Write third-party licences.")
    parser.add_argument("target", help="target triple, such as "
                                       "x86_64-unknown-linux-musl")
    parser.add_argument("output", help="file to write")
    parser.add_argument("--manifest-path", default="Cargo.toml")
    parser.add_argument("--rust-std", metavar="DIRECTORY",
                        help="a copy of the building toolchain's share/doc/rust")
    args = parser.parse_args(argv)
    packages = binary_crates(metadata_for(args.target, args.manifest_path))
    try:
        text = render(packages)
        if args.rust_std:
            text += "\n" + rust_std_section(args.rust_std)
        if args.target.endswith("-musl"):
            text += "\n" + musl_section()
    except ValueError as error:
        print(f"Licence texts are missing for {args.target}:\n{error}",
              file=sys.stderr)
        return 1
    with open(args.output, "w", encoding="utf-8") as handle:
        handle.write(text)
    print(f"{args.target}: {len(packages)} crates -> {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
