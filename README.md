# csvdt

Read the manual:
[tuatara-editor.github.io/tuatara-csvdt](https://tuatara-editor.github.io/tuatara-csvdt/).

[csvdt](https://github.com/Tuatara-Editor/tuatara-csvdt) run over a CSV
buffer, a selection or banked lines, the result in a buffer of its own,
`*csvdt output*`. The program lives in this repository, under `engine/`.
csvdt converts the timestamps and durations of CSV records; this package hands
it the buffer, in the background, and never changes the buffer it came from. One
of the Tuatara project's packages, not part of the editor.

`C-c v` in a CSV buffer shows its commands. The manual says which lines a run
covers, how the arguments are typed and what the settings do.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="media/csvdt-light.gif">
  <img alt="A timeline whose times come in four UTC offsets: put in UTC as a column of its own, sorted into its real order, the time since each event before worked out, the times shown at New Zealand's offset, and the Unix times read as dates that agree" src="media/csvdt.gif">
</picture>

## What it needs

- Tuatara 0.90.74 or later.
- csvdt 1.2.0 or later, a program of its own. An older one is refused with a
  message saying so.
- bwrap (bubblewrap), the sandbox csvdt runs in.

When csvdt is not on the PATH, the first command that needs it asks whether to
fetch it (2.6 MB), and `M-x package-fetch-program` asks at any time. Tuatara
checks it against the sum this package gives and keeps it for itself, nothing
installed in the system. That is enough to use the package; curl must be there.

To have csvdt in a terminal too, install its package for your system, checked
against its list of sums. A csvdt on the PATH is used before one Tuatara
fetched. On Fedora:

```sh
base=https://github.com/Tuatara-Editor/tuatara-csvdt/releases/download/release
curl -LO $base/csvdt-1.4.4-1.x86_64.rpm
curl -LO $base/SHA256SUMS
sha256sum -c SHA256SUMS --ignore-missing
sudo dnf install ./csvdt-1.4.4-1.x86_64.rpm
```

On openSUSE Tumbleweed, the same file with
`sudo zypper install --allow-unsigned-rpm ./csvdt-1.4.4-1.x86_64.rpm`.
On Ubuntu and Debian, the same with `csvdt_1.4.4-1_amd64.deb` and
`sudo apt install ./csvdt_1.4.4-1_amd64.deb`; on Arch and Omarchy, with
`csvdt-1.4.4-1-x86_64.pkg.tar.zst` and
`sudo pacman -U csvdt-1.4.4-1-x86_64.pkg.tar.zst`. On aarch64 the Fedora and
Ubuntu files end in `aarch64.rpm` and `arm64.deb`; csvdt's
[README](engine/README.md#fedora-ubuntu-and-arch) lists them all.

Elsewhere, its one-file program, checked against its list of sums and put in
`~/.local/bin/`:

```sh
base=https://github.com/Tuatara-Editor/tuatara-csvdt/releases/download/release
curl -LO $base/csvdt-x86_64-unknown-linux-musl
curl -LO $base/SHA256SUMS
sha256sum -c SHA256SUMS --ignore-missing
mkdir -p ~/.local/bin
install -m 755 csvdt-x86_64-unknown-linux-musl ~/.local/bin/csvdt
```

The list of sums finds a damaged download, not a file swapped on the server.
When Tuatara fetches csvdt, the check that counts is the size and sum this
package gives.

`csvdt --version` in a new terminal says it is there. If csvdt is not on the
PATH, the manual says how to name its path.

## Installing it, step by step

1. **Leave csvdt to Tuatara**, which fetches it on a yes, or install it as
   above.
2. **Trust the key that signs the package.** The package is signed, and Tuatara
   takes it only when the key is in your keyring. This is done once for all
   Tuatara-Editor packages. In a terminal, on the machine or in the container
   where Tuatara runs, fetch the key and look at it:

   ```sh
   curl -fsS https://github.com/YardQuit.gpg -o ~/yardquit.asc
   gpg --show-keys ~/yardquit.asc
   ```

   The fingerprint it shows must be this one, which gpg prints without the
   spaces:

   ```text
   9938 B239 826B 8623 8AF8 FCD8 174D 492D DF3F 6B9D
   ```

   If it is another, stop. If it is this one, import the key:

   ```sh
   gpg --import ~/yardquit.asc
   ```

   If Tuatara has already refused the package for want of the key, run
   `M-x package-update` after the import.
3. **Open your init file**: in Tuatara press `C-x C-f`, type
   `~/.config/tuatara/init.lisp` and press `RET`.
4. **Add this line** to it:

   ```lisp
   (load-package "csvdt" :source "https://github.com/Tuatara-Editor/tuatara-csvdt")
   ```

5. **Save** with `C-x C-s`, **quit** with `C-x C-c`, and **start Tuatara
   again**. Answer `y` when it asks whether to load csvdt; it asks once.
6. **Check it**: `M-x self-check` says whether csvdt is found. Then open a
   CSV file and press `C-c v`.

## On a machine without internet

Tuatara compiles the package itself, so only fetching it needs the internet.
On a machine with internet:

```sh
git clone https://github.com/Tuatara-Editor/tuatara-csvdt
git -C tuatara-csvdt verify-commit HEAD
```

The second command checks who signed the last commit. It needs the key from the
installing steps in the keyring of this machine too. Copy `~/yardquit.asc` along
with the directory, to check it on the other machine the same way.

Fetch the csvdt program there too (the commands above), and copy both to the
other machine. Put the directory at, for instance,
`~/tuatara-packages/tuatara-csvdt`, put csvdt in `~/.local/bin/`, and name the
directory in the init file:

```lisp
(load-package "csvdt" :source "~/tuatara-packages/tuatara-csvdt")
```

Carrying over the compiled files as well, so the other machine skips the
compiling, is in Tuatara's manual, under Packages, "On a machine without
internet".

## Credits

- csvdt, by Michael A Jones
  ([github.com/Tuatara-Editor/tuatara-csvdt](https://github.com/Tuatara-Editor/tuatara-csvdt)):
  the program this package runs, and where the timestamp and duration
  conversion comes from.

## Licence

GPL-3.0-or-later; see `LICENSE` at the top of this repository.

## Working on it

```sh
tools/test.sh
```

runs its tests against a Tuatara source tree: `../tuatara` beside this
repository, or `../../tuatara` beside the directory it is in, unless
`TUATARA_SOURCE` names another. The runs of csvdt need the program: `CSVDT`
names it, else the one on the PATH is used, and without one those tests are
skipped. How a package is laid out and which of Tuatara's names it may use are
in Tuatara's
[HACKING.org](https://github.com/Tuatara-Editor/tuatara/blob/main/HACKING.org);
bug reports, ideas and how changes are made in
[CONTRIBUTING.md](CONTRIBUTING.md). The manual's source is in `doc/manual/`;
`tools/manual-html.sh` in a Tuatara tree, given this repository's directory,
makes its pages.

`engine/packaging/distro-packages.sh --check` makes csvdt's Fedora, Ubuntu and
Arch packages in containers of the system images Tuatara pins, read from the
same Tuatara tree, and installs and runs each in a fresh one; its header says
how.
