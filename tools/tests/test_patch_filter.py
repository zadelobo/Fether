"""W2: which patches the validate job lets near main."""
import os
import subprocess

import pytest

from conftest import WATCH, load


@pytest.fixture
def pf():
    return load(WATCH / "patch_filter.py")


@pytest.fixture
def repo(tmp_path):
    d = tmp_path / "repo"
    for path, text in {"README.md": "hi\n", "ios/a.swift": "let a = 1\n", ".github/workflows/ci.yml": "on: push\n", "LICENSE": "x\n",
                       "tools/protocol-watch/check.py": "ok = 1\n", "tools/protocol-watch/expected_trace.json": "{}\n",
                       "tools/release/asc.py": "x = 1\n"}.items():
        (d / path).parent.mkdir(parents=True, exist_ok=True)
        (d / path).write_text(text)
    git(d, "init", "-q", "-b", "main")
    git(d, "add", "-A")
    git(d, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "base")
    return d


def git(d, *args, data=None):
    env = {**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"}
    return subprocess.run(["git", "-C", str(d), *args], check=True, capture_output=True, input=data, env=env).stdout


def patch_of(repo, change) -> bytes:
    """The patch an agent's commit makes, with the checkout put back as it was."""
    change()
    git(repo, "add", "-A")
    out = git(repo, "diff", "--cached", "--binary", "-M", "HEAD")
    git(repo, "reset", "-q", "--hard", "HEAD")
    git(repo, "clean", "-qfdx")
    return out


def new_file(path: str, text="x\n", mode="100644") -> bytes:
    return (f"diff --git a/{path} b/{path}\nnew file mode {mode}\n--- /dev/null\n+++ b/{path}\n@@ -0,0 +1 @@\n+{text}").encode()


def run(pf, repo, patch, tmp_path, capsys):
    (tmp_path / "p").write_bytes(patch)
    assert pf.main(["--repo", str(repo), "--patch", str(tmp_path / "p"), "--notes", str(tmp_path / "notes")]) == 0
    return dict(l.split("=", 1) for l in capsys.readouterr().out.splitlines())


@pytest.mark.parametrize("path,checker,app", [("ios/a.swift", "no", "yes"), ("README.md", "no", "no"),
                                              ("tools/protocol-watch/check.py", "yes", "no"), ("ios/New/b.swift", "no", "yes")])
def test_allowed_paths(pf, repo, tmp_path, capsys, path, checker, app):
    def change():
        (repo / path).parent.mkdir(exist_ok=True, parents=True)
        (repo / path).write_text("changed\n")
    out = run(pf, repo, patch_of(repo, change), tmp_path, capsys)
    assert (out["ok"], out["checker"], out["app"]) == ("yes", checker, app)
    assert (repo / path).read_text() == "changed\n"
    assert out["tree"] == git(repo, "write-tree").decode().strip()


def refused(pf, repo, patch, tmp_path, capsys, why):
    before = git(repo, "rev-parse", "HEAD^{tree}")
    out = run(pf, repo, patch, tmp_path, capsys)
    assert out == {"ok": "no", "checker": "no", "app": "no", "tree": ""}
    assert why in (tmp_path / "notes").read_text()
    assert git(repo, "write-tree") == before and git(repo, "status", "--porcelain") == b""  # nothing was written


@pytest.mark.parametrize("path", [".github/workflows/ci.yml", "LICENSE", "tools/release/asc.py", "worker/index.js",
                                  "tools/protocol-watch.py", "iosx/a", "README.md.sh", "tools/tests/conftest.py"])
def test_paths_outside(pf, repo, tmp_path, capsys, path):
    if (repo / path).exists():
        patch = patch_of(repo, lambda: (repo / path).write_text("changed\n"))
    else:
        patch = new_file(path)
    refused(pf, repo, patch, tmp_path, capsys, "is outside")


def test_one_bad_path_refuses_the_whole_patch(pf, repo, tmp_path, capsys):
    def change():
        (repo / "ios/a.swift").write_text("fine\n")
        (repo / "LICENSE").write_text("not fine\n")
    refused(pf, repo, patch_of(repo, change), tmp_path, capsys, "LICENSE is outside")


def test_deleting_an_outside_file(pf, repo, tmp_path, capsys):
    refused(pf, repo, patch_of(repo, (repo / "LICENSE").unlink), tmp_path, capsys, "LICENSE is outside")


@pytest.mark.parametrize("src,dst,bad", [("ios/a.swift", ".github/workflows/z.yml", ".github/workflows/z.yml"),
                                         (".github/workflows/ci.yml", "ios/z.yml", ".github/workflows/ci.yml")])
def test_renames_across_the_border(pf, repo, tmp_path, capsys, src, dst, bad):
    patch = patch_of(repo, lambda: (repo / src).rename(repo / dst))
    assert b"rename from" in patch
    refused(pf, repo, patch, tmp_path, capsys, f"{bad} is outside")


@pytest.mark.parametrize("path", ["../evil", "ios/../../evil", "ios/../.github/workflows/z.yml", "/etc/evil", ".git/hooks/pre-commit",
                                  "ios/.git/config"])
def test_traversal(pf, repo, tmp_path, capsys, path):
    refused(pf, repo, new_file(path), tmp_path, capsys, "The patch was refused")
    assert not (repo.parent / "evil").exists()


def test_symlinks(pf, repo, tmp_path, capsys):
    patch = patch_of(repo, lambda: (repo / "ios/link").symlink_to("../.github"))
    refused(pf, repo, patch, tmp_path, capsys, "symlink")


def test_a_file_through_a_new_symlink(pf, repo, tmp_path, capsys):
    link = b"diff --git a/ios/l b/ios/l\nnew file mode 120000\n--- /dev/null\n+++ b/ios/l\n@@ -0,0 +1 @@\n+../.github\n\\ No newline at end of file\n"
    refused(pf, repo, link + new_file("ios/l/workflows/z.yml"), tmp_path, capsys, "The patch was refused")
    assert not (repo / ".github/workflows/z.yml").exists()


def test_submodules(pf, repo, tmp_path, capsys):
    patch = (b"diff --git a/ios/sub b/ios/sub\nnew file mode 160000\nindex 0000000..1111111\n--- /dev/null\n+++ b/ios/sub\n@@ -0,0 +1 @@\n"
             b"+Subproject commit " + b"1" * 40 + b"\n")
    refused(pf, repo, patch, tmp_path, capsys, "submodule")


def test_binary_files(pf, repo, tmp_path, capsys):
    patch = patch_of(repo, lambda: (repo / "ios/lib.a").write_bytes(bytes(range(256)) * 9))
    refused(pf, repo, patch, tmp_path, capsys, "ios/lib.a is a binary file")


def test_the_recorded_trace_may_not_change(pf, repo, tmp_path, capsys):
    patch = patch_of(repo, lambda: (repo / "tools/protocol-watch/expected_trace.json").write_text('{"trace": []}\n'))
    refused(pf, repo, patch, tmp_path, capsys, "hardware test")


@pytest.mark.parametrize("patch,why", [(b"", "empty"), (b"hello\n", "does not apply"), (b"x" * 1_000_001, "larger")])
def test_what_is_not_a_patch(pf, repo, tmp_path, capsys, patch, why):
    refused(pf, repo, patch, tmp_path, capsys, why)
