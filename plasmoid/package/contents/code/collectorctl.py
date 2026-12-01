# SPDX-License-Identifier: GPL-2.0-or-later
"""Unprivileged frontend for the optional, system-packaged collector."""
import grp
import hashlib
from itertools import islice
import json
import os
import platform
import re
import signal
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import uuid
from pathlib import Path

# Plasma invokes this entry point with python -I. Import only its sibling helper.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import widgetupdate

PACKAGE = "netwatch-collector"
PACMAN = "/usr/bin/pacman"
CONF = "/usr/bin/pacman-conf"
PKEXEC = "/usr/bin/pkexec"
SYSTEMCTL = "/usr/bin/systemctl"
DNF = "/usr/bin/dnf5"
RPM = "/usr/bin/rpm"
APT = "/usr/bin/apt-get"
DPKG = "/usr/bin/dpkg"
MANAGE = "/usr/lib/netwatch-collector/manage"
SOURCE_BUNDLE = Path(__file__).resolve().parents[1] / "data/collector-source.tar.gz"


def run(*args, timeout=15):
    return subprocess.run(args, capture_output=True, text=True, errors="replace",
                          env={**os.environ, "LC_ALL": "C"}, timeout=timeout, check=False)


def pacman_provider():
    result = run(PACMAN, "-Spdd", "--print-format", "%r/%n", "--", PACKAGE)
    if result.returncode or not re.fullmatch(r"[\w.+-]+/" + PACKAGE, result.stdout.strip()):
        return ""
    repo = result.stdout.strip().split("/")[0]
    policy = run(CONF, "--repo", repo, "SigLevel")
    if policy.returncode:
        return ""
    if not policy.stdout.strip():
        policy = run(CONF, "SigLevel")
    flags = set(policy.stdout.split())
    if policy.returncode or not {"PackageRequired", "PackageTrustedOnly"} <= flags:
        return ""
    return repo


def package_manager():
    release = platform.freedesktop_os_release()
    family = {release.get("ID", ""), *release.get("ID_LIKE", "").split()}
    if {"arch", "archarm", "cachyos"} & family:
        manager, commands = "pacman", (PACMAN, CONF)
    elif "fedora" in family and not os.path.exists("/run/ostree-booted"):
        manager, commands = "dnf", (DNF, RPM)
    elif "ubuntu" in family:
        manager, commands = "apt", (APT, DPKG, "/usr/bin/dpkg-query")
    else:
        return ""
    return manager if all(os.access(path, os.X_OK) for path in (*commands, PKEXEC)) else ""


def package_state(manager):
    if manager == "apt":
        query = run("/usr/bin/dpkg-query", "-W", "-f=${db:Status-Status} ${db:Status-Eflag}", PACKAGE)
        if query.returncode == 0:
            state, _, flag = query.stdout.strip().partition(" ")
            return state, flag == "reinstreq"
    if manager == "dnf" and run(RPM, "-q", "--quiet", PACKAGE).returncode == 0:
        return "installed", False
    if manager == "pacman" and run(PACMAN, "-Qq", "--", PACKAGE).returncode == 0:
        return "installed", False
    return "not-installed", False


def installed_package(manager):
    state, _ = package_state(manager)
    return state == "installed"


def apt_checks_signatures(source_entry, apt_pkg):
    # APT also reports administrator overrides such as [trusted=yes] as trusted.
    name, _, number = source_entry.rpartition(":")
    if not number.isdecimal() or int(number) < 1:
        return False
    position = int(number) - 1
    path = Path(name)
    if path.suffix == ".sources":
        # APT ignores full-line comments in sources. Python's TagFile
        # uses the control-file parser without that option.
        with path.open() as stream, tempfile.TemporaryFile(mode="w+", encoding="utf-8") as uncommented:
            uncommented.writelines(line for line in stream if not line.startswith("#"))
            uncommented.seek(0)
            with apt_pkg.TagFile(uncommented) as entries:
                entry = next(islice(entries, position, None), None)
                return entry is not None and "Trusted" not in entry
    if path.suffix == ".list":
        with path.open() as stream:
            line = next(islice(stream, position, None), "")
            entry = re.match(r"^\s*deb\s+(?:\[([^]]*)\]\s+)?\S", line)
            return bool(entry) and not re.search(r"\btrusted\s*=", entry[1] or "", re.I)
    return False


