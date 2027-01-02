import base64
import hashlib
import importlib.util
import json
import plistlib
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

spec = importlib.util.spec_from_file_location('extension', Path(__file__).resolve().parents[2] / 'Scripts/browser-extension.py')
extension = importlib.util.module_from_spec(spec)
spec.loader.exec_module(extension)


class PackageTests(unittest.TestCase):
    def test_firefox_reviewer_source_reproduces_submission(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive = root / 'source.zip'
            extension.reviewer_source(archive)
            with zipfile.ZipFile(archive) as zipped:
                zipped.extractall(root)
            subprocess.run([sys.executable, 'Scripts/browser-extension.py', 'prepare', 'Info.plist',
                            'rebuilt', '--browser', 'firefox'], cwd=root, check=True)
            extension.prepare(extension.ROOT / 'Info.plist', root / 'expected', 'firefox')
            for name in extension.FILES:
                self.assertEqual((root / 'rebuilt' / name).read_bytes(), (root / 'expected' / name).read_bytes(), name)

    def test_versions_and_exact_runtime_package(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / 'TextWarden.app'
            plist = app / 'Contents/Info.plist'
            plist.parent.mkdir(parents=True)
            def write(name, build):
                plist.write_bytes(plistlib.dumps({'CFBundleShortVersionString': name, 'CFBundleVersion': build}))
            for name, build, numeric in [('0.5.2', '38', '0.5.2.38'), ('0.6.0-beta.1', '39', '0.6.0.39'), ('0.6.0', '40', '0.6.0.40')]:
                write(name, build)
                self.assertEqual(extension.version(plist), (numeric, name))
            for name, build in [('0.6.0', '65536'), ('0.6.0', '-1'), ('0.06.0', '40'), ('bad', '40')]:
                write(name, build)
                with self.assertRaises(ValueError): extension.version(plist)
            write('0.6.0', '40')
            destination = app / 'Contents/Resources/BrowserExtension'
            shared = root / 'shared-source'
            extension.prepare(plist, shared)
            subprocess.run(['node', '--check', str(shared / 'localization-data.js')], check=True)
            catalogs = json.loads((shared / 'localization-data.js').read_text().removeprefix('globalThis.textWardenMessages = ').removesuffix(';\n'))
            for code in ('arz', 'ha', 'pcm', 'ur'):
                self.assertTrue(catalogs[code]['Check this page'])
                self.assertFalse((shared / '_locales' / code).exists())
            for code in ('pt-BR', 'pt-PT'):
                self.assertIn(code, catalogs)
            source_manifest = json.loads((shared / 'manifest.json').read_text())
            self.assertEqual(source_manifest['version'], '0.6.0.40')
            self.assertIn('browser_specific_settings', source_manifest)
            self.assertIn('scripts', source_manifest['background'])
            self.assertIn('service_worker', source_manifest['background'])
            extension.prepare(plist, destination, 'chromium')
            chromium = json.loads((destination / 'manifest.json').read_text())
            self.assertEqual(chromium['background'], {'service_worker': 'background.js'})
            self.assertNotIn('browser_specific_settings', chromium)
            self.assertNotIn('theme_icons', chromium['action'])
            firefox_destination = destination.with_name('BrowserExtension-Firefox')
            extension.prepare(plist, firefox_destination, 'firefox')
            firefox = json.loads((firefox_destination / 'manifest.json').read_text())
            self.assertEqual(firefox['background'], {'scripts': ['localization-data.js', 'localization.js', 'pairing.js', 'background.js']})
            self.assertNotIn('key', firefox)
            self.assertEqual(firefox['browser_specific_settings']['gecko']['id'], 'browser@textwarden.io')
            self.assertEqual(firefox['browser_specific_settings']['gecko_android']['strict_min_version'], '142.0')
            for manifest, folder in [(chromium, destination), (firefox, firefox_destination)]:
                self.assertEqual(manifest['name'], 'TextWarden')
                for size, file in manifest['action']['default_icon'].items():
                    self.assertEqual(struct.unpack('>II', (folder / file).read_bytes()[16:24]), (int(size), int(size)))
            self.assertEqual(firefox['action']['default_icon'], chromium['action']['default_icon'])
            (destination / 'private-test.txt').write_text('Excluded fixture')
            archive = root / 'extension.zip'
            extension.package(app, archive)
            extension.verify(archive, '0.6.0', '0.6.0.40')
            with zipfile.ZipFile(archive) as zipped:
                self.assertEqual(set(zipped.namelist()), set(extension.FILES))
                manifest = json.loads(zipped.read('manifest.json'))
                digest = hashlib.sha256(base64.b64decode(manifest['key'], validate=True)).hexdigest()[:32]
                identifier = ''.join(chr(97 + int(n, 16)) for n in digest)
                self.assertEqual(identifier, 'cjihinlobjameeehbonjbheadlfmfnkk')
                self.assertEqual(manifest['background'], {'service_worker': 'background.js'})
                self.assertNotIn('browser_specific_settings', manifest)
            with self.assertRaises(ValueError): extension.verify(archive, '0.5.2', '0.5.2.38')
            extension.package(app, archive, 'firefox')
            extension.verify(archive, '0.6.0', '0.6.0.40', 'firefox')
            with zipfile.ZipFile(archive) as zipped:
                self.assertEqual(set(zipped.namelist()), set(extension.FILES))
                manifest = json.loads(zipped.read('manifest.json'))
                for key in ('key', 'minimum_chrome_version', 'version_name'):
                    self.assertNotIn(key, manifest)
                self.assertEqual(manifest['background'], {'scripts': ['localization-data.js', 'localization.js', 'pairing.js', 'background.js']})
            with self.assertRaises(ValueError): extension.verify(archive, '0.6.0', '0.6.0.40', 'firefox', signed=True)
            signed = root / 'extension.xpi'
            with zipfile.ZipFile(archive) as source, zipfile.ZipFile(signed, 'w') as target:
                for name in source.namelist(): target.writestr(name, source.read(name))
                target.writestr('META-INF/cose.sig', b'signed fixture')
            extension.verify(signed, '0.6.0', '0.6.0.40', 'firefox', signed=True)
            with zipfile.ZipFile(signed, 'a') as target: target.writestr('../outside', b'unsafe fixture')
            with self.assertRaises(ValueError): extension.verify(signed, '0.6.0', '0.6.0.40', 'firefox', signed=True)
            with self.assertRaises(ValueError): extension.verify(archive, '0.6.0', '0.6.0.40')
            write('0.6.1', '41')
            with self.assertRaises(ValueError): extension.package(app, archive)

    @unittest.skipUnless(sys.platform == 'darwin', 'Requires macOS codesign')
    def test_release_export_preserves_safari_sandbox(self):
        project = Path(__file__).resolve().parents[2]
        source = (project / 'Scripts/release.sh').read_text()
        export_function = 'export_app() {' + source.split('export_app() {', 1)[1].split('\n}\n', 1)[0] + '\n}'
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            binary = root / 'fixture'
            subprocess.run(['cc', '-x', 'c', '-o', str(binary), '-'], input=b'int main(void) { return 0; }', check=True, capture_output=True)
            archive = root / 'archive'
            app = archive / 'Products/Applications/TextWarden.app'
            safari = app / 'Contents/PlugIns/TextWardenBrowserExtension.appex'
            (app / 'Contents/Resources').mkdir(parents=True)
            for bundle, identifier in [(safari, 'io.textwarden.fixture.extension'), (app, 'io.textwarden.fixture')]:
                (bundle / 'Contents/MacOS').mkdir(parents=True, exist_ok=True)
                shutil.copyfile(binary, bundle / 'Contents/MacOS/fixture')
                (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({
                    'CFBundleIdentifier': identifier, 'CFBundleExecutable': 'fixture',
                    'CFBundlePackageType': 'XPC!' if bundle == safari else 'APPL',
                }))
                entitlements = project / ('SafariExtension/TextWardenBrowserExtension.entitlements' if bundle == safari else 'TextWarden.entitlements')
                if bundle == safari:
                    development = plistlib.loads(entitlements.read_bytes())
                    development['com.apple.security.get-task-allow'] = True
                    entitlements = root / 'development.plist'
                    entitlements.write_bytes(plistlib.dumps(development))
                subprocess.run(['codesign', '--force', '--sign', '-', '--entitlements', str(entitlements), str(bundle)], check=True, capture_output=True)
            # Exercise the real export function; ad-hoc signatures cannot use a timestamp server.
            script = 'codesign() { local args=(); for arg in "$@"; do [[ "$arg" == --timestamp ]] || args+=("$arg"); done; /usr/bin/codesign "${args[@]}"; }\n'
            # Supply the output of Xcode's Developer ID export without using an Apple account.
            export_fixture = r"""xcodebuild() {
                [[ "$1" == "-exportArchive" ]] || return 1
                local app="$RELEASE_DIR/export/TextWarden.app"
                cp -R "$ARCHIVE/Products/Applications/TextWarden.app" "$app" || return 1
                touch "$app/Contents/embedded.provisionprofile"
                /usr/bin/codesign --force --sign - --entitlements "$PROJECT_ROOT/SafariExtension/TextWardenBrowserExtension.entitlements" "$app/Contents/PlugIns/TextWardenBrowserExtension.appex" || return 1
                /usr/bin/codesign --force --sign - --entitlements "$PROJECT_ROOT/TextWarden.entitlements" "$app" || return 1
            }
"""
            script += export_fixture
            xpi = root / 'signed.xpi'
            xpi.write_bytes(b'signed fixture')
            script += export_function + '\nexport_app "$ARCHIVE" "$XPI"'
            environment = dict(os.environ, PROJECT_ROOT=str(project), RELEASE_DIR=str(root / 'release'),
                APP_NAME='TextWarden', ENTITLEMENTS='TextWarden.entitlements', DEVELOPER_ID='-', TEAM_ID='KSW8RTNTKJ', ARCHIVE=str(archive), XPI=str(xpi))
            subprocess.run(['bash', '-e', '-c', script], env=environment, check=True, capture_output=True)
            exported = root / 'release/export/TextWarden.app'
            self.assertEqual((exported / 'Contents/Resources/TextWarden-Browser-Extension-Firefox.xpi').read_bytes(), xpi.read_bytes())
            def entitlements(bundle):
                result = subprocess.run(['codesign', '-d', '--entitlements', '-', '--xml', str(bundle)], check=True, capture_output=True)
                return plistlib.loads(result.stdout)
            child = entitlements(exported / 'Contents/PlugIns/TextWardenBrowserExtension.appex')
            self.assertTrue(child.get('com.apple.security.app-sandbox'), 'Release export must preserve the Safari sandbox')
            self.assertEqual(child['com.apple.security.application-groups'], ['KSW8RTNTKJ.io.textwarden.browser'])
            self.assertNotIn('com.apple.security.files.user-selected.read-write', child)
            self.assertNotIn('com.apple.security.get-task-allow', child)
            self.assertEqual(entitlements(exported), plistlib.loads((project / 'TextWarden.entitlements').read_bytes()))
            failed_signing = export_fixture + 'codesign() { return 99; }\n' + export_function + '\nif result=$(export_app "$ARCHIVE" "$XPI"); then exit 1; fi'
            subprocess.run(['bash', '-c', failed_signing], env=environment, check=True, capture_output=True)

    def test_safari_shares_versions_and_packages_only_runtime_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            plist = root / 'app.plist'
            plist.write_bytes(plistlib.dumps({'CFBundleShortVersionString': '0.6.0', 'CFBundleVersion': '40'}))
            extension.prepare_safari(plist, root / 'resources', root / 'SafariInfo.plist')
            manifest = json.loads((root / 'resources/manifest.json').read_text())
            info = plistlib.loads((root / 'SafariInfo.plist').read_bytes())
            self.assertEqual({p.relative_to(root / 'resources').as_posix() for p in (root / 'resources').rglob('*') if p.is_file()}, set(extension.FILES))
            self.assertEqual(manifest['version'], '0.6.0.40')
            self.assertEqual(info['CFBundleIdentifier'], '$(PRODUCT_BUNDLE_IDENTIFIER)')
            self.assertEqual(info['CFBundleShortVersionString'], '0.6.0')
            self.assertEqual(info['CFBundleVersion'], '40')
            self.assertEqual(manifest['name'], 'TextWarden')
            self.assertEqual(info['CFBundleName'], manifest['name'])
            self.assertEqual(info['CFBundleDisplayName'], manifest['name'])
            self.assertEqual(info['LSMinimumSystemVersion'], '14.0')
            self.assertEqual(manifest['permissions'], ['activeTab', 'scripting', 'nativeMessaging'])
            self.assertNotIn('key', manifest)
            self.assertNotIn('browser_specific_settings', manifest)
            self.assertEqual(manifest['background'], {'scripts': ['localization-data.js', 'localization.js', 'pairing.js', 'background.js'], 'persistent': False})
            self.assertNotIn('theme_icons', manifest['action'])
            self.assertEqual(manifest['action']['default_icon'], {'16': 'toolbar-dark-16.png', '32': 'toolbar-dark.png'})


if __name__ == '__main__': unittest.main()
