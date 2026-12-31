#!/usr/bin/env python3
"""Render the actual Lens views into PNGs without opening the user's data stores."""

import argparse
import glob
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=Path("/tmp/lens-figma-actual"))
    parser.add_argument("--derived-data", type=Path, default=Path("/tmp/lens-figma-derived"))
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument(
        "--bitmap", action="store_true",
        help="draw each window's views instead of asking WindowServer, for when the Mac is in use "
             "and the capture window can't take focus (inactive control colors, no glass or blur)",
    )
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    output = args.output.resolve()
    derived = args.derived_data.resolve()
    output.mkdir(parents=True, exist_ok=True)
    selectors = [
        "-only-testing:LensTests/FigmaOnboardingCaptureTests",
        "-only-testing:LensTests/FigmaWorkspaceCaptureTests",
    ]
    env = dict(os.environ, LENS_FIGMA_CAPTURE="1", TEST_RUNNER_LENS_FIGMA_CAPTURE="1")
    env["LENS_FIGMA_ARTIFACT_DIR"] = str(output)
    env["TEST_RUNNER_LENS_FIGMA_ARTIFACT_DIR"] = str(output)
    env.pop("TEST_RUNNER_LENS_CAPTURE_BITMAP", None)

    def run(command, log_name):
        print(f"Writing {output / log_name}", flush=True)
        with (output / log_name).open("w") as log:
            subprocess.run(command, cwd=root, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)

    if not args.skip_build:
        # Xcode: the setting reaches every target and takes fnmatch(3) patterns; without $(inherited) objects are linked twice.
        excluded = sorted(f'"{glob.escape(str(path))}"' for path in (root / "LensTests").glob("*.swift")
                          if not path.name.startswith("Figma"))
        # Xcode: -project ignores the package pins in the workspace.
        run([
            "xcodebuild", "build-for-testing", "-workspace", "Lens.xcworkspace",
            "-scheme", "Lens-Development", "-destination", "platform=macOS",
            "-derivedDataPath", str(derived), "-parallel-testing-enabled", "NO",
            "-skipMacroValidation", "-skipPackagePluginValidation",
            "CODE_SIGNING_ALLOWED=NO", "ENABLE_APP_SANDBOX=NO",
            "PRODUCT_BUNDLE_IDENTIFIER=com.whitehyun.Lens.FigmaCapture",
            "EXCLUDED_SOURCE_FILE_NAMES=$(inherited) " + " ".join(excluded), *selectors,
        ], "build.log")

    plans = sorted((derived / "Build/Products").glob("*.xctestrun"), key=lambda p: p.stat().st_mtime)
    if not plans:
        raise RuntimeError("No capture test bundle found. Run without --skip-build first.")
    with plans[-1].open("rb") as source:
        plan = plistlib.load(source)
    targets = [target for config in plan.get("TestConfigurations", [])
               for target in config.get("TestTargets", [])]
    if not targets:
        targets = [value for value in plan.values()
                   if isinstance(value, dict) and "TestHostPath" in value]
    if not targets:
        raise RuntimeError("Could not find test targets to configure the isolated host.")
    for target in targets:
        variables = target.setdefault("EnvironmentVariables", {})
        variables.update({
            "LENS_FIGMA_CAPTURE": "1",
            "LENS_FIGMA_ARTIFACT_DIR": str(output),
        })
        if args.bitmap:
            variables["LENS_CAPTURE_BITMAP"] = "1"
        else:
            variables.pop("LENS_CAPTURE_BITMAP", None)
    # Xcode: __TESTROOT__ resolves beside the .xctestrun.
    configured = plans[-1].parent / "Lens-FigmaCapture.xctestrun"
    with configured.open("wb") as destination:
        plistlib.dump(plan, destination)
    # Xcode: without both paths every run makes a DerivedData folder of its own.
    results = output / "capture.xcresult"
    shutil.rmtree(results, ignore_errors=True)
    try:
        run([
            "xcodebuild", "test-without-building", "-xctestrun", str(configured),
            "-destination", "platform=macOS", "-parallel-testing-enabled", "NO",
            "-derivedDataPath", str(derived), "-resultBundlePath", str(results), *selectors,
        ], "capture.log")
    except subprocess.CalledProcessError as error:
        hint = "" if args.bitmap else " If the Mac is in use, run again with --bitmap."
        raise RuntimeError(f"The capture tests failed; see {output / 'capture.log'}.{hint}") from error
    manifests = sorted(output.glob("*/manifest.json"))
    if len(manifests) != 2:
        raise RuntimeError("Expected both onboarding and workspace manifests; capture is incomplete.")
    count = sum(len(json.loads(path.read_text())) for path in manifests)
    print(f"Captured {count} production-view states in {output}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (subprocess.CalledProcessError, RuntimeError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
