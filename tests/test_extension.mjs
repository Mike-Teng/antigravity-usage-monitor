import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { execFileSync } from 'node:child_process';

const rootDir = path.resolve(import.meta.dirname, '..');

function loadPureFunctions(filePath) {
    let src = fs.readFileSync(filePath, 'utf8');
    // Strip GNOME Shell imports/exports and Indicator class so we can unit-test the pure parser logic
    src = src.replace(/^import .*$/gm, '');
    src = src.replace(/^const .* = imports\..*;$/gm, '');
    const cutIdx = src.indexOf('const AntigravityUsageIndicator');
    assert.ok(cutIdx > 0, `Could not find AntigravityUsageIndicator in ${filePath}`);
    const pureSrc = src.slice(0, cutIdx) + `
        this.__exports = {
            clamp01,
            severityForRemaining,
            normalizeBucketLabel,
            extractRemainingFraction,
            formatCountdown,
            parseUsagePayload,
            filterGroups,
        };
    `;
    const ctx = vm.createContext({ Date, Math, Number, String, Array, Object, JSON, Boolean });
    vm.runInContext(pureSrc, ctx);
    return ctx.__exports;
}

// 1. Validate metadata.json for both GNOME 42-44 and GNOME 45-48
const meta42 = JSON.parse(fs.readFileSync(path.join(rootDir, 'extension/gnome-42/metadata.json'), 'utf8'));
const meta45 = JSON.parse(fs.readFileSync(path.join(rootDir, 'extension/gnome-45/metadata.json'), 'utf8'));

assert.equal(meta42.uuid, 'antigravity-usage@mike.dev');
assert.equal(meta45.uuid, 'antigravity-usage@mike.dev');
assert.deepEqual(meta42['shell-version'], ['42', '43', '44']);
assert.deepEqual(meta45['shell-version'], ['45', '46', '47', '48']);

// 2. Syntax check gnome-42 (legacy script) and gnome-45 (ESM module)
const ext42Path = path.join(rootDir, 'extension/gnome-42/extension.js');
const ext45Path = path.join(rootDir, 'extension/gnome-45/extension.js');

execFileSync(process.execPath, ['--check', ext42Path]);
const ext45Src = fs.readFileSync(ext45Path, 'utf8');
assert.ok(!ext45Src.includes('imports.gi'), 'gnome-45 extension must not use legacy imports.gi');
assert.ok(ext45Src.includes('export default class AntigravityUsageExtension extends Extension'));
// Verify ESM parses cleanly using Node's --input-type=module --check
execFileSync(process.execPath, ['--input-type=module', '--check'], { input: ext45Src });

// 3. Verify parser, sorting, filtering, severity, and countdown logic in BOTH variants
for (const [label, filePath] of [['gnome-42', ext42Path], ['gnome-45', ext45Path]]) {
    const fn = loadPureFunctions(filePath);

    // Standard payload
    const nowMs = Date.parse('2026-12-15T13:00:00Z');
    const stdSnap = fn.parseUsagePayload({
        command: {
            name: 'usage',
            status: 'SUCCESS',
            data: {
                groups: [{
                    id: 'gemini',
                    name: 'Gemini Models (Flash & Pro)',
                    buckets: [
                        { id: '7d', limit_type: 'rolling_7d', remaining_fraction: 0.921, reset_time: '2026-12-18T17:00:00Z' },
                        { id: '5h', limit_type: 'rolling_5h', remaining_fraction: 0.854, reset_time: '2026-12-15T15:15:00Z' },
                    ],
                }],
            },
        },
    });
    assert.equal(stdSnap.ok, true, `${label}: standard payload ok`);
    assert.deepEqual(Array.from(stdSnap.groups[0].buckets, b => b.label), ['5h', 'Weekly']);
    assert.equal(fn.formatCountdown(stdSnap.groups[0].buckets[0].resetTime, nowMs), '2h15m');
    assert.equal(fn.formatCountdown(stdSnap.groups[0].buckets[1].resetTime, nowMs), '3d4h');

    // Live v1.5.31 payload & Gemini-only filtering
    const liveSnap = fn.parseUsagePayload({
        status: 'SUCCESS',
        command: {
            name: 'usage',
            data: {
                groups: [
                    {
                        name: 'Gemini Models',
                        buckets: [
                            { id: 'gemini-weekly', name: 'Weekly Limit Remaining', window: 'weekly', remaining_fraction: 0.881, reset_time: '2026-12-21T06:47:34Z' },
                            { id: 'gemini-5h', name: 'Five Hour Limit Remaining', window: '5h', remaining_fraction: 0.982, reset_time: '2026-12-16T06:25:09Z' },
                        ],
                    },
                    {
                        name: 'Claude and GPT models',
                        buckets: [
                            { id: '3p-weekly', name: 'Weekly Limit Remaining', window: 'weekly', remaining_fraction: 1 },
                        ],
                    },
                ],
            },
        },
    });
    assert.equal(liveSnap.ok, true, `${label}: live payload ok`);
    const geminiOnly = fn.filterGroups(liveSnap.groups, true);
    assert.equal(geminiOnly.length, 1);
    assert.deepEqual(Array.from(geminiOnly[0].buckets, b => b.label), ['5h', 'Weekly']);
    assert.equal(fn.filterGroups(liveSnap.groups, false).length, 2);

    // Error handling
    const errSnap = fn.parseUsagePayload({ command: { name: 'usage', status: 'ERROR', error: 'Not authenticated' } });
    assert.equal(errSnap.ok, false);
    assert.equal(errSnap.error, 'Not authenticated');

    // Severity thresholds
    assert.equal(fn.severityForRemaining(0.50), 'ok');
    assert.equal(fn.severityForRemaining(0.30), 'warn');
    assert.equal(fn.severityForRemaining(0.10), 'crit');

    // Countdown edge cases
    assert.equal(fn.formatCountdown('2026-12-15T12:59:55Z', nowMs), 'Soon');
    assert.equal(fn.formatCountdown('2026-12-15T13:12:00Z', nowMs), '12m');
    assert.equal(fn.formatCountdown(null, nowMs), '--');

    console.log(`PASS: ${label}`);
}

console.log('All GNOME extension tests passed!');
