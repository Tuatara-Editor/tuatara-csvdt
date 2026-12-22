"""Tests of release-state.sh and published-build.sh against a stand-in for gh.

Run: python3 -m unittest."""
import hashlib
import os
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))

# Answers as gh does from $RELEASES, a directory of one directory a release,
# which a file named .draft makes a draft; with $GH_FAULT set it answers nothing.
GH = r'''#!/usr/bin/env bash
if [ -n "${GH_FAULT:-}" ]; then echo "error connecting to api.github.com" >&2; exit 1; fi
release="$RELEASES/$3"
[ -d "$release" ] || { echo "release not found" >&2; exit 1; }
case "$2 $5" in
  "view isDraft") if [ -e "$release/.draft" ]; then echo true; else echo false; fi ;;
  "view assets") ls "$release" ;;
  "download "*) cp "$release"/* "$5/" ;;
  *) echo "the stand-in for gh does not know: $*" >&2; exit 2 ;;
esac
'''


class ReleaseScripts(unittest.TestCase):
    """A stand-in gh on the PATH and a directory of releases it knows."""

    def setUp(self):
        """Make the stand-in and an empty set of releases."""
        kept = tempfile.TemporaryDirectory()
        self.addCleanup(kept.cleanup)
        self.root = kept.name
        for name in ("bin", "releases"):
            os.mkdir(os.path.join(self.root, name))
        gh = os.path.join(self.root, "bin", "gh")
        with open(gh, "w") as handle:
            handle.write(GH)
        os.chmod(gh, 0o755)

    def fill(self, directory, files):
        """Make DIRECTORY, below the test's root, hold FILES, {name: text}."""
        path = os.path.join(self.root, directory)
        os.makedirs(path, exist_ok=True)
        for name, text in files.items():
            with open(os.path.join(path, name), "w") as handle:
                handle.write(text)

    def build(self, binary, info="same inputs\n"):
        """The files of a build whose program is BINARY, {name: text}."""
        digest = hashlib.sha256(binary.encode()).hexdigest()
        return {"csvdt": binary, "BUILD-INFO": info, "SHA256SUMS": f"{digest}  csvdt\n"}

    def run_script(self, script, *arguments, **environment):
        """SCRIPT run in the test's root: its completed process."""
        return subprocess.run(
            [os.path.join(HERE, script), *arguments], cwd=self.root, capture_output=True, text=True,
            env={**os.environ, "PATH": os.path.join(self.root, "bin") + ":" + os.environ["PATH"],
                 "RELEASES": os.path.join(self.root, "releases"), **environment})

    def program(self):
        """What the built directory's program holds."""
        with open(os.path.join(self.root, "release", "csvdt")) as handle:
            return handle.read()


class StateTest(ReleaseScripts):
    """release-state.sh."""

    def test_each_state(self):
        self.fill("releases/1.0.0", {"csvdt": ""})
        self.fill("releases/1.1.0", {".draft": ""})
        for tag, state in (("1.0.0", "published"), ("1.1.0", "draft"), ("2.0.0", "none")):
            self.assertEqual(self.run_script("release-state.sh", tag).stdout, state + "\n")

    def test_a_failed_question_is_not_none(self):
        done = self.run_script("release-state.sh", "2.0.0", GH_FAULT="1")
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertIn("error connecting", done.stderr)


class PublishedBuildTest(ReleaseScripts):
    """published-build.sh."""

    def test_no_entry(self):
        self.fill("release", self.build("new"))
        done = self.run_script("published-build.sh", "a", "release")
        self.assertEqual((done.returncode, done.stdout), (0, "none\n"))
        self.assertEqual(self.program(), "new")

    def test_an_entry_short_of_files(self):
        self.fill("release", self.build("new"))
        self.fill("releases/a", {"csvdt": "old", ".draft": ""})
        self.assertEqual(self.run_script("published-build.sh", "a", "release").stdout, "partial\n")
        self.assertEqual(self.program(), "new")

    def test_the_entry_s_files_taken_for_the_same_build(self):
        self.fill("release", {**self.build("new"), "extra": ""})
        self.fill("releases/a", self.build("old"))
        self.assertEqual(self.run_script("published-build.sh", "a", "release").stdout, "complete\n")
        self.assertEqual(self.program(), "old")
        self.assertEqual(sorted(os.listdir(os.path.join(self.root, "release"))),
                         ["BUILD-INFO", "SHA256SUMS", "csvdt"])

    def test_another_build_refused(self):
        self.fill("release", self.build("new"))
        self.fill("releases/a", self.build("old", info="another compiler\n"))
        done = self.run_script("published-build.sh", "a", "release")
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertIn("describes a different build", done.stderr)
        self.assertEqual(self.program(), "new")

    def test_files_that_fail_their_sums_not_taken(self):
        self.fill("release", self.build("new"))
        self.fill("releases/a", {**self.build("old"), "csvdt": "spoilt"})
        self.assertEqual(self.run_script("published-build.sh", "a", "release").returncode, 1)
        self.assertEqual(self.program(), "new")

    def test_a_failed_question_stops_it(self):
        self.fill("release", self.build("new"))
        self.assertEqual(self.run_script("published-build.sh", "a", "release", GH_FAULT="1").returncode, 1)


if __name__ == "__main__":
    unittest.main()
