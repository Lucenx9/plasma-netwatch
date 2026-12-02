# Maintain Plasma NetWatch

Run commands from the repository root.

## Check current sources

For every project task, search the web for current sources, including when you write, debug, or review code.
Prefer official documentation, release notes, and upstream source code.
Check that the guidance applies to the versions NetWatch supports.

## Choose the component

- **Widget and daemon.** The Plasma 6 widget reads JSON snapshots from one [Python daemon](plasmoid/package/contents/code/netwatchd.py) per user. For monitoring settings, check `daemonConfig()` in [Backend.qml](plasmoid/package/contents/ui/Backend.qml). These settings affect all widgets for that user, including how often they sample traffic. Each widget keeps its own appearance settings. For [snapshot paths](plasmoid/README.md#how-the-widget-receives-data) and [QML views](plasmoid/README.md#qml-source-files), use the widget guide.
- **Traffic accounting.** Interface counters supply billing totals. The optional Rust/eBPF collector counts IP bytes for recognized application scopes. Preserve the TCP fallback when the collector is unavailable. For filters, accounting windows, and per-user access, see the [collector guide](collector/README.md#what-the-counts-mean).
- **Packages and updates.** One release tag covers the widget, daemon, and collector. When changing widget updates, check GitHub downloads, KDE Store installs, and system packages. For version changes, signing, or compatibility tests between releases, follow the [release guide](release/README.md).

## Review widget interactions

- Use Plasma controls, theme icons, and Kirigami fonts, colors, and spacing. Check changed views with a larger system font.
- For compact layout changes, check horizontal panels, vertical panels, and the system tray. Keep adjacent labels steady when a rate changes digits or units.
- For popup navigation changes, check that keyboard focus stays visible. Check that Escape returns from application details to the application list.

## Refresh collector sources in the widget

The widget uses a source archive for local collector builds. When a change affects an input in [the bundle script](collector/bundle-sources.py), use this sequence.

1. Stage additions, removals, and renames of input files. The script selects files with `git ls-files`.
2. Run `python3 collector/bundle-sources.py`.
3. Run `python3 collector/bundle-sources.py --check`.
4. Include the updated `plasmoid/package/contents/data/collector-source.tar.gz` in the same commit as its inputs.

## Check the change

Run each check that applies to the change. For daemon lifecycle or history tests, point `XDG_RUNTIME_DIR` and `XDG_DATA_HOME` to temporary directories. This isolates the test from the desktop user's daemon and traffic history.

| Change | Check |
| --- | --- |
| Documentation only | Check the changed links and section anchors. Run `git diff --check`. |
| Python daemon or widget helpers | Run `python3 -m unittest discover -s plasmoid/tests -v`. |
| QML views or settings | Run the Qt 6 tests locally as described in [widget development](plasmoid/README.md#development). Run `./plasmoid/tests/smoke-plasma.sh` to load both the desktop and panel views. CI omits both checks. |
| Rust or eBPF | Follow the [collector build instructions](collector/README.md#build-from-source). For accounting changes, run the [installed collector test](collector/README.md#test-the-installed-collector) in a disposable desktop account. |
| Collector protocol | Test the previous client with the current collector. Test the current client with the previous collector. The [APT upgrade test](release/test-apt-upgrade) exercises both combinations when systemd is running. |
| Packages, upgrades, or signing | Use the matching job in [NetWatch CI](.github/workflows/ci.yml) for dependencies, test inputs, and commands. Run package installation and removal tests in a disposable container or VM. |

## Check Code Health with CodeScene

For changes to source files that CodeScene supports, use the CodeScene MCP tools.

1. Before committing, run `pre_commit_code_health_safeguard` on the local changes.
2. Before opening or updating a pull request, run `analyze_change_set` against the pull request's base branch.

If CodeScene reports a regression, review the finding in the changed code. After a fix, repeat the check. Report any remaining regression in the pull request. If CodeScene checks zero files or is unavailable, state that in the verification results.

## Open a pull request

- **Branch.** Name each new branch `type/short-description`. Use lowercase words separated by hyphens, as in `fix/popup-focus`.
- **Title.** Use `type(scope): description`, as in `fix(widget): restore keyboard focus`. Start the description with an English verb.
- **Type.** Use the same type in the branch name and the title. Choose `fix`, `feat`, `docs`, `test`, `refactor`, or `chore`.
- **Scope.** Use `widget`, `daemon`, `collector`, or `release` when one component is the focus. Use `type: description` if no single component is the focus.
- **Body.** Use the [pull request template](.github/pull_request_template.md) to describe the change and report the checks.
