const test = require('node:test');
const assert = require('node:assert/strict');
const { execFileSync, spawnSync } = require('node:child_process');
const { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join } = require('node:path');

const checker = join(__dirname, 'check-release-notices.sh');
const files = ['LICENSE', 'THIRD_PARTY_NOTICES.md'];

function fixture(t, prefix) {
    const cwd = mkdtempSync(join(tmpdir(), 'mdreader-packaging.'));
    t.after(() => rmSync(cwd, { recursive: true, force: true }));
    mkdirSync(join(cwd, prefix), { recursive: true });
    const entries = files.map(name => join(prefix, name));
    files.forEach((name, i) => copyFileSync(join(__dirname, '..', name), join(cwd, entries[i])));
    return { cwd, entries };
}

for (const [platform, prefix] of Object.entries({
    android: 'assets', macos: 'MDreader.app/Contents/Resources', windows: '', linux: '', tui: '',
})) {
    test(`${platform} accepts both original notices at their distribution paths`, t => {
        const { cwd, entries } = fixture(t, prefix);
        const tar = platform === 'linux' || platform === 'tui';
        const archive = tar ? 'test.tar.gz' : 'test.zip';
        if (tar) execFileSync('tar', ['-czf', archive, ...entries], { cwd });
        else execFileSync('zip', ['-q', archive, ...entries], { cwd });
        execFileSync('bash', [checker, platform, archive], { cwd });
    });
}

test('rejects missing, misplaced or stale notices, including in later packages', t => {
    const { cwd, entries } = fixture(t, 'assets');
    execFileSync('zip', ['-q', 'valid.apk', ...entries], { cwd });
    execFileSync('zip', ['-q', 'missing.apk', entries[0]], { cwd });
    execFileSync('zip', ['-qj', 'misplaced.apk', ...entries], { cwd });
    writeFileSync(join(cwd, entries[0]), 'outdated');
    execFileSync('zip', ['-q', 'stale.apk', ...entries], { cwd });
    for (const archive of ['missing.apk', 'misplaced.apk', 'stale.apk']) {
        const result = spawnSync('bash', [checker, 'android', 'valid.apk', archive], { cwd });
        assert.equal(result.status, 1);
        assert.ok(result.stderr.toString().includes(archive));
    }
});
