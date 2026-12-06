"""IPC, locking and validated config writes shared by the i3 settings editors."""
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import tempfile

_io = runpy.run_path(str(Path(__file__).resolve().parents[1] / "shared/integration_io.py"))
opened, rename = _io["opened"], _io["rename"]

INCLUDE_LINE = re.compile(r"^([ \t]*include[ \t]+)(\S+)[ \t]*$", re.M)


class NotSetUp(ValueError):
    """The running config includes no such module yet (the page offers Set up)."""


def ipc(*args):
    result = subprocess.run(["i3-msg", "-r", *args], capture_output=True, text=True, timeout=5)
    if result.returncode:
        raise ValueError(result.stderr.strip() or result.stdout.strip() or "Could not contact i3.")
    return json.loads(result.stdout)


def main_config():
    """The config file the running i3 loaded; if i3 can't be asked, the first
    of the standard locations that exists."""
    try:
        return Path(ipc("-t", "get_config")["included_configs"][0]["path"]).resolve(strict=True)
    except (ValueError, OSError, KeyError, IndexError, subprocess.TimeoutExpired):
        pass
    xdg = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    for candidate in (xdg / "i3" / "config", Path.home() / ".i3" / "config"):
        if candidate.is_file():
            return candidate.resolve()
    raise ValueError("No i3 config found.")


def loaded_module(name, included):
    """The included file called `name`, wherever the user keeps it."""
    found = {Path(entry["path"]).resolve() for entry in included[1:] if Path(entry["path"]).name == name}
    if not found:
        raise NotSetUp(f"Your i3 config doesn't include a {name} yet. Set up adds one.")
    if len(found) > 1:
        raise ValueError(f"Your i3 config includes more than one {name}; keep one.")
    return found.pop()


def expand_include(raw, base):
    """An include argument as a Path: ~ and $HOME expanded, relative paths
    taken from the including file's directory. May still contain a glob."""
    raw = re.sub(r"^~(?=/|$)", str(Path.home()), raw.strip("\"'"))
    raw = raw.replace("${HOME}", str(Path.home())).replace("$HOME", str(Path.home()))
    path = Path(raw)
    return path if path.is_absolute() else base / path


def find_include(source, base, target):
    """The one include line in `source` that points at `target`: a file, or a
    glob such as dir/keys/*.config (matched as a pattern, not expanded)."""
    def same(path):
        if any(char in target.name for char in "*?["):
            return path.name == target.name and path.parent.resolve() == target.parent.resolve()
        return path.exists() and path.resolve() == target.resolve()
    hits = [match for match in INCLUDE_LINE.finditer(source) if same(expand_include(match[2], base))]
    if len(hits) != 1:
        raise ValueError(f"Expected one include of {target.name}, found {len(hits)}.")
    return hits[0]


def substitute_include(source, base, target, replacement):
    """`source` with the include of `target` pointing at `replacement` instead
    (to validate a staged copy with i3 -C)."""
    match = find_include(source, base, target)
    return source[:match.start()] + match[1] + str(replacement) + source[match.end():]


def display_path(path):
    """~/… for paths under the home dir, as people write them in i3 configs."""
    try:
        return "~/" + str(Path(path).relative_to(Path.home()))
    except ValueError:
        return str(path)


def setup_module(name, files):
    """Create the module `name` and include it from the main config, validated
    with i3 -C and reloaded. `files(modules_dir)` returns {path relative to
    modules_dir: text} for the module and anything it needs; modules_dir is
    modules/ beside the main config. Existing files are kept; files created
    here are removed again if i3 rejects the result."""
    with active_config_lock(True) as (main, included):
        if any(Path(entry["path"]).name == name for entry in included[1:]):
            return
        original = main.read_text()
        modules = main.parent / "modules"
        created = []
        try:
            for relative, text in files(modules).items():
                path = modules / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                try:
                    with path.open("x") as stream:
                        created.append(path)
                        stream.write(text)
                except FileExistsError:
                    pass
            updated = original + ("" if original.endswith("\n") else "\n") \
                + f"\n# Added by Revenant's Settings\ninclude {display_path(modules / name)}\n"
            with tempfile.TemporaryDirectory(prefix="i3-setup-") as staging:
                staged = Path(staging) / "config"
                staged.write_text(updated)
                validate_config(staged, main.parent)
            replace_and_reload(main, original, updated)
        except Exception:
            # A newer main may use the new modules. Only clean up if the old main is back.
            try:
                unchanged = main.read_text() == original
            except (OSError, UnicodeError):
                unchanged = False
            if unchanged:
                for path in created:
                    path.unlink(missing_ok=True)
                    for folder in path.parents:
                        if folder == main.parent:
                            break
                        try:
                            folder.rmdir()
                        except OSError:
                            break
            raise


