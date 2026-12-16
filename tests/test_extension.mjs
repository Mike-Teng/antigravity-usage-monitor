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
            isNewerVersion,
            evaluateQuotaAlerts,
        };
    `;
    const ctx = vm.createContext({ Date, Math, Number, String, Array, Object, JSON, Boolean, RegExp });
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
                    description: '  Models within this group: Gemini 4 Neon, Gemini 4 Carbon  ',
                    buckets: [
                        { id: '7d', limit_type: 'rolling_7d', remaining_fraction: 0.921, reset_time: '2026-12-18T17:00:00Z' },
                        { id: '5h', limit_type: 'rolling_5h', remaining_fraction: 0.854, reset_time: '2026-12-15T15:15:00Z' },
                    ],
                }],
            },
        },
    });
    assert.equal(stdSnap.ok, true, `${label}: standard payload ok`);
    assert.equal(
        stdSnap.groups[0].description,
        'Models within this group: Gemini 4 Neon, Gemini 4 Carbon',
        `${label}: trimmed group description parsed`
    );
    assert.deepEqual(Array.from(stdSnap.groups[0].buckets, b => b.label), ['5h', 'Weekly']);
    assert.equal(fn.formatCountdown(stdSnap.groups[0].buckets[0].resetTime, nowMs), '2h15m');
    assert.equal(fn.formatCountdown(stdSnap.groups[0].buckets[1].resetTime, nowMs), '3d4h');

    // Live v1.5.31 payload & Gemini-only filtering (including blank/missing description -> null)
    const liveSnap = fn.parseUsagePayload({
        status: 'SUCCESS',
        command: {
            name: 'usage',
            data: {
                groups: [
                    {
                        name: 'Gemini Models',
                        description: '   ',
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
    assert.equal(liveSnap.groups[0].description, null, `${label}: whitespace-only description becomes null`);
    assert.equal(liveSnap.groups[1].description, null, `${label}: missing description becomes null`);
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

    // Semver comparison (isNewerVersion)
    assert.equal(fn.isNewerVersion('v2.2.0', '2.1.0'), true, `${label}: v-prefix newer minor`);
    assert.equal(fn.isNewerVersion('2.10.0', '2.2.0'), true, `${label}: numeric 10 > 2`);
    assert.equal(fn.isNewerVersion('2.2', '2.1.0'), true, `${label}: shorter newer version`);
    assert.equal(fn.isNewerVersion('2.1.1', '2.1'), true, `${label}: longer newer patch`);
    assert.equal(fn.isNewerVersion('2.1.0', '2.1'), false, `${label}: equal with trailing zero`);
    assert.equal(fn.isNewerVersion('v2.1.0', '2.1.0'), false, `${label}: equal versions`);
    assert.equal(fn.isNewerVersion('2.0.9', '2.1.0'), false, `${label}: older version`);
    assert.equal(fn.isNewerVersion('2.2.0-beta.1', '2.1.0'), false, `${label}: prerelease ignored`);
    assert.equal(fn.isNewerVersion('', '2.1.0'), false, `${label}: empty latest`);
    assert.equal(fn.isNewerVersion(null, '2.1.0'), false, `${label}: null latest`);
    assert.equal(fn.isNewerVersion('not-a-ver', '2.1.0'), false, `${label}: malformed latest`);

    // Low-quota & recovery notifications (evaluateQuotaAlerts)
    const makeGroups = (rem5h, remWeekly = 1.0) => [{
        id: 'gemini',
        name: 'Gemini Models',
        buckets: [
            { id: 'gemini-5h', label: '5h', remainingFraction: rem5h, resetTime: null },
            { id: 'gemini-weekly', label: 'Weekly', remainingFraction: remWeekly, resetTime: null },
        ],
    }];

    const alertState = { lowNotified: {} };
    // Healthy initial state emits nothing (no spurious recovery)
    assert.equal(fn.evaluateQuotaAlerts(makeGroups(0.99, 1.0), alertState).length, 0, `${label}: healthy emits no alerts`);

    // Crossing <= 0.20 emits low alert ONCE
    const lowAlerts1 = fn.evaluateQuotaAlerts(makeGroups(0.20, 0.80), alertState);
    assert.equal(lowAlerts1.length, 1, `${label}: low threshold emits 1 alert`);
    assert.equal(lowAlerts1[0].type, 'low');
    assert.equal(lowAlerts1[0].key, 'gemini:gemini-5h');
    assert.equal(alertState.lowNotified['gemini:gemini-5h'], true);

    // Subsequent poll still <= 0.20 does NOT spam duplicate alerts
    assert.equal(fn.evaluateQuotaAlerts(makeGroups(0.12, 0.80), alertState).length, 0, `${label}: dedup low alert`);

    // Hysteresis zone (0.20 < rem <= 0.30) does NOT re-arm
    assert.equal(fn.evaluateQuotaAlerts(makeGroups(0.28, 0.80), alertState).length, 0, `${label}: hysteresis no re-arm`);
    assert.equal(fn.evaluateQuotaAlerts(makeGroups(0.15, 0.80), alertState).length, 0, `${label}: still suppressed after hysteresis`);

    // Rising > 0.30 re-arms without firing recovery yet (below 0.95)
    assert.equal(fn.evaluateQuotaAlerts(makeGroups(0.50, 0.80), alertState).length, 0, `${label}: re-arm above 0.30`);
    assert.equal(alertState.lowNotified['gemini:gemini-5h'], undefined, `${label}: lowNotified cleared after re-arm`);

    // Dropping again after re-arm emits a new low alert
    const lowAlerts2 = fn.evaluateQuotaAlerts(makeGroups(0.10, 0.80), alertState);
    assert.equal(lowAlerts2.length, 1, `${label}: re-armed low alert fires again`);
    assert.equal(lowAlerts2[0].type, 'low');

    // Recovery jump to >= 0.95 emits recovery ONCE
    const recAlerts = fn.evaluateQuotaAlerts(makeGroups(0.95, 0.80), alertState);
    assert.equal(recAlerts.length, 1, `${label}: recovery emits 1 alert`);
    assert.equal(recAlerts[0].type, 'recovered');
    assert.equal(recAlerts[0].key, 'gemini:gemini-5h');

    // Subsequent poll at 1.00 does NOT emit duplicate recovery
    assert.equal(fn.evaluateQuotaAlerts(makeGroups(1.0, 0.80), alertState).length, 0, `${label}: dedup recovery alert`);

    console.log(`PASS: ${label}`);
}

console.log('All GNOME extension tests passed!');
