// Regression test for the CI input boundary. Shorebird/Xcode/Pods are mocked;
// this test cannot build or publish an actual release or patch.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const repository = path.resolve(__dirname, '..');
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'verdict-shorebird-test-'));
const bash = process.env.BASH_BINARY || (process.platform === 'win32'
  ? 'C:/Program Files/Git/bin/bash.exe' : 'bash');
const harness = `
xcodebuild() { printf 'Xcode 26.6\\nBuild version %s\\n' "$MOCK_XCODE_BUILD"; }
pod() { echo '1.17.0'; }
git() {
  case "$1" in
    ls-tree) echo 'Native build inputs' ;;
    hash-object) cat > /dev/null; echo "$MOCK_NATIVE_TREE" ;;
    diff) return "$MOCK_NATIVE_DIFF" ;;
    *) return 1 ;;
  esac
}
shorebird() { printf '%s\\n' "$@" >> shorebird-args.txt; }
export -f xcodebuild pod git shorebird
bash tool/shorebird_codemagic.sh "$1"
`;

try {
  fs.mkdirSync(path.join(fixture, 'tool'));
  fs.mkdirSync(path.join(fixture, 'ios'));
  fs.mkdirSync(path.join(fixture, 'lib'));
  fs.writeFileSync(path.join(fixture, 'lib/main.dart'), [
    "  'REVENUECAT_IOS_API_KEY',",
    "  defaultValue: 'appl_mockSdkKey',",
    '',
  ].join('\n'));
  for (const name of ['shorebird.yaml', 'pubspec.yaml', 'pubspec.lock',
    'ios/Podfile.lock', 'tool/check_shorebird.sh', 'tool/shorebird_codemagic.sh']) {
    fs.copyFileSync(path.join(repository, name), path.join(fixture, name));
  }
  const argsFile = path.join(fixture, 'shorebird-args.txt');
  const run = (value, mode, release = '38.0.1+40', font = 'auto', overrides = {}) => {
    if (fs.existsSync(argsFile)) fs.unlinkSync(argsFile);
    const env = { ...process.env, SHOREBIRD_TOKEN: 'local-test-only',
      RELEASE_VERSION: release, PATCH_TRACK: 'stable', PATCH_FULL_ICON_FONT: font,
      PATCH_ALLOW_BUILD_FLAG_DIFFS: 'false',
      MOCK_XCODE_BUILD: '17F113',
      MOCK_NATIVE_TREE: '9d8968a1c54c9b6961ff5c8dc581bb0cd25997c5',
      MOCK_NATIVE_DIFF: '0',
      ...overrides };
    delete env.REVENUECAT_IOS_API_KEY;
    delete env.REVENUECAT_ANDROID_API_KEY;
    delete env.PATCH_DRY_RUN;
    if (value !== undefined) env.PATCH_DRY_RUN = value;
    return spawnSync(bash, ['-c', harness, 'test', mode], {
      cwd: fixture, env, encoding: 'utf8', windowsHide: true,
    });
  };

  let checks = 0;
  for (const [value, dryRun] of [
    ['true', true], ['True', true], ['TRUE', true], [' \tTrUe\r\n', true],
    ['false', false], ['False', false], ['FALSE', false], [' \tfAlSe\r\n', false],
  ]) {
    const validation = run(value, 'validate-patch');
    assert.equal(validation.status, 0, validation.stderr || validation.stdout);
    assert(validation.stdout.includes(`dry run: ${dryRun}`));
    assert(!fs.existsSync(argsFile), 'Validation must not invoke Shorebird.');
    const patch = run(value, 'patch');
    assert.equal(patch.status, 0, patch.stderr || patch.stdout);
    const args = fs.readFileSync(argsFile, 'utf8').trim().split(/\r?\n/);
    assert(args.includes('patch'));
    assert(args.includes('--release-version=38.0.1+40'));
    assert(args.includes('--track=stable'));
    assert.equal(args.includes('--dry-run'), dryRun);
    assert(args.includes('--no-tree-shake-icons'));
    checks += 2;
  }
  for (const value of [undefined, '', ' ', 'yes', '0', '1', 'f alse', '${{ inputs.dry_run }}']) {
    for (const mode of ['validate-patch', 'patch']) {
      const result = run(value, mode);
      assert.equal(result.status, 1);
      assert(result.stderr.includes('Invalid dry_run value'));
      assert(!fs.existsSync(argsFile), 'Invalid input must not invoke Shorebird.');
      checks++;
    }
  }
  for (const [font, fullFont] of [['auto', false], ['false', false], ['true', true]]) {
    const patch = run('true', 'patch', '38.0.1+39', font);
    assert.equal(patch.status, 0, patch.stderr || patch.stdout);
    const args = fs.readFileSync(argsFile, 'utf8').trim().split(/\r?\n/);
    assert(args.includes('--release-version=38.0.1+39'));
    assert(args.includes('--dart-define=REVENUECAT_ANDROID_API_KEY='));
    assert(args.includes('--dart-define=REVENUECAT_IOS_API_KEY=appl_mockSdkKey'));
    assert.equal(args.includes('--no-tree-shake-icons'), fullFont);
    assert(!args.includes('--allow-native-diffs'));
    assert(!args.includes('--allow-asset-diffs'));
    checks++;
  }
  for (const [release, overrides, allowsNativeDiffs] of [
    ['38.0.1+39', {}, true],
    ['38.0.1+39', { MOCK_NATIVE_TREE: 'different' }, false],
    ['38.0.1+39', { MOCK_NATIVE_DIFF: '1' }, false],
    ['38.0.1+39', { MOCK_XCODE_BUILD: '17E202' }, false],
    ['38.0.1+40', {}, false],
  ]) {
    const patch = run('true', 'patch', release, 'auto', { PATCH_TRACK: 'staging', ...overrides });
    assert.equal(patch.status, 0, patch.stderr || patch.stdout);
    const args = fs.readFileSync(argsFile, 'utf8').trim().split(/\r?\n/);
    assert.equal(args.includes('--allow-native-diffs'), allowsNativeDiffs);
    assert(!args.includes('--allow-asset-diffs'));
    checks++;
  }
  const legacyPatch = run('true', 'patch', '38.0.0+38');
  assert.equal(legacyPatch.status, 1);
  assert(legacyPatch.stderr.includes('incompatible with current native code'));
  assert(!fs.existsSync(argsFile));
  checks++;
  console.log(`${checks} checks passed: input normalization, validation and patch flags.`);
} finally {
  // Only remove the unique fixture created by this test under the OS temp dir.
  assert.equal(path.dirname(fixture), path.resolve(os.tmpdir()));
  assert(path.basename(fixture).startsWith('verdict-shorebird-test-'));
  fs.rmSync(fixture, { recursive: true, force: true });
}
