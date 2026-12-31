#!/usr/bin/env python3
"""Build and run Lens replay verification using isolated data and local TLS origins."""
import argparse
from pathlib import Path
import plistlib
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--derived-data', type=Path, default=Path('/tmp/lens-rule-qa-derived'))
    parser.add_argument('--output', type=Path, default=Path('/tmp/lens-rule-qa'))
    parser.add_argument('--skip-build', action='store_true')
    parser.add_argument('--ui', action='store_true', help='Open the real Send and Breakpoint UI for manual verification')
    parser.add_argument('--all', action='store_true', help='Run the complete app unit and UI suites')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    derived = args.derived_data.resolve()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)

    def run(command, log_name):
        print(f'Log: {output / log_name}', flush=True)
        with (output / log_name).open('w') as log:
            subprocess.run(command, cwd=root, stdout=log, stderr=subprocess.STDOUT, check=True)

    if not args.skip_build:
        run(['swift', 'test', '--package-path', 'ProxyEngine'], 'engine-tests.log')
        command = [
            'xcodebuild', 'build-for-testing', '-project', 'Lens.xcodeproj',
            '-scheme', 'Lens-Development', '-destination', 'platform=macOS',
            '-derivedDataPath', str(derived), '-parallel-testing-enabled', 'NO',
            '-skipMacroValidation', '-skipPackagePluginValidation',
            'CODE_SIGNING_ALLOWED=YES', 'CODE_SIGN_IDENTITY=-', 'CODE_SIGN_ENTITLEMENTS=',
            'ENABLE_HARDENED_RUNTIME=NO', 'ENABLE_APP_SANDBOX=NO',
            'PRODUCT_BUNDLE_IDENTIFIER=com.whitehyun.Lens.FigmaCapture',
        ]
        run(command, 'app-build.log')

    products = derived / 'Build/Products'
    plans = sorted((p for p in products.glob('*.xctestrun') if p.name != 'Lens-RuleQA.xctestrun'),
                   key=lambda p: p.stat().st_mtime)
    if not plans:
        raise RuntimeError('No built test plan. Run without --skip-build first.')
    plan = plistlib.loads(plans[-1].read_bytes())
    for configuration in plan.get('TestConfigurations', []):
        for target in configuration.get('TestTargets', []):
            target.setdefault('EnvironmentVariables', {}).update({
                'LENS_TEST_ISOLATION': '1',
                'LENS_RULE_UI_QA': '1' if args.ui else '0',
            })
    configured = products / 'Lens-RuleQA.xctestrun'
    configured.write_bytes(plistlib.dumps(plan))
    selectors = (['-only-testing:LensTests/RequestReplayIntegrationTests/testInteractiveReplayWorkspace']
                 if args.ui else [] if args.all else ['-only-testing:LensTests/RequestReplayIntegrationTests',
                                  '-only-testing:LensTests/ProxyCoordinatorTests'])
    run(['xcodebuild', 'test-without-building', '-xctestrun', str(configured),
         '-destination', 'platform=macOS', '-parallel-testing-enabled', 'NO', *selectors],
        'ui-test.log' if args.ui else 'app-tests.log')


if __name__ == '__main__':
    main()
