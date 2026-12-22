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
            formatWindowLabel,
            formatTokenCount,
            formatBurnRate,
            extractModelFromUserInput,
            extractConversationTitle,
            parseTranscriptLines,
            aggregateTranscripts,
            formatTaskBadgeText,
            isTranscriptRunning,
            extractFirstTitleFromLines,
            extractLatestTitleFromLines,
            extractLatestModelFromLines,
            extractRunningSessionFromSlices,
            extractRunningSessionInfo,
            parseShellMajorVersion: typeof parseShellMajorVersion === 'function' ? parseShellMajorVersion : undefined,
            buildVerticalBoxProps: typeof buildVerticalBoxProps === 'function' ? buildVerticalBoxProps : undefined,
        };
    `;
    const ctx = vm.createContext({ Date, Math, Number, String, Array, Object, JSON, Boolean, RegExp, Map, Set });
    vm.runInContext(pureSrc, ctx);
    return ctx.__exports;
}

// 1. Validate metadata.json for both GNOME 42-44 and GNOME 45-50
const meta42 = JSON.parse(fs.readFileSync(path.join(rootDir, 'extension/gnome-42/metadata.json'), 'utf8'));
const meta45 = JSON.parse(fs.readFileSync(path.join(rootDir, 'extension/gnome-45/metadata.json'), 'utf8'));

assert.equal(meta42.uuid, 'antigravity-usage@mike.dev');
assert.equal(meta45.uuid, 'antigravity-usage@mike.dev');
assert.deepEqual(meta42['shell-version'], ['42', '43', '44']);
assert.deepEqual(meta45['shell-version'], ['45', '46', '47', '48', '49', '50']);

// 2. Syntax check gnome-42 (legacy script) and gnome-45 (ESM module)
const ext42Path = path.join(rootDir, 'extension/gnome-42/extension.js');
const ext45Path = path.join(rootDir, 'extension/gnome-45/extension.js');

execFileSync(process.execPath, ['--check', ext42Path]);
const ext45Src = fs.readFileSync(ext45Path, 'utf8');
assert.ok(!ext45Src.includes('imports.gi'), 'gnome-45 extension must not use legacy imports.gi');
assert.ok(!ext45Src.includes('affectsInputRegion'), 'gnome-45 extension must not pass removed affectsInputRegion option');
assert.ok(!ext45Src.includes('trackFullscreen'), 'gnome-45 extension must not pass trackFullscreen to addChrome (forces popup visible on login/overview)');
assert.ok(!fs.readFileSync(ext42Path, 'utf8').includes('trackFullscreen'), 'gnome-42 extension must not pass trackFullscreen to addChrome');
assert.ok(!ext45Src.includes('vertical: true,\n            style_class'), 'gnome-45 extension must use createVerticalBoxLayout helper for vertical St.BoxLayout');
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

    // Local transcript token analytics & burn rate
    assert.equal(fn.formatWindowLabel(5), '5h');
    assert.equal(fn.formatWindowLabel(168), '7d');
    assert.equal(fn.formatTokenCount(0), '0');
    assert.equal(fn.formatTokenCount(-50), '0');
    assert.equal(fn.formatTokenCount(999), '999');
    assert.equal(fn.formatTokenCount(1500), '1.5K');
    assert.equal(fn.formatTokenCount(2000), '2K');
    assert.equal(fn.formatTokenCount(2500000), '2.5M');
    assert.equal(fn.formatBurnRate(500000, 5), '100K/h');

    assert.equal(
        fn.extractModelFromUserInput('<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from Gemini 3 Flash to Gemini 3.1 Pro (High). No need to comment on this change.\n</USER_SETTINGS_CHANGE>'),
        'Gemini 3.1 Pro (High)',
        `${label}: extracts model selection with dots, parens, and trailing sentence`
    );
    assert.equal(fn.extractModelFromUserInput('Hello world'), null, `${label}: ignores non-setting message`);

    assert.equal(
        fn.extractConversationTitle('@[conversation:"Old Thread"]\n/swarm   Fix   burn   rate   calculation\nsecond line', 'abcdef123456'),
        'Fix burn rate calculation',
        `${label}: extracts and cleans USER_INPUT title`
    );
    assert.equal(
        fn.extractConversationTitle('<USER_REQUEST>\n@[conversation:"Topic"] Refactor the entire authentication middleware and token cache\n</USER_REQUEST>', 'abcdef123456'),
        'Refactor the entire authentic…',
        `${label}: truncates long conversation titles`
    );
    assert.equal(fn.extractConversationTitle('', 'abcdef123456'), 'abcdef12', `${label}: falls back to short conversationId`);

    const statsNowMs = Date.parse('2026-12-17T12:00:00Z');
    const cutoff5hMs = statsNowMs - (5 * 3600 * 1000);
    const cutoff1hMs = statsNowMs - (1 * 3600 * 1000);

    const conv1Lines = [
        JSON.stringify({
            type: 'USER_INPUT',
            text: '<USER_REQUEST>\nBuild analytics dashboard\n</USER_REQUEST>\n<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from Default to Gemini 3.1 Pro.\n</USER_SETTINGS_CHANGE>',
        }),
        'not-valid-json-line',
        // Outside 5h window (6h ago) -> excluded from 5h, title still preserved!
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: '2026-12-17T06:00:00Z',
            input_tokens: 90000,
            cache_read_tokens: 0,
            output_tokens: 10000,
        }),
        // Inside 5h window (3h ago), outside 1h window
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: '2026-12-17T09:00:00Z',
            input_tokens: 20000,
            cache_read_tokens: 50000,
            output_tokens: 5000,
        }),
        // Model switched mid-conversation
        JSON.stringify({
            type: 'USER_INPUT',
            text: '<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from Gemini 3.1 Pro to Claude Sonnet 4.5.\n</USER_SETTINGS_CHANGE>',
        }),
        // Inside 1h window (30m ago)
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: '2026-12-17T11:30:00Z',
            input_tokens: 10000,
            cache_read_tokens: 10000,
            output_tokens: 5000,
        }),
    ];

    const conv2Lines = [
        JSON.stringify({
            type: 'USER_INPUT',
            content: '<USER_REQUEST>\n/swarm Heavy CI debugging session\n</USER_REQUEST>',
            model: 'Gemini 3.1 Pro',
        }),
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: '2026-12-17T11:45:00Z',
            input_tokens: 50000,
            cache_read_tokens: 100000,
            output_tokens: 25000,
        }),
    ];

    const conv1Parsed5h = fn.parseTranscriptLines(conv1Lines, 'conv-11112222', cutoff5hMs, statsNowMs);
    assert.equal(conv1Parsed5h.title, 'Build analytics dashboard');
    assert.equal(conv1Parsed5h.turns, 2);
    assert.equal(conv1Parsed5h.totalTokens, 100000);
    assert.equal(conv1Parsed5h.primaryModel, 'Gemini 3.1 Pro');

    const conv2Parsed5h = fn.parseTranscriptLines(conv2Lines, 'conv-33334444', cutoff5hMs, statsNowMs);
    assert.equal(conv2Parsed5h.title, 'Heavy CI debugging session');
    assert.equal(conv2Parsed5h.totalTokens, 175000);

    const agg5h = fn.aggregateTranscripts([conv1Parsed5h, conv2Parsed5h], 5);
    assert.equal(agg5h.totalTokens, 275000);
    assert.equal(agg5h.totalTurns, 3);
    assert.equal(agg5h.burnRatePerHour, 55000);
    assert.equal(agg5h.models.length, 2);
    assert.equal(agg5h.models[0].model, 'Gemini 3.1 Pro');
    assert.equal(agg5h.models[0].totalTokens, 250000);
    assert.equal(agg5h.models[0].burnRatePerHour, 50000);
    assert.equal(agg5h.models[1].model, 'Claude Sonnet 4.5');
    assert.equal(agg5h.models[1].totalTokens, 25000);
    assert.equal(agg5h.topConversations.length, 2);
    assert.equal(agg5h.topConversations[0].conversationId, 'conv-33334444');
    assert.equal(agg5h.topConversations[0].title, 'Heavy CI debugging session');

    // Verify 1h window excludes the 3h-ago turn
    const conv1Parsed1h = fn.parseTranscriptLines(conv1Lines, 'conv-11112222', cutoff1hMs, statsNowMs);
    assert.equal(conv1Parsed1h.turns, 1);
    assert.equal(conv1Parsed1h.totalTokens, 25000);
    assert.equal(conv1Parsed1h.primaryModel, 'Claude Sonnet 4.5');

    // Running session / task badge detection
    assert.equal(fn.formatTaskBadgeText(0), '');
    assert.equal(fn.formatTaskBadgeText(-2), '');
    assert.equal(fn.formatTaskBadgeText(1), '1');
    assert.equal(fn.formatTaskBadgeText(9), '9');
    assert.equal(fn.formatTaskBadgeText(10), '9+');
    assert.equal(fn.formatTaskBadgeText(42), '9+');

    const recentTs = '2026-12-17T11:58:00Z';
    const recentMtimeMs = Date.parse('2026-12-17T11:59:00Z');
    const staleMtimeMs = Date.parse('2026-12-17T11:40:00Z');

    assert.equal(
        fn.isTranscriptRunning([
            JSON.stringify({ type: 'USER_INPUT', created_at: recentTs, content: '<USER_REQUEST>Run build</USER_REQUEST>' }),
        ], recentMtimeMs, statsNowMs),
        true,
        `${label}: recent USER_INPUT is running`
    );
    assert.equal(
        fn.isTranscriptRunning([
            JSON.stringify({ type: 'PLANNER_RESPONSE', created_at: recentTs, tool_calls: [{ name: 'run_command' }] }),
        ], recentMtimeMs, statsNowMs),
        true,
        `${label}: recent tool_calls is running`
    );
    assert.equal(
        fn.isTranscriptRunning([
            JSON.stringify({ type: 'GENERIC', created_at: recentTs, content: 'Command exited with code 0' }),
        ], recentMtimeMs, statsNowMs),
        true,
        `${label}: recent GENERIC result is running`
    );
    assert.equal(
        fn.isTranscriptRunning([
            JSON.stringify({ type: 'PLANNER_RESPONSE', created_at: recentTs, content: 'All done!' }),
        ], recentMtimeMs, statsNowMs),
        false,
        `${label}: final text PLANNER_RESPONSE is idle`
    );
    assert.equal(
        fn.isTranscriptRunning([
            JSON.stringify({ type: 'PLANNER_RESPONSE', created_at: recentTs, tool_calls: [{ name: 'ask_question' }] }),
        ], recentMtimeMs, statsNowMs),
        false,
        `${label}: ask_question is waiting (idle)`
    );
    assert.equal(
        fn.isTranscriptRunning([
            JSON.stringify({ type: 'PLANNER_RESPONSE', created_at: recentTs, tool_calls: [{ name: 'swarm_wait' }] }),
        ], recentMtimeMs, statsNowMs),
        false,
        `${label}: swarm_wait is waiting (idle)`
    );
    assert.equal(
        fn.isTranscriptRunning([
            JSON.stringify({ type: 'SYSTEM_MESSAGE', created_at: recentTs, content: '[Notice] All your subagents and background tasks have been stopped due to server restart.' }),
        ], recentMtimeMs, statsNowMs),
        false,
        `${label}: server restart stopped message is idle`
    );
    assert.equal(
        fn.isTranscriptRunning([
            JSON.stringify({ type: 'PLANNER_RESPONSE', created_at: recentTs, tool_calls: [{ name: 'run_command' }] }),
        ], staleMtimeMs, statsNowMs),
        false,
        `${label}: stale mtime > 10m is idle`
    );

    const activeInfo = fn.extractRunningSessionInfo([
        JSON.stringify({
            type: 'USER_INPUT',
            created_at: '2026-12-17T11:55:00Z',
            content: '<USER_REQUEST>\nFix CI tests\n</USER_REQUEST>\n<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from Default to Gemini 4 Neon (High).\n</USER_SETTINGS_CHANGE>',
        }),
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: recentTs,
            model: 'gemini-4-neon-high',
            tool_calls: [{ name: 'run_command' }],
        }),
    ], 'deadbeef1234', recentMtimeMs, statsNowMs);
    assert.ok(activeInfo, `${label}: extractRunningSessionInfo returns object for active session`);
    assert.equal(activeInfo.conversationId, 'deadbeef1234');
    assert.equal(activeInfo.title, 'Fix CI tests');
    assert.equal(activeInfo.model, 'gemini-4-neon-high');
    assert.equal(activeInfo.lastActivityMs, recentMtimeMs);

    assert.equal(
        fn.extractRunningSessionInfo([
            JSON.stringify({ type: 'PLANNER_RESPONSE', created_at: recentTs, content: 'Done' }),
        ], 'deadbeef1234', recentMtimeMs, statsNowMs),
        null,
        `${label}: extractRunningSessionInfo returns null for idle session`
    );

    // Head+Tail slice optimization & cachedTitle reuse
    const headOnlyLines = [
        JSON.stringify({
            type: 'USER_INPUT',
            created_at: '2026-12-17T11:00:00Z',
            content: '<USER_REQUEST>\nLong session title from head\n</USER_REQUEST>\n<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from None to Gemini 4 Neon (Medium).\n</USER_SETTINGS_CHANGE>',
        }),
    ];
    const tailOnlyLines = [
        'corrupted-partial-json-fragment-from-seek',
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: '2026-12-17T11:57:00Z',
            model: 'gemini-4-hydrogen-high',
            content: 'working...',
        }),
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: recentTs,
            tool_calls: [{ name: 'run_command' }],
        }),
    ];

    assert.equal(fn.extractFirstTitleFromLines(headOnlyLines, 'slice12345'), 'Long session title from head');
    assert.equal(fn.extractLatestModelFromLines(tailOnlyLines), 'gemini-4-hydrogen-high');

    const slicedRes = fn.extractRunningSessionFromSlices(
        tailOnlyLines,
        headOnlyLines,
        'slice12345',
        recentMtimeMs,
        statsNowMs,
        10 * 60 * 1000,
        null
    );
    assert.equal(slicedRes.isRunning, true, `${label}: sliced active session detected`);
    assert.equal(slicedRes.title, 'Long session title from head');
    assert.equal(slicedRes.model, 'gemini-4-hydrogen-high');

    // Reusing cachedTitle skips needing headLines
    const cachedTitleRes = fn.extractRunningSessionFromSlices(
        tailOnlyLines,
        [],
        'slice12345',
        recentMtimeMs,
        statsNowMs,
        10 * 60 * 1000,
        'Cached Sticky Title'
    );
    assert.equal(cachedTitleRes.isRunning, true);
    assert.equal(cachedTitleRes.title, 'Cached Sticky Title');
    assert.equal(cachedTitleRes.model, 'gemini-4-hydrogen-high');

    // Latest USER_INPUT in tail overrides older cachedTitle (shows current turn task)
    const multiTurnTailLines = [
        JSON.stringify({
            type: 'USER_INPUT',
            created_at: '2026-12-17T11:50:00Z',
            content: '<USER_REQUEST>\nOlder topic\n</USER_REQUEST>',
        }),
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: '2026-12-17T11:52:00Z',
            content: 'Done with older topic',
        }),
        JSON.stringify({
            type: 'USER_INPUT',
            created_at: '2026-12-17T11:57:00Z',
            content: '<USER_REQUEST>\nCurrent turn task\n</USER_REQUEST>',
        }),
        JSON.stringify({
            type: 'PLANNER_RESPONSE',
            created_at: recentTs,
            model: 'gemini-4-neon-medium',
            tool_calls: [{ name: 'run_command' }],
        }),
    ];
    assert.equal(fn.extractLatestTitleFromLines(multiTurnTailLines, 'slice12345'), 'Current turn task');
    const latestTurnRes = fn.extractRunningSessionFromSlices(
        multiTurnTailLines,
        headOnlyLines,
        'slice12345',
        recentMtimeMs,
        statsNowMs,
        10 * 60 * 1000,
        'Older topic'
    );
    assert.equal(latestTurnRes.isRunning, true);
    assert.equal(latestTurnRes.title, 'Current turn task', `${label}: latest USER_INPUT overrides cachedTitle`);
    assert.equal(latestTurnRes.model, 'gemini-4-neon-medium');

    // GNOME 45-47 vs 48-50 St.BoxLayout compatibility helper (gnome-45 variant)
    if (label === 'gnome-45') {
        assert.equal(fn.parseShellMajorVersion('45.2'), 45);
        assert.equal(fn.parseShellMajorVersion('48.0'), 48);
        assert.equal(fn.parseShellMajorVersion('50.1'), 50);
        assert.equal(fn.parseShellMajorVersion(''), 0);

        const props47 = fn.buildVerticalBoxProps({ style_class: 'agy-card', x_expand: true }, 47, 'VERTICAL');
        assert.equal(props47.vertical, true, 'GNOME 45-47 uses vertical: true');
        assert.equal('orientation' in props47, false, 'GNOME 45-47 omits orientation');
        assert.equal(props47.style_class, 'agy-card');

        const props48 = fn.buildVerticalBoxProps({ style_class: 'agy-card', x_expand: true }, 48, 'VERTICAL');
        assert.equal(props48.orientation, 'VERTICAL', 'GNOME 48+ uses orientation');
        assert.equal('vertical' in props48, false, 'GNOME 48+ omits deprecated vertical');
        assert.equal(props48.style_class, 'agy-card');

        const props50 = fn.buildVerticalBoxProps({ style_class: 'agy-groups-box' }, 50, 'VERTICAL');
        assert.equal(props50.orientation, 'VERTICAL', 'GNOME 50 uses orientation');
        assert.equal('vertical' in props50, false, 'GNOME 50 omits deprecated vertical');
    }

    console.log(`PASS: ${label}`);
}

console.log('All GNOME extension tests passed!');