def apt_provider():
    try:
        import apt_pkg
    except ImportError:
        return ""
    apt_pkg.init()
    cache = apt_pkg.Cache(None)
    if PACKAGE not in cache:
        return ""
    candidate = apt_pkg.DepCache(cache).get_candidate_ver(cache[PACKAGE])
    if not candidate:
        return ""
    indexes = {file.filename for file, _ in candidate.file_list if file.index_type == "Debian Package Index"}
    query = run(APT, "indextargets", "--format", "$(FILENAME)|$(SOURCESENTRY)|$(TRUSTED)")
    verified = set()
    for line in query.stdout.splitlines():
        fields = line.split("|")
        if len(fields) == 3 and fields[0] in indexes:
            filename, entry, trusted = fields
            if trusted != "yes" or not apt_checks_signatures(entry, apt_pkg):
                return ""
            verified.add(filename)
    return candidate.ver_str if not query.returncode and indexes and indexes == verified else ""


def provider_for(manager):
    if manager == "pacman":
        return pacman_provider()
    if manager == "dnf":
        query = run(DNF, "-q", "--cacheonly", "--assumeno", "repoquery", "--available", "--queryformat",
                    "%{name} %{repoid}\\n", PACKAGE)
        if not query.returncode:
            for line in query.stdout.splitlines():
                match = re.fullmatch(PACKAGE + r" ([A-Za-z0-9_][A-Za-z0-9_.:-]*)", line)
                if match:
                    policy = run(DNF, "--dump-repo-config", match[1])
                    if not policy.returncode and re.search(r"^pkg_gpgcheck = 1$", policy.stdout, re.M):
                        return match[1]
    if manager == "apt":
        return apt_provider()
    return ""


def install_command(manager, provider):
    if manager == "pacman":
        return (PACMAN, "-S", "--needed", "--noconfirm", "--", provider + "/" + PACKAGE)
    if manager == "dnf":
        # Require package signatures and already imported keys for this transaction.
        return (DNF, "-y", f"--setopt={provider}.pkg_gpgcheck=1", f"--setopt={provider}.gpgkey=",
                "install", "--from-repo=" + provider, PACKAGE)
    if manager == "apt":
        return (APT, "-y", "--no-remove", "-o", "APT::Get::AllowUnauthenticated=false",
                "install", PACKAGE + "=" + provider)
    raise ValueError("Unsupported package manager")


class BuildCancelled(Exception):
    pass


def desktop_admin():
    groups = {os.getgid(), *os.getgroups()}
    for group in ("wheel", "sudo"):
        try:
            if grp.getgrnam(group).gr_gid in groups:
                return True
        except KeyError:
            continue
    return False


def build_cache():
    return Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "netwatch"


def cancel_build(job):
    if not re.fullmatch(r"[0-9a-f-]{1,64}", job):
        return
    cache = build_cache()
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    (cache / f"cancel-{job}").touch()
    for work in cache.glob(f"build-{job}-*"):
        try:
            (work / "cancel").touch()
        except FileNotFoundError:
            pass


def check_cancelled(work, client_pid):
    job = work.name.removeprefix("build-").rsplit("-", 1)[0]
    if (work / "cancel").exists() or (work.parent / f"cancel-{job}").exists():
        raise BuildCancelled()
    if client_pid is not None and client_pid != os.getppid():
        raise BuildCancelled()


def supported_rust_version(version):
    match = re.match(r"(?:\d+:)?(\d+)\.(\d+)", version)
    return bool(match and tuple(map(int, match.groups())) >= (1, 87))


