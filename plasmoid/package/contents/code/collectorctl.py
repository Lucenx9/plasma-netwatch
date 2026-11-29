# SPDX-License-Identifier: GPL-2.0-or-later
"""Unprivileged frontend for the optional, system-packaged collector."""
import json
import os
import platform
import re
import subprocess
import sys
from pathlib import Path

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


def installed_package(manager):
    if manager == "apt":
        query = run("/usr/bin/dpkg-query", "-W", "-f=${db:Status-Status}", PACKAGE)
        return query.returncode == 0 and query.stdout == "installed"
    if manager == "dnf":
        return run(RPM, "-q", "--quiet", PACKAGE).returncode == 0
    return manager == "pacman" and run(PACMAN, "-Qq", "--", PACKAGE).returncode == 0


def apt_checks_signatures(source_entry, apt_pkg):
    # APT also reports administrator overrides such as [trusted=yes] as trusted.
    name, _, number = source_entry.rpartition(":")
    if not number.isdecimal() or int(number) < 1:
        return False
    path = Path(name)
    with path.open() as stream:
        if path.suffix == ".sources":
            with apt_pkg.TagFile(stream) as entries:
                for index, entry in enumerate(entries, 1):
                    if index == int(number):
                        return "Trusted" not in entry
        elif path.suffix == ".list":
            for index, line in enumerate(stream, 1):
                if index == int(number):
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


def status():
    manager = package_manager()
    installed = installed_package(manager)
    socket = unit_properties("socket")
    service = unit_properties("service")
    # Local administrator units override vendor units, including after migration.
    legacy = any(
        unit["LoadState"] != "not-found" and
        (not installed or os.path.realpath(unit.get("FragmentPath", "")) != f"/usr/lib/systemd/system/{PACKAGE}@.{kind}")
        for kind, unit in (("socket", socket), ("service", service))
    )
    provider = provider_for(manager) if manager and not installed and not legacy else ""
    return {
        "manager": manager, "installed": installed, "legacy": legacy, "provider": provider,
        "manageable": installed and not legacy and os.access(MANAGE, os.X_OK),
        "enabled": socket.get("UnitFileState") == "enabled",
        "active": socket.get("ActiveState") == "active",
        "running": service.get("ActiveState") in ("active", "activating", "deactivating"),
    }


def authorize(*args):
    result = run(PKEXEC, "--disable-internal-agent", *args, timeout=None)
    if result.returncode == 126:
        return {"result": "cancelled"}
    if result.returncode:
        return {"result": "error", "detail": result.stderr.strip()[-1200:]}
    return {"result": "ok"}


def action(verb):
    state = status()
    if verb == "status":
        return {"result": "ok", "state": state}
    if verb == "refresh" and state["manager"] == "dnf":
        result = run(DNF, "-q", "--assumeno", "--refresh", "makecache", timeout=90)
        if result.returncode:
            return {"result": "error", "detail": result.stderr.strip()[-1200:]}
        return {"result": "ok"}
    if verb == "remove" and state["installed"] and not state["legacy"]:
        return authorize(*remove_command(state["manager"]))
    if verb == "install" and state["provider"]:
        result = authorize(*install_command(state["manager"], state["provider"]))
        if result["result"] != "ok":
            return result
        state = status()
    if verb == "install":
        verb = "enable"
    if verb in ("enable", "disable") and state["manageable"]:
        return authorize(MANAGE, verb)
    return {"result": "unavailable"}


if __name__ == "__main__":
    try:
        reply = action(sys.argv[1])
    except subprocess.TimeoutExpired:
        reply = {"result": "timeout"}
    except (IndexError, OSError, RuntimeError) as err:
        reply = {"result": "error", "detail": str(err)}
    print(json.dumps(reply))
