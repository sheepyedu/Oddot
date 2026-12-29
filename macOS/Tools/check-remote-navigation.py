#!/usr/bin/python3 -I
"""Build the real Mac views with a synthetic, network-disabled window entry point."""

import argparse
import hashlib
import os
import plistlib
import re
import runpy
import shutil
import subprocess
import tempfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
MAC = TOOLS.parent


def mark_windows(src):
    """Attach non-interactive geometry probes only to the disposable test copy."""
    # SwiftUI omits its AX children in invisible windows. Use the same AppKit
    # markers as the to-do window tests. No button action or sheet is replaced.
    probes = (TOOLS / "TodoWindowChecks.swift").read_text().split("@main @MainActor enum TodoWindowChecks")[0]
    probes = re.sub(r"\bTarget\b", "NavigationTarget", probes)
    (src / "NavigationTargets.swift").write_text(
        probes.replace("private final class NavigationTarget", "final class NavigationTarget")
    )

    def mark(name, anchor, target, count=1):
        path = src / (name + ".swift")
        text = path.read_text()
        if text.count(anchor) != count:
            raise RuntimeError(f"Expected {count} occurrences of {anchor} in {name}.swift")
        path.write_text(text.replace(anchor, anchor + f".windowTarget({target})"))

    for name, identifier in [
        ("ConnectorViews", '"connectors.open." + item.id'),
        ("RemoteCodexPanel", '"codexRemote.manageServers"'),
        ("RemoteCodexPanel", '"codexRemote.directory." + profile.id'),
    ]:
        mark(name, f".accessibilityIdentifier({identifier})", identifier)
    # Capture the exact expression rendered by each directory Text, not an
    # independent lookup from the host or database.
    label = 'title + " · " + path'
    mark("RemoteCodexPanel", f"Text(verbatim: {label})", f'"folder.text", value: {label}')
    mark("ConnectorViews", '.tourTarget(.connected,when:id == "codex")', '"connector.done"')
    mark("Preferences", ".keyboardShortcut(.defaultAction)", '"settings.done"', count=2)
    mark("Preferences", "RemoteSettingsView()", '"settings.remote"')
    mark("RemoteSettingsView", "Text(host.label).font(.headline)", '"settings.host", value: host.label')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--edition", choices=("codex", "deepseek"), default="codex")
    parser.add_argument("--build-cache", type=Path, help="Reuse a private, source-keyed compiler output for local test iterations")
    options = parser.parse_args()
    os.umask(0o077)
    checks = runpy.run_path(str(MAC.parent / "check"))
    run, environment = checks["run"], checks["environment"]
    with tempfile.TemporaryDirectory(prefix="OddotRemoteNavigation.") as area:
        tmp = Path(area).resolve()
        env = environment(tmp / "build-home")
        env["DEVELOPER_DIR"] = subprocess.check_output(
            ["bash", TOOLS / "developer-dir.sh"], text=True
        ).strip()
        src = tmp / "src"
        src.mkdir()
        for file in (MAC / "Oddot").glob("*.swift"):
            shutil.copyfile(file, src / file.name)
        mark_windows(src)
        entry = src / "OddotApp.swift"
        entry.write_bytes(subprocess.check_output(
            ["sed", "/@main struct OddotDesktop/,/^}/d", entry], env=env
        ))
        bundle = tmp / "RemoteNavigation.app"
        binary = bundle / "Contents/MacOS/RemoteNavigation"
        binary.parent.mkdir(parents=True)
        (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleExecutable": binary.name,
            "CFBundleIdentifier": "local.oddot.tests.remote-navigation",
            "CFBundlePackageType": "APPL",
            "LSUIElement": True,
        }))
        flags = ["-parse-as-library", "-swift-version", "5", "-Onone",
                 "-target", os.uname().machine + "-apple-macos26.0",
                 "-D", "ODDOT_EDITION_" + options.edition.upper(),
                 "-D", "ODDOT_MEMORY_TEST", "-D", "ODDOT_ASSISTANT_FIXTURE"]
        # The private module lets us iterate on the test without rebuilding the app.
        key = hashlib.sha256(repr(flags).encode())
        key.update(subprocess.check_output(["xcrun", "swiftc", "--version"], env=env))
        sources = sorted(src.glob("*.swift"))
        for file in sources:
            key.update(file.name.encode() + b"\0" + file.read_bytes())
        cache = (options.build_cache or tmp / "build").resolve()
        cache.mkdir(mode=0o700, parents=True, exist_ok=True)
        if cache.stat().st_uid != os.getuid() or cache.stat().st_mode & 0o077:
            parser.error("Use a dedicated private build cache owned by the current user")
        product = cache / key.hexdigest()
        library = "libNavigationDesktop.dylib"
        if not product.exists():
            with tempfile.TemporaryDirectory(dir=cache) as workspace:
                build = Path(workspace) / "module"
                build.mkdir()
                run("xcrun", "swiftc", *flags, "-whole-module-optimization", "-num-threads", "4",
                    "-enable-testing", "-emit-library", "-emit-module", "-module-name", "NavigationDesktop",
                    "-emit-module-path", build / "NavigationDesktop.swiftmodule",
                    "-Xlinker", "-install_name", "-Xlinker", "@rpath/" + library,
                    *sources, "-o", build / library, env=env)
                build.rename(product)
        frameworks = bundle / "Contents/Frameworks"
        frameworks.mkdir()
        shutil.copyfile(product / library, frameworks / library)
        run("codesign", "--force", "--sign", "-", frameworks / library, env=env)
        test = tmp / "RemoteNavigationChecks.swift"
        test.write_text("@testable import NavigationDesktop\n" + (TOOLS / test.name).read_text())
        run("xcrun", "swiftc", *flags, "-I", product, "-L", product, "-lNavigationDesktop",
            "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks", test, "-o", binary, env=env)
        run("codesign", "--force", "--sign", "-", bundle, env=env)
        for language in ("en", "zh"):
            profile = tmp / language / "profile"
            profile.parent.mkdir()
            private = environment(profile)
            (profile.parent / "outside").touch()
            run("/usr/bin/sandbox-exec", "-D", f"SCRATCH={tmp}", "-D", f"BUNDLE={bundle}",
                "-D", f"TEST={binary}", "-D", f"PROFILE={profile}",
                "-D", f"LAUNCH_AGENTS={profile}/Library/LaunchAgents",
                "-f", TOOLS / "todo-window.sb", binary, language, env=private, cwd=profile, timeout=60)


if __name__ == "__main__":
    main()