def apt_cargo():
    installed = [int(m[1]) for path in Path("/usr/bin").glob("cargo-1.*")
                 if (m := re.fullmatch(r"cargo-1\.(\d+)", path.name))
                 and path.with_name("rustc-1." + m[1]).is_file()]
    if installed and max(installed) >= 87:
        return f"cargo-1.{max(installed)}"
    policy = run("/usr/bin/apt-cache", "policy", "rustc").stdout
    candidate = re.search(r"Candidate: (\S+)", policy)
    if candidate and supported_rust_version(candidate[1]):
        return "cargo"
    names = run("/usr/bin/apt-cache", "pkgnames", "cargo-").stdout.splitlines()
    versions = [int(match[1]) for name in names if (match := re.fullmatch(r"cargo-1\.(\d+)", name))]
    if not versions or max(versions) < 87:
        raise RuntimeError("Rust 1.87 or later is required. Refresh the APT package index and retry.")
    return f"cargo-1.{max(versions)}"


def build_packages(manager):
    if manager == "pacman":
        return ["base-devel", "cargo", "clang", "libbpf"]
    if manager == "dnf":
        return ["cargo", "gcc", "clang", "libbpf-devel", "kernel-headers", "rpm-build", "systemd-rpm-macros"]
    cargo = apt_cargo()
    packages = [cargo, "build-essential", "clang", "libbpf-dev", "linux-libc-dev", "dpkg-dev"]
    if cargo == "cargo":
        packages.append("rustc")
    return packages


def apt_tool_ready(package):
    query = run("/usr/bin/dpkg-query", "-W", "-f=${db:Status-Status} ${Version}", package)
    state, _, version = query.stdout.partition(" ")
    return query.returncode == 0 and state == "installed" and (package != "rustc" or supported_rust_version(version))


def missing_tools(manager):
    packages = build_packages(manager)
    if manager == "pacman":
        result = run(PACMAN, "-T", "--", *packages)
        if result.returncode not in (0, 127):
            raise RuntimeError(result.stderr)
        return [p for p in packages if p in result.stdout.splitlines()]
    if manager == "dnf":
        return [p for p in packages if run(RPM, "-q", "--quiet", p).returncode]
    return [p for p in packages if not apt_tool_ready(p)]