@contextmanager
def config_lock(main, editing):
    # A rename replaces the config inode, not this per-user lock. Do not key
    # it on the session's XDG dirs or on the spelling of a Stow/symlink alias.
    folder = Path.home() / ".local/state/revenant/i3-locks"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    key = hashlib.sha256(os.fsencode(main.resolve(strict=True))).hexdigest()
    fd = os.open(folder / key, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(fd, (fcntl.LOCK_EX if editing else fcntl.LOCK_SH) | fcntl.LOCK_NB)
        yield
    finally:
        os.close(fd)


@contextmanager
def active_config_lock(editing):
    included = ipc("-t", "get_config")["included_configs"]
    main = Path(included[0]["path"]).resolve(strict=True)
    with config_lock(main, editing):
        included = ipc("-t", "get_config")["included_configs"]
        if Path(included[0]["path"]).resolve(strict=True) != main:
            raise ValueError("The active i3 config changed. Refresh and retry.")
        yield main, included


def validate_config(staged_main, directory):
    check = subprocess.run(["i3", "-C", "-c", str(staged_main)], cwd=directory,
                           capture_output=True, text=True, timeout=10)
    if check.returncode:
        messages = (check.stderr + "\n" + check.stdout).strip().splitlines()
        detail = next((line for line in messages if "Duplicate keybinding" in line),
                      next(iter(messages), "Check the i3 configuration."))
        raise ValueError("i3 rejected the change. " + detail)


def palette_include(included, path):
    path = path.resolve()
    return next((entry for entry in included[1:] if Path(entry["path"]).resolve() == path), None)


def apply_palette(path, *, connect=False):
    with active_config_lock(True) as (main, included):
        entry = palette_include(included, path)
        if entry is None and not connect:
            return False
        palette = path.read_text()
        original = main.read_text()
        if entry is None:
            value = str(path)
            if not re.fullmatch(r"[a-zA-Z0-9/_.+@%:=, -]+", value):
                raise ValueError("Revenant's palette path cannot be used safely in an i3 include.")
            include = value.replace(" ", r"\ ")
            updated = original + ("" if original.endswith("\n") else "\n") \
                + f"\n# Window colours managed by Revenant\ninclude {include}\n"
            # Stage beside the main config so existing relative includes resolve.
            with tempfile.NamedTemporaryFile(mode="w", dir=main.parent, prefix=".revenant-i3-") as staged:
                staged.write(updated)
                staged.flush()
                validate_config(Path(staged.name), main.parent)
            if path.read_text() != palette:
                raise ValueError("The i3 palette changed during validation. Try again.")
            replace_and_reload(main, original, updated)
        elif entry.get("raw_contents") != palette:
            other_configs = [(Path(row["path"]), row["raw_contents"]) for row in included if row is not entry]

            def unchanged():
                return all(file.read_bytes().decode() == loaded for file, loaded in other_configs)

            if not connect and not unchanged():
                raise ValueError("Reload i3 to apply the palette along with your other config changes.")
            validate_config(main, main.parent)
            if path.read_text() != palette or (connect and main.read_text() != original) or (not connect and not unchanged()):
                raise ValueError("The i3 configuration changed during validation. Try again.")
            command("reload")
        return True


def command(command_text):
    replies = ipc(command_text)
    if not replies or not all(reply.get("success") for reply in replies):
        raise ValueError("i3 declined the command.")


def replace_and_reload(path, original, updated):
    replace_files_and_reload([(path, original, updated)])


def replace_files_and_reload(changes, *, reload=True):
    """Exchange validated files, retaining what was actually at each name."""
    written = []
    try:
        for path, original, updated in changes:
            destination = path.resolve(strict=True)
            before = destination.read_bytes()
            if before.decode().replace("\r\n", "\n").replace("\r", "\n") != original:
                raise ValueError(f"{destination} changed during validation. Refresh and retry.")
            proposed = updated.encode()
            with tempfile.NamedTemporaryFile(dir=destination.parent, prefix=".keys-", delete=False) as handle:
                displaced = Path(handle.name)
                try:
                    handle.write(proposed)
                    handle.flush()
                    displaced.chmod(destination.stat().st_mode & 0o777)
                    with opened(destination.parent, os.O_RDONLY | os.O_DIRECTORY) as fd:
                        rename(displaced.name, destination.name, fd, 2)  # RENAME_EXCHANGE
                except Exception:
                    displaced.unlink(missing_ok=True)
                    raise
            written.append((destination, displaced, proposed))
            if displaced.read_bytes() != before:
                raise ValueError(f"{destination} changed during publication; no reload sent.")
        if reload:
            command("reload")
    except (ValueError, OSError, subprocess.TimeoutExpired) as error:
        if not written:
            raise
        uncertain = []
        for destination, displaced, proposed in reversed(written):
            try:
                if destination.read_bytes() != proposed:
                    raise ValueError("The active file changed after publication")
                previous = displaced.read_bytes()
                with opened(destination.parent, os.O_RDONLY | os.O_DIRECTORY) as fd:
                    rename(displaced.name, destination.name, fd, 2)
                if destination.read_bytes() != previous or displaced.read_bytes() != proposed:
                    raise ValueError("The files changed during rollback")
                displaced.unlink()
            except (ValueError, OSError) as exc:
                uncertain.append(f"{destination}: {exc}. Recovery path: {displaced}")
        if uncertain:
            raise ValueError(f"i3 change failed: {error}. Rollback not confirmed: " + "; ".join(uncertain)) from error
        raise ValueError(f"i3 change failed: {error}. Displaced config files were restored on disk.") from error
    for _, displaced, _ in written:
        displaced.unlink()