def build_package(manager, work, client_pid=None):
    if os.geteuid() == 0:
        raise RuntimeError("Build the collector as your desktop user.")
    with tarfile.open(SOURCE_BUNDLE) as archive:
        archive.extractall(work, filter="data")
    source = work / "collector"
    env = {**os.environ, "LC_ALL": "C", "CARGO_TARGET_DIR": str(work / "target"),
           "BPF_CLANG": "/usr/bin/clang", "PKGDEST": str(work), "BUILDDIR": str(work / "build")}
    env.pop("CARGO_BUILD_TARGET", None)
    env.pop("RUSTFLAGS", None)
    if manager == "pacman":
        commands = [(["/usr/bin/makepkg"], source / "arch")]
        pattern = "netwatch-collector-*.pkg.tar*"
    else:
        cargo = "/usr/bin/cargo"
        if manager == "apt":
            name = apt_cargo()
            cargo = "/usr/bin/" + name
            env["RUSTC"] = cargo.replace("/cargo", "/rustc")
        fmt = "rpm" if manager == "dnf" else "deb"
        commands = [([cargo, "build", "--locked", "--release"], source),
                    (["/bin/sh", str(source / "native/build"), fmt, str(work / "target/release" / PACKAGE),
                      str(work)], source)]
        pattern = f"netwatch-collector*.{fmt}"
    for args, cwd in commands:
        with (work / "build.log").open("w+b") as log:
            child = subprocess.Popen(args, cwd=cwd, env=env, stdout=log, stderr=subprocess.STDOUT,
                                     start_new_session=True)
            try:
                while child.poll() is None:
                    check_cancelled(work, client_pid)
                    try:
                        child.wait(timeout=0.3)
                    except subprocess.TimeoutExpired:
                        pass
            finally:
                if child.poll() is None:
                    try:
                        os.killpg(child.pid, signal.SIGTERM)
                        child.wait(timeout=1)
                    except subprocess.TimeoutExpired:
                        os.killpg(child.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    child.wait()
            if child.returncode:
                log.seek(max(0, log.tell() - 2400))
                raise RuntimeError(log.read().decode(errors="replace").strip())
    artifacts = [p for p in work.glob(pattern) if p.is_file() and not p.name.endswith(".sig")]
    if len(artifacts) != 1:
        raise RuntimeError("The build did not produce a unique collector package.")
    return artifacts[0]


def tool_install_command(manager, packages):
    commands = {"pacman": (PACMAN, "-S", "--needed", "--noconfirm", "--"),
                "dnf": (DNF, "-y", "install"),
                "apt": (APT, "-y", "--no-remove", "install")}
    return (*commands[manager], *packages)


def local_install_command(manager, package):
    if manager == "pacman":
        return (PACMAN, "-U", "--needed", "--noconfirm", "--", str(package))
    return tool_install_command(manager, [str(package)])


def bundled_package(manager):
    if not widgetupdate.user_install() or not desktop_admin():
        return None
    arch = platform.machine()
    patterns = {
        ("apt", "x86_64"): "{name}_{version}-1_amd64.deb",
        ("apt", "aarch64"): "{name}_{version}-1_arm64.deb",
        ("dnf", "x86_64"): "{name}-{version}-1*.x86_64.rpm",
        ("dnf", "aarch64"): "{name}-{version}-1*.aarch64.rpm",
        ("pacman", "x86_64"): "{name}-{version}-1-x86_64.pkg.tar.zst",
    }
    pattern = patterns.get((manager, arch))
    if not pattern:
        return None
    version = widgetupdate.metadata(widgetupdate.ROOT)
    packages = list(widgetupdate.RELEASE.glob(pattern.format(name=PACKAGE, version=version)))
    return packages[0] if len(packages) == 1 else None


def newer_bundle(manager, package):
    if manager == "apt":
        version = package.name.split("_")[1]
        installed = run("/usr/bin/dpkg-query", "-W", "-f=${Version}", PACKAGE)
        return installed.returncode == 0 and run(DPKG, "--compare-versions", installed.stdout.strip(), "lt", version).returncode == 0
    if manager == "dnf":
        evr = package.name.removeprefix(PACKAGE + "-").rsplit(".", 2)[0]
        installed = run(DNF, "-q", "--cacheonly", "--disable-repo=*", "repoquery", "--installed",
                        "--whatprovides", f"{PACKAGE} >= {evr}", "--queryformat", "%{name}")
        return installed.returncode == 0 and not installed.stdout.strip()
    version = package.name.removeprefix(PACKAGE + "-").rsplit("-", 1)[0]
    return run(PACMAN, "-T", f"{PACKAGE}>={version}").returncode == 127


def stage_verified_package(source, stage):
    # Verify a private snapshot so a simultaneous widget update cannot replace it.
    package = stage / source.name
    manifest = stage / "SHA256SUMS"
    for name in ("SHA256SUMS", "SHA256SUMS.sig", "release.gpg", source.name):
        shutil.copyfile(source.parent / name, stage / name)
    widgetupdate.verify(stage / "release.gpg", stage / "SHA256SUMS.sig", manifest)
    digest = hashlib.sha256(package.read_bytes()).hexdigest()
    if f"{digest}  {package.name}" not in manifest.read_text().splitlines():
        raise ValueError("The collector package does not match the signed release.")
    return package


def install_bundle(upgrade):
    state = status()
    capability = "bundleUpdate" if upgrade else "bundleInstall"
    if not state[capability] or os.geteuid() == 0:
        return {"result": "unavailable"}
    manager = state["manager"]
    source = bundled_package(manager)
    if not source:
        return {"result": "unavailable"}
    with tempfile.TemporaryDirectory(prefix="netwatch-package-") as directory:
        package = stage_verified_package(source, Path(directory))
        if not status()[capability]:
            return {"result": "unavailable"}
        if upgrade and not newer_bundle(manager, package):
            return {"result": "unavailable"}
        result = authorize(*local_install_command(manager, package))
    if upgrade:
        return result
    return enable_after_install(result)


def install_from_source(job=None, client_pid=None):
    if os.geteuid() == 0 or not desktop_admin():
        return {"result": "unavailable"}
    job = job or uuid.uuid4().hex
    if not re.fullmatch(r"[0-9a-f-]{1,64}", job):
        return {"result": "unavailable"}
    cache = build_cache()
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=f"build-{job}-", dir=cache) as directory:
        work = Path(directory)
        # Defer cancellation during package transactions, so the manager can finish safely.
        def stop(signum, frame):
            (work / "cancel").touch()

        previous = signal.signal(signal.SIGTERM, stop)
        try:
            state = status()
            if not state["localBuild"]:
                return {"result": "unavailable"}
            manager = state["manager"]
            missing = missing_tools(manager)
            check_cancelled(work, client_pid)
            if missing:
                reply = authorize(*tool_install_command(manager, missing))
                if reply["result"] != "ok":
                    return reply
            check_cancelled(work, client_pid)
            package = build_package(manager, work, client_pid)
            state = status()
            check_cancelled(work, client_pid)
            if state["manager"] != manager:
                return {"result": "unavailable"}
            if state["localBuild"]:
                reply = authorize(*local_install_command(manager, package))
                if reply["result"] != "ok":
                    return reply
                state = status()
            check_cancelled(work, client_pid)
            return authorize(MANAGE, "enable") if state["manageable"] else {"result": "unavailable"}
        except BuildCancelled:
            return {"result": "cancelled"}
        finally:
            signal.signal(signal.SIGTERM, previous)
            (cache / f"cancel-{job}").unlink(missing_ok=True)


def remove_command(manager):
    # The low-level managers refuse removal if another package depends on this one.
    return {"apt": (DPKG, "--purge", PACKAGE), "dnf": (RPM, "-e", PACKAGE),
            "pacman": (PACMAN, "-R", "--noconfirm", "--", PACKAGE)}[manager]


def unit_properties(kind):
    unit = f"{PACKAGE}@{os.getuid()}.{kind}"
    query = run(SYSTEMCTL, "--system", "show", "-p", "LoadState,ActiveState,UnitFileState,FragmentPath",
                "--", unit)
    props = dict(line.split("=", 1) for line in query.stdout.splitlines() if "=" in line)
    if "LoadState" not in props or (query.returncode and props["LoadState"] != "not-found"):
        raise RuntimeError(query.stderr.strip() or "Cannot read systemd unit state")
    return props


def uses_legacy_unit(kind, unit, package_present):
    if unit["LoadState"] == "not-found":
        return False
    vendor_path = f"/usr/lib/systemd/system/{PACKAGE}@.{kind}"
    return not package_present or os.path.realpath(unit.get("FragmentPath", "")) != vendor_path


def available_provider(manager):
    try:
        return provider_for(manager)
    except (OSError, RuntimeError, SystemError, subprocess.TimeoutExpired):
        return ""


def build_tool_status(manager):
    try:
        return missing_tools(manager)
    except (RuntimeError, OSError, subprocess.TimeoutExpired):
        return []  # The build action retries the tool check and reports its error.


def install_options(manager, can_install, can_upgrade):
    options = {"provider": "", "repositoryUpdates": False, "bundleInstall": False,
               "bundleUpdate": False, "localBuild": False, "buildTools": []}
    if not (can_install or can_upgrade):
        return options

    provider = available_provider(manager)
    options["repositoryUpdates"] = bool(provider)
    package = None if provider else bundled_package(manager)
    if can_upgrade:
        options["bundleUpdate"] = bool(package and newer_bundle(manager, package))
        return options

    options["provider"] = provider
    if package:
        options["bundleInstall"] = True
        return options

    options["localBuild"] = source_build_available()
    if options["localBuild"] and not provider:
        options["buildTools"] = build_tool_status(manager)
    return options


def source_build_available():
    return platform.machine() in ("x86_64", "aarch64") and SOURCE_BUNDLE.is_file() and desktop_admin()


def systemd_status(package_present):
    socket = unit_properties("socket")
    service = unit_properties("service")
    # Local administrator units override vendor units, including after migration.
    legacy = uses_legacy_unit("socket", socket, package_present) or uses_legacy_unit("service", service, package_present)
    return {
        "legacy": legacy,
        "enabled": socket.get("UnitFileState") == "enabled",
        "active": socket.get("ActiveState") == "active",
        "running": service.get("ActiveState") in ("active", "activating", "deactivating"),
    }


def status():
    manager = package_manager()
    install_state, needs_reinstall = package_state(manager)
    installed = install_state == "installed"
    incomplete = install_state in ("half-installed", "unpacked", "half-configured", "triggers-awaited", "triggers-pending")
    package_present = installed or incomplete or needs_reinstall
    units = systemd_status(package_present)
    legacy = units["legacy"]
    removable = package_present and not (legacy or needs_reinstall)
    can_install = bool(manager and not (package_present or legacy))
    can_upgrade = installed and removable
    return {
        **install_options(manager, can_install, can_upgrade),
        **units,
        "manager": manager, "installed": installed,
        "incomplete": incomplete, "needsReinstall": needs_reinstall, "removable": removable,
        "manageable": can_upgrade and os.access(MANAGE, os.X_OK),
    }


def authorize(*args):
    result = run(PKEXEC, "--disable-internal-agent", *args, timeout=None)
    if result.returncode == 126:
        return {"result": "cancelled"}
    if result.returncode:
        return {"result": "error", "detail": result.stderr.strip()[-1200:]}
    return {"result": "ok"}


def manage_account(verb, state):
    if state["manageable"]:
        return authorize(MANAGE, verb)
    return {"result": "unavailable"}


def enable_after_install(result):
    if result["result"] != "ok":
        return result
    return manage_account("enable", status())


def install_from_repository(state):
    if not state["provider"]:
        return manage_account("enable", state)
    result = authorize(*install_command(state["manager"], state["provider"]))
    return enable_after_install(result)


def refresh_repository(manager):
    if manager != "dnf":
        return {"result": "unavailable"}
    result = run(DNF, "-q", "--assumeno", "--refresh", "makecache", timeout=90)
    if result.returncode:
        return {"result": "error", "detail": result.stderr.strip()[-1200:]}
    return {"result": "ok"}


def package_action(verb, state):
    if verb == "status":
        return {"result": "ok", "state": state}
    if verb == "refresh":
        return refresh_repository(state["manager"])
    if verb == "remove" and state["removable"]:
        return authorize(*remove_command(state["manager"]))
    if verb == "install":
        return install_from_repository(state)
    if verb in ("enable", "disable"):
        return manage_account(verb, state)
    return {"result": "unavailable"}


def action(verb, job=None):
    if verb == "cancel-build":
        cancel_build(job or "")
        return {"result": "ok"}
    if verb == "build":
        return install_from_source(job)
    if verb in ("install-bundle", "upgrade-bundle"):
        return install_bundle(verb == "upgrade-bundle")
    return package_action(verb, status())


if __name__ == "__main__":
    try:
        verb = sys.argv[1]
        job = sys.argv[2] if len(sys.argv) > 2 else None
        if verb == "build":
            # Plasma may kill its executable data source when Settings closes. The
            # worker observes that client PID and can always reap the compiler.
            worker = [sys.executable, "-I", __file__, "build-worker", job or uuid.uuid4().hex, str(os.getpid())]
            sys.exit(subprocess.run(worker, start_new_session=True).returncode)
        if verb == "build-worker":
            reply = install_from_source(job, int(sys.argv[3]))
        else:
            reply = action(verb, job)
    except subprocess.TimeoutExpired:
        reply = {"result": "timeout"}
    except (IndexError, OSError, ValueError, RuntimeError, subprocess.CalledProcessError, tarfile.TarError) as err:
        reply = {"result": "error", "detail": str(err)}
    print(json.dumps(reply))
