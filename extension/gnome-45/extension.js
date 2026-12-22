/* Antigravity Usage Monitor — GNOME Shell Extension (GNOME 45-50 / Ubuntu 24.04+)
 * Displays 5h & Weekly remaining quotas in the top bar with a full-bleed dark
 * hover-to-expand card (non-modal so it never flickers or steals focus).
 */

import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Pango from 'gi://Pango';
import St from 'gi://St';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Config from 'resource:///org/gnome/shell/misc/config.js';
import * as BoxPointer from 'resource:///org/gnome/shell/ui/boxpointer.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';

const REFRESH_INTERVAL_SECONDS = 60;
const RUNNING_POLL_INTERVAL_SECONDS = 8;
const RUNNING_RECENCY_MS = 10 * 60 * 1000;
const RUNNING_HEAD_BYTES = 16 * 1024;
const RUNNING_TAIL_BYTES = 128 * 1024;
const WAITING_TOOL_NAMES = ['ask_question', 'swarm_wait'];
const _runningSessionCache = new Map();
const HOVER_POLL_INTERVAL_MS = 150;
const BAR_TRACK_WIDTH = 130;
const STATS_WINDOWS_HOURS = [1, 5, 24, 168];
const STATS_BAR_WIDTH = 288;
const UPDATE_CHECK_INTERVAL_MS = 24 * 60 * 60 * 1000;
const GITHUB_RELEASES_API_URL = 'https://api.github.com/repos/Mike-Teng/antigravity-usage-monitor/releases/latest';
const LOW_QUOTA_THRESHOLD = 0.20;
const REARM_QUOTA_THRESHOLD = 0.30;
const RECOVERY_QUOTA_THRESHOLD = 0.95;

function getConfigFile() {
    const dir = GLib.build_filenamev([
        GLib.get_home_dir(),
        '.config',
        'agy-usage-widget',
    ]);
    return {
        dir,
        path: GLib.build_filenamev([dir, 'config.json']),
    };
}

function loadConfig() {
    try {
        const {path} = getConfigFile();
        const file = Gio.File.new_for_path(path);
        const [ok, bytes] = file.load_contents(null);
        if (ok) {
            const text = new TextDecoder('utf-8').decode(bytes);
            const data = JSON.parse(text);
            if (data && typeof data === 'object') {
                return data;
            }
        }
    } catch (_e) {
        // Use defaults if missing or unreadable
    }
    return {};
}

function saveConfigPatch(patch) {
    try {
        const {dir, path} = getConfigFile();
        GLib.mkdir_with_parents(dir, 0o755);
        const data = loadConfig();
        Object.assign(data, patch);
        const out = `${JSON.stringify(data, null, 2)}\n`;
        GLib.file_set_contents(path, out);
    } catch (_e) {
        // Ignore write errors
    }
}

function findAgyBinary() {
    const inPath = GLib.find_program_in_path('agy');
    if (inPath) {
        return inPath;
    }
    const candidates = [
        GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'agy']),
        '/usr/local/bin/agy',
    ];
    for (const candidate of candidates) {
        if (GLib.file_test(candidate, GLib.FileTest.IS_EXECUTABLE)) {
            return candidate;
        }
    }
    return null;
}

function clamp01(value) {
    const n = Number(value);
    if (!Number.isFinite(n)) {
        return 0;
    }
    return Math.max(0, Math.min(1, n));
}

function severityForRemaining(remainingFraction) {
    const used = 1 - clamp01(remainingFraction);
    if (used >= 0.85) {
        return 'crit';
    }
    if (used >= 0.60) {
        return 'warn';
    }
    return 'ok';
}

function normalizeBucketLabel(bucketId, limitType) {
    const key = `${bucketId || ''} ${limitType || ''}`.toLowerCase();
    if (key.includes('5h') || key.includes('5_h') || key.includes('5-h') || key.includes('session')) {
        return {label: '5h', order: 0};
    }
    if (key.includes('7d') || key.includes('week')) {
        return {label: 'Weekly', order: 1};
    }
    if (key.includes('24h') || key.includes('1d') || key.includes('day') || key.includes('daily')) {
        return {label: 'Daily', order: 2};
    }
    return {label: bucketId || limitType || 'Quota', order: 9};
}

function extractRemainingFraction(raw) {
    if (raw.remaining_fraction !== undefined && raw.remaining_fraction !== null) {
        return clamp01(raw.remaining_fraction);
    }
    if (raw.remainingFraction !== undefined && raw.remainingFraction !== null) {
        return clamp01(raw.remainingFraction);
    }
    if (raw.remaining_percent !== undefined && raw.remaining_percent !== null) {
        return clamp01(Number(raw.remaining_percent) / 100);
    }
    if (raw.used_fraction !== undefined && raw.used_fraction !== null) {
        return clamp01(1 - Number(raw.used_fraction));
    }
    if (raw.used_percent !== undefined && raw.used_percent !== null) {
        return clamp01(1 - Number(raw.used_percent) / 100);
    }
    return null;
}

function formatCountdown(resetIso, nowMs = Date.now()) {
    if (!resetIso || typeof resetIso !== 'string') {
        return '--';
    }
    const targetMs = Date.parse(resetIso);
    if (!Number.isFinite(targetMs)) {
        return '--';
    }
    const deltaSec = Math.floor((targetMs - nowMs) / 1000);
    if (deltaSec <= 0) {
        return 'Soon';
    }
    const totalMins = Math.floor(deltaSec / 60);
    const totalHours = Math.floor(totalMins / 60);
    const mins = totalMins % 60;
    const days = Math.floor(totalHours / 24);
    const hours = totalHours % 24;

    if (days > 0) {
        return `${days}d${hours}h`;
    }
    if (hours > 0) {
        const padded = String(mins).padStart(2, '0');
        return `${hours}h${padded}m`;
    }
    return `${Math.max(1, mins)}m`;
}

function parseUsagePayload(payload) {
    if (!payload || typeof payload !== 'object') {
        return {
            ok: false,
            groups: [],
            error: 'Unexpected output format from agy',
            errorHint: 'Run `agy usage --json` in terminal to inspect',
        };
    }

    const topStatus = String(payload.status || '').toUpperCase();
    if (topStatus && topStatus !== 'SUCCESS') {
        return {
            ok: false,
            groups: [],
            error: String(payload.error || payload.message || `agy returned status: ${topStatus}`),
            errorHint: 'Run `agy login` in a terminal to sign in',
        };
    }

    let data = payload;
    if (payload.command && typeof payload.command === 'object') {
        const cmdStatus = String(payload.command.status || '').toUpperCase();
        if (cmdStatus && cmdStatus !== 'SUCCESS') {
            return {
                ok: false,
                groups: [],
                error: String(payload.command.error || payload.command.message || `agy returned status: ${cmdStatus}`),
                errorHint: 'Run `agy login` in a terminal to sign in',
            };
        }
        data = (payload.command.data && typeof payload.command.data === 'object')
            ? payload.command.data
            : {};
    } else if (payload.data && typeof payload.data === 'object') {
        data = payload.data;
    }

    if (!Array.isArray(data.groups)) {
        return {
            ok: false,
            groups: [],
            error: 'No usage groups found in output',
            errorHint: 'Verify `agy usage --json` (CLI >= 1.5.22)',
        };
    }

    const groups = [];
    for (const rawGroup of data.groups) {
        if (!rawGroup || typeof rawGroup !== 'object' || !Array.isArray(rawGroup.buckets)) {
            continue;
        }
        const id = String(rawGroup.id || rawGroup.name || 'default');
        const name = String(rawGroup.name || id);
        const description = (typeof rawGroup.description === 'string' && rawGroup.description.trim())
            ? rawGroup.description.trim()
            : null;

        const parsedBuckets = [];
        for (const rawBucket of rawGroup.buckets) {
            if (!rawBucket || typeof rawBucket !== 'object') {
                continue;
            }
            const rem = extractRemainingFraction(rawBucket);
            if (rem === null) {
                continue;
            }
            const bid = String(rawBucket.id || '');
            const ltype = String(
                rawBucket.window || rawBucket.limit_type || rawBucket.limitType || rawBucket.name || ''
            );
            const {label, order} = normalizeBucketLabel(bid, ltype);
            const resetTime = rawBucket.reset_time || rawBucket.resetTime || rawBucket.reset_at || null;
            parsedBuckets.push({
                order,
                bucket: {
                    id: bid || label.toLowerCase(),
                    label,
                    remainingFraction: rem,
                    resetTime,
                },
            });
        }

        parsedBuckets.sort((a, b) => a.order - b.order);
        if (parsedBuckets.length > 0) {
            groups.push({
                id,
                name,
                description,
                buckets: parsedBuckets.map(item => item.bucket),
            });
        }
    }

    if (groups.length === 0) {
        return {
            ok: false,
            groups: [],
            error: 'No quota data returned',
            errorHint: 'Quota lookup requires a signed-in Google account',
        };
    }

    return {ok: true, groups, error: null, errorHint: null};
}

function filterGroups(groups, onlyGemini) {
    if (!onlyGemini) {
        return groups;
    }
    return groups.filter(g =>
        g.id.toLowerCase().includes('gemini') || g.name.toLowerCase().includes('gemini')
    );
}

function parseVersionSegments(version) {
    if (typeof version !== 'string') {
        return null;
    }
    const cleaned = version.trim().replace(/^[vV]/, '');
    if (!cleaned || !/^\d+(\.\d+)*$/.test(cleaned)) {
        return null;
    }
    return cleaned.split('.').map(part => Number(part));
}

function isNewerVersion(latest, current) {
    const latestParts = parseVersionSegments(latest);
    const currentParts = parseVersionSegments(current);
    if (!latestParts || !currentParts) {
        return false;
    }
    const maxLen = Math.max(latestParts.length, currentParts.length);
    for (let i = 0; i < maxLen; i++) {
        const l = i < latestParts.length ? latestParts[i] : 0;
        const c = i < currentParts.length ? currentParts[i] : 0;
        if (l > c) {
            return true;
        }
        if (l < c) {
            return false;
        }
    }
    return false;
}

function evaluateQuotaAlerts(groups, alertState) {
    const alerts = [];
    if (!Array.isArray(groups) || !alertState || typeof alertState !== 'object') {
        return alerts;
    }
    if (!alertState.lowNotified || typeof alertState.lowNotified !== 'object') {
        alertState.lowNotified = {};
    }
    if (!alertState.awaitingRecovery || typeof alertState.awaitingRecovery !== 'object') {
        alertState.awaitingRecovery = {};
    }

    for (const group of groups) {
        if (!group || !Array.isArray(group.buckets)) {
            continue;
        }
        for (const bucket of group.buckets) {
            if (!bucket) {
                continue;
            }
            const key = `${group.id}:${bucket.id}`;
            const rem = clamp01(bucket.remainingFraction);
            const pct = Math.round(rem * 100);

            if (rem <= LOW_QUOTA_THRESHOLD) {
                if (!alertState.lowNotified[key]) {
                    alertState.lowNotified[key] = true;
                    alertState.awaitingRecovery[key] = true;
                    alerts.push({
                        type: 'low',
                        key,
                        groupName: group.name,
                        bucketLabel: bucket.label,
                        remainingFraction: rem,
                        message: `${group.name} · ${bucket.label} quota low (${pct}% remaining)`,
                    });
                }
            } else if (rem > REARM_QUOTA_THRESHOLD) {
                const wasLow = Boolean(alertState.lowNotified[key]);
                const wasAwaiting = Boolean(alertState.awaitingRecovery[key]);
                delete alertState.lowNotified[key];
                if (rem >= RECOVERY_QUOTA_THRESHOLD && (wasLow || wasAwaiting)) {
                    delete alertState.awaitingRecovery[key];
                    alerts.push({
                        type: 'recovered',
                        key,
                        groupName: group.name,
                        bucketLabel: bucket.label,
                        remainingFraction: rem,
                        message: `${group.name} · ${bucket.label} quota restored (${pct}% remaining)`,
                    });
                }
            }
        }
    }
    return alerts;
}

function isPointInsideActor(px, py, actor, padLeft = 0, padRight = 0, padTop = 0, padBottom = 0) {
    if (!actor || !actor.visible) {
        return false;
    }
    const [ax, ay] = actor.get_transformed_position();
    const [aw, ah] = actor.get_transformed_size();
    return (
        px >= ax - padLeft &&
        px <= ax + aw + padRight &&
        py >= ay - padTop &&
        py <= ay + ah + padBottom
    );
}

function formatWindowLabel(windowHours) {
    if (windowHours === 168) {
        return '7d';
    }
    return `${windowHours}h`;
}

function formatTokenCount(n) {
    if (!Number.isFinite(n) || n <= 0) {
        return '0';
    }
    if (n >= 1e9) {
        return `${(n / 1e9).toFixed(1).replace(/\.0$/, '')}B`;
    }
    if (n >= 1e6) {
        return `${(n / 1e6).toFixed(1).replace(/\.0$/, '')}M`;
    }
    if (n >= 1e3) {
        return `${(n / 1e3).toFixed(1).replace(/\.0$/, '')}K`;
    }
    return `${Math.round(n)}`;
}

function formatBurnRate(totalTokens, windowHours) {
    const hours = Number.isFinite(windowHours) && windowHours > 0 ? windowHours : 1;
    return `${formatTokenCount(totalTokens / hours)}/h`;
}

function extractModelFromUserInput(text) {
    if (typeof text !== 'string' || !text) {
        return null;
    }
    const m = text.match(/The user changed setting [`'"]?Model Selection[`'"]? from .+? to (.+?)(?:\.(?=\s|<|$)|(?=\n|$))/);
    if (!m || !m[1]) {
        return null;
    }
    const model = m[1].trim();
    return model.length > 0 ? model : null;
}

function extractConversationTitle(text, fallbackId) {
    const fallback = String(fallbackId || '').slice(0, 8) || 'unknown';
    if (typeof text !== 'string' || !text) {
        return fallback;
    }
    const reqMatch = text.match(/<USER_REQUEST>([\s\S]*?)<\/USER_REQUEST>/);
    let body = reqMatch ? reqMatch[1] : text;
    body = body.replace(/^\s*(?:@\[conversation:"[^"]*"\]\s*)+/i, '');
    body = body.replace(/^\s*\/swarm\b\s*/i, '');
    const lines = body.split(/\r?\n/);
    for (const rawLine of lines) {
        const cleaned = rawLine.replace(/\s+/g, ' ').trim();
        if (cleaned) {
            return cleaned.length > 30 ? `${cleaned.slice(0, 29)}…` : cleaned;
        }
    }
    return fallback;
}

function safeTokenInt(val) {
    const n = Number(val);
    return Number.isFinite(n) && n > 0 ? Math.round(n) : 0;
}

function parseTranscriptLines(lines, conversationId, cutoffMs, nowMs) {
    let currentModel = 'Default';
    let title = null;
    const byModel = {};
    let totalTokens = 0;
    let inputTokens = 0;
    let cacheReadTokens = 0;
    let outputTokens = 0;
    let turns = 0;
    let lastActivityMs = 0;
    const maxTs = (Number.isFinite(nowMs) ? nowMs : Date.now()) + 60000;

    if (Array.isArray(lines)) {
        for (const rawLine of lines) {
            if (typeof rawLine !== 'string') {
                continue;
            }
            const trimmed = rawLine.trim();
            if (!trimmed) {
                continue;
            }
            let entry;
            try {
                entry = JSON.parse(trimmed);
            } catch (_e) {
                continue;
            }
            if (!entry || typeof entry !== 'object') {
                continue;
            }

            if (entry.type === 'USER_INPUT') {
                const text = typeof entry.content === 'string'
                    ? entry.content
                    : (typeof entry.text === 'string' ? entry.text : '');
                if (!title && text) {
                    const candidate = extractConversationTitle(text, conversationId);
                    if (candidate && candidate !== String(conversationId || '').slice(0, 8)) {
                        title = candidate;
                    }
                }
                const switched = extractModelFromUserInput(text);
                if (switched) {
                    currentModel = switched;
                } else if (typeof entry.model === 'string' && entry.model.trim()) {
                    currentModel = entry.model.trim();
                }
                continue;
            }

            if (entry.type === 'PLANNER_RESPONSE') {
                const ts = typeof entry.created_at === 'string' ? Date.parse(entry.created_at) : NaN;
                if (!Number.isFinite(ts) || ts < cutoffMs || ts > maxTs) {
                    continue;
                }
                const modelName = (typeof entry.model === 'string' && entry.model.trim())
                    ? entry.model.trim()
                    : currentModel;
                const inp = safeTokenInt(entry.input_tokens);
                const cache = safeTokenInt(entry.cache_read_tokens);
                const out = safeTokenInt(entry.output_tokens);
                const total = inp + cache + out;

                if (!byModel[modelName]) {
                    byModel[modelName] = {
                        model: modelName,
                        inputTokens: 0,
                        cacheReadTokens: 0,
                        outputTokens: 0,
                        totalTokens: 0,
                        turns: 0,
                    };
                }
                byModel[modelName].inputTokens += inp;
                byModel[modelName].cacheReadTokens += cache;
                byModel[modelName].outputTokens += out;
                byModel[modelName].totalTokens += total;
                byModel[modelName].turns += 1;

                inputTokens += inp;
                cacheReadTokens += cache;
                outputTokens += out;
                totalTokens += total;
                turns += 1;
                if (ts > lastActivityMs) {
                    lastActivityMs = ts;
                }
            }
        }
    }

    let primaryModel = currentModel;
    let bestModelTokens = -1;
    for (const modelKey of Object.keys(byModel)) {
        const m = byModel[modelKey];
        if (m.totalTokens > bestModelTokens) {
            bestModelTokens = m.totalTokens;
            primaryModel = m.model;
        }
    }

    return {
        conversationId: String(conversationId || ''),
        title: title || String(conversationId || '').slice(0, 8) || 'unknown',
        totalTokens,
        inputTokens,
        cacheReadTokens,
        outputTokens,
        turns,
        primaryModel,
        lastActivityMs,
        byModel,
    };
}

function aggregateTranscripts(parsedConversations, windowHours) {
    const safeHours = Number.isFinite(windowHours) && windowHours > 0 ? windowHours : 5;
    let grandTotal = 0;
    let totalTurns = 0;
    const modelMap = {};
    const activeConvs = [];

    if (Array.isArray(parsedConversations)) {
        for (const conv of parsedConversations) {
            if (!conv || !conv.turns || conv.turns <= 0) {
                continue;
            }
            grandTotal += conv.totalTokens;
            totalTurns += conv.turns;
            activeConvs.push(conv);

            if (conv.byModel && typeof conv.byModel === 'object') {
                for (const modelKey of Object.keys(conv.byModel)) {
                    const src = conv.byModel[modelKey];
                    if (!modelMap[modelKey]) {
                        modelMap[modelKey] = {
                            model: src.model,
                            inputTokens: 0,
                            cacheReadTokens: 0,
                            outputTokens: 0,
                            totalTokens: 0,
                            turns: 0,
                        };
                    }
                    modelMap[modelKey].inputTokens += src.inputTokens;
                    modelMap[modelKey].cacheReadTokens += src.cacheReadTokens;
                    modelMap[modelKey].outputTokens += src.outputTokens;
                    modelMap[modelKey].totalTokens += src.totalTokens;
                    modelMap[modelKey].turns += src.turns;
                }
            }
        }
    }

    const denom = grandTotal > 0 ? grandTotal : 1;
    const models = Object.keys(modelMap)
        .map(k => {
            const m = modelMap[k];
            return {
                model: m.model,
                inputTokens: m.inputTokens,
                cacheReadTokens: m.cacheReadTokens,
                outputTokens: m.outputTokens,
                totalTokens: m.totalTokens,
                turns: m.turns,
                burnRatePerHour: m.totalTokens / safeHours,
                share: grandTotal > 0 ? m.totalTokens / denom : 0,
            };
        })
        .sort((a, b) => (b.totalTokens - a.totalTokens) || a.model.localeCompare(b.model));

    const topConversations = activeConvs
        .slice()
        .sort((a, b) => (b.totalTokens - a.totalTokens) || (b.lastActivityMs - a.lastActivityMs))
        .slice(0, 4)
        .map(c => ({
            conversationId: c.conversationId,
            title: c.title,
            primaryModel: c.primaryModel,
            totalTokens: c.totalTokens,
            turns: c.turns,
            share: grandTotal > 0 ? c.totalTokens / denom : 0,
        }));

    return {
        windowHours: safeHours,
        totalTokens: grandTotal,
        totalTurns,
        burnRatePerHour: grandTotal / safeHours,
        models,
        topConversations,
    };
}

function analyzeLocalTranscripts(windowHours, nowMs = Date.now(), brainDir = null) {
    const safeHours = STATS_WINDOWS_HOURS.includes(windowHours) ? windowHours : 5;
    const cutoffMs = nowMs - (safeHours * 3600 * 1000);
    const rootPath = brainDir || GLib.build_filenamev([
        GLib.get_home_dir(),
        '.gemini',
        'antigravity',
        'brain',
    ]);

    const parsed = [];
    try {
        const rootFile = Gio.File.new_for_path(rootPath);
        if (!rootFile.query_exists(null)) {
            return aggregateTranscripts([], safeHours);
        }
        const enumerator = rootFile.enumerate_children(
            'standard::name,standard::type',
            Gio.FileQueryInfoFlags.NONE,
            null
        );
        let info;
        while ((info = enumerator.next_file(null)) !== null) {
            if (info.get_file_type() !== Gio.FileType.DIRECTORY) {
                continue;
            }
            const convId = info.get_name();
            const transcriptPath = GLib.build_filenamev([
                rootPath,
                convId,
                '.system_generated',
                'logs',
                'transcript.jsonl',
            ]);
            try {
                const file = Gio.File.new_for_path(transcriptPath);
                if (!file.query_exists(null)) {
                    continue;
                }
                const stat = file.query_info('time::modified', Gio.FileQueryInfoFlags.NONE, null);
                const mtimeSec = stat.get_attribute_uint64('time::modified');
                if (mtimeSec > 0 && (mtimeSec * 1000) < cutoffMs) {
                    continue;
                }
                const [ok, bytes] = file.load_contents(null);
                if (!ok) {
                    continue;
                }
                const text = new TextDecoder('utf-8').decode(bytes);
                const lines = text.split('\n');
                const conv = parseTranscriptLines(lines, convId, cutoffMs, nowMs);
                if (conv.turns > 0) {
                    parsed.push(conv);
                }
            } catch (_e) {
                // Skip unreadable conversation transcript
            }
        }
        enumerator.close(null);
    } catch (_e) {
        return aggregateTranscripts([], safeHours);
    }

    return aggregateTranscripts(parsed, safeHours);
}

function formatTaskBadgeText(count) {
    if (!Number.isFinite(count) || count <= 0) {
        return '';
    }
    const n = Math.floor(count);
    return n > 9 ? '9+' : String(n);
}

function findLastTranscriptEntry(lines) {
    if (!Array.isArray(lines)) {
        return null;
    }
    for (let i = lines.length - 1; i >= 0; i--) {
        const raw = lines[i];
        if (typeof raw !== 'string') {
            continue;
        }
        const trimmed = raw.trim();
        if (!trimmed) {
            continue;
        }
        try {
            const entry = JSON.parse(trimmed);
            if (entry && typeof entry === 'object' && !Array.isArray(entry)) {
                return entry;
            }
        } catch (_e) {
            // Skip malformed trailing line (e.g. partial write)
        }
    }
    return null;
}

function isTranscriptRunning(lines, mtimeMs, nowMs, recencyMs = RUNNING_RECENCY_MS) {
    const safeNow = Number.isFinite(nowMs) ? nowMs : Date.now();
    const safeRecency = Number.isFinite(recencyMs) && recencyMs > 0 ? recencyMs : RUNNING_RECENCY_MS;
    if (Number.isFinite(mtimeMs) && (safeNow - mtimeMs) > safeRecency) {
        return false;
    }

    const lastEntry = findLastTranscriptEntry(lines);
    if (!lastEntry) {
        return false;
    }

    const entryTs = typeof lastEntry.created_at === 'string' ? Date.parse(lastEntry.created_at) : NaN;
    const effectiveMs = Math.max(
        Number.isFinite(entryTs) ? entryTs : 0,
        Number.isFinite(mtimeMs) ? mtimeMs : 0
    );
    if (effectiveMs <= 0 || (safeNow - effectiveMs) > safeRecency) {
        return false;
    }

    const status = typeof lastEntry.status === 'string' ? lastEntry.status.toUpperCase() : '';
    if (status === 'RUNNING' || status === 'IN_PROGRESS' || status === 'PENDING') {
        return true;
    }

    if (lastEntry.type === 'USER_INPUT' || lastEntry.type === 'GENERIC') {
        return true;
    }

    if (lastEntry.type === 'SYSTEM_MESSAGE') {
        const sysText = typeof lastEntry.content === 'string'
            ? lastEntry.content
            : (typeof lastEntry.text === 'string' ? lastEntry.text : '');
        return !sysText.toLowerCase().includes('have been stopped due to server restart');
    }

    if (lastEntry.type === 'PLANNER_RESPONSE') {
        if (Array.isArray(lastEntry.tool_calls) && lastEntry.tool_calls.length > 0) {
            const allWaiting = lastEntry.tool_calls.every(
                tc => tc && typeof tc.name === 'string' && WAITING_TOOL_NAMES.includes(tc.name)
            );
            return !allWaiting;
        }
        return false;
    }

    return false;
}

function extractFirstTitleFromLines(lines, conversationId) {
    if (!Array.isArray(lines)) {
        return null;
    }
    const fallbackPrefix = String(conversationId || '').slice(0, 8);
    for (const rawLine of lines) {
        if (typeof rawLine !== 'string') {
            continue;
        }
        const trimmed = rawLine.trim();
        if (!trimmed) {
            continue;
        }
        let entry;
        try {
            entry = JSON.parse(trimmed);
        } catch (_e) {
            continue;
        }
        if (!entry || typeof entry !== 'object' || Array.isArray(entry) || entry.type !== 'USER_INPUT') {
            continue;
        }
        const text = typeof entry.content === 'string'
            ? entry.content
            : (typeof entry.text === 'string' ? entry.text : '');
        if (text) {
            const candidate = extractConversationTitle(text, conversationId);
            if (candidate && candidate !== fallbackPrefix && candidate !== 'unknown') {
                return candidate;
            }
        }
    }
    return null;
}

function extractLatestModelFromLines(lines) {
    if (!Array.isArray(lines)) {
        return 'Default';
    }
    for (let i = lines.length - 1; i >= 0; i--) {
        const rawLine = lines[i];
        if (typeof rawLine !== 'string') {
            continue;
        }
        const trimmed = rawLine.trim();
        if (!trimmed) {
            continue;
        }
        let entry;
        try {
            entry = JSON.parse(trimmed);
        } catch (_e) {
            continue;
        }
        if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
            continue;
        }
        if (entry.type === 'PLANNER_RESPONSE') {
            if (typeof entry.model === 'string' && entry.model.trim()) {
                return entry.model.trim();
            }
        } else if (entry.type === 'USER_INPUT') {
            const text = typeof entry.content === 'string'
                ? entry.content
                : (typeof entry.text === 'string' ? entry.text : '');
            const switched = extractModelFromUserInput(text);
            if (switched) {
                return switched;
            }
            if (typeof entry.model === 'string' && entry.model.trim()) {
                return entry.model.trim();
            }
        }
    }
    return 'Default';
}

function extractLatestTitleFromLines(lines, conversationId) {
    if (!Array.isArray(lines)) {
        return null;
    }
    const fallbackPrefix = String(conversationId || '').slice(0, 8);
    for (let i = lines.length - 1; i >= 0; i--) {
        const rawLine = lines[i];
        if (typeof rawLine !== 'string') {
            continue;
        }
        const trimmed = rawLine.trim();
        if (!trimmed) {
            continue;
        }
        let entry;
        try {
            entry = JSON.parse(trimmed);
        } catch (_e) {
            continue;
        }
        if (!entry || typeof entry !== 'object' || Array.isArray(entry) || entry.type !== 'USER_INPUT') {
            continue;
        }
        const text = typeof entry.content === 'string'
            ? entry.content
            : (typeof entry.text === 'string' ? entry.text : '');
        if (text) {
            const candidate = extractConversationTitle(text, conversationId);
            if (candidate && candidate !== fallbackPrefix && candidate !== 'unknown') {
                return candidate;
            }
        }
    }
    return null;
}

function extractRunningSessionFromSlices(
    tailLines,
    headLines,
    conversationId,
    mtimeMs,
    nowMs,
    recencyMs = RUNNING_RECENCY_MS,
    cachedTitle = null
) {
    const resolvedTitle = extractLatestTitleFromLines(tailLines, conversationId)
        || cachedTitle
        || extractFirstTitleFromLines(headLines, conversationId);

    if (!isTranscriptRunning(tailLines, mtimeMs, nowMs, recencyMs)) {
        return {
            isRunning: false,
            title: resolvedTitle,
            model: null,
            lastActivityMs: Number.isFinite(mtimeMs) ? mtimeMs : 0,
        };
    }

    const fallbackPrefix = String(conversationId || '').slice(0, 8);
    let lastActivityMs = Number.isFinite(mtimeMs) ? mtimeMs : 0;
    const lastEntry = findLastTranscriptEntry(tailLines);
    if (lastEntry) {
        const ts = typeof lastEntry.created_at === 'string' ? Date.parse(lastEntry.created_at) : NaN;
        if (Number.isFinite(ts) && ts > lastActivityMs) {
            lastActivityMs = ts;
        }
    }

    let model = extractLatestModelFromLines(tailLines);
    if (model === 'Default' && headLines && headLines !== tailLines) {
        model = extractLatestModelFromLines(headLines);
    }

    return {
        isRunning: true,
        conversationId: String(conversationId || ''),
        title: resolvedTitle || fallbackPrefix || 'unknown',
        model,
        lastActivityMs,
    };
}

function extractRunningSessionInfo(lines, conversationId, mtimeMs, nowMs, recencyMs = RUNNING_RECENCY_MS) {
    const res = extractRunningSessionFromSlices(lines, lines, conversationId, mtimeMs, nowMs, recencyMs, null);
    if (!res.isRunning) {
        return null;
    }
    return {
        conversationId: res.conversationId,
        title: res.title,
        model: res.model,
        lastActivityMs: res.lastActivityMs,
    };
}

function readFileSliceUtf8(file, offset, length) {
    let stream = null;
    try {
        stream = file.read(null);
        if (offset > 0) {
            stream.seek(offset, GLib.SeekType.SET, null);
        }
        const gbytes = stream.read_bytes(length, null);
        const data = gbytes.get_data();
        if (!data || data.length === 0) {
            return '';
        }
        return new TextDecoder('utf-8').decode(data);
    } finally {
        if (stream) {
            try {
                stream.close(null);
            } catch (_e) {
                // Ignore stream close errors
            }
        }
    }
}

function detectRunningSessions(
    nowMs = Date.now(),
    brainDir = null,
    recencyMs = RUNNING_RECENCY_MS,
    cache = _runningSessionCache
) {
    const cutoffMs = nowMs - recencyMs;
    const rootPath = brainDir || GLib.build_filenamev([
        GLib.get_home_dir(),
        '.gemini',
        'antigravity',
        'brain',
    ]);

    const seenIds = new Set();
    const sessions = [];
    try {
        const rootFile = Gio.File.new_for_path(rootPath);
        if (!rootFile.query_exists(null)) {
            if (cache) {
                cache.clear();
            }
            return {count: 0, sessions: []};
        }
        const enumerator = rootFile.enumerate_children(
            'standard::name,standard::type',
            Gio.FileQueryInfoFlags.NONE,
            null
        );
        let info;
        while ((info = enumerator.next_file(null)) !== null) {
            if (info.get_file_type() !== Gio.FileType.DIRECTORY) {
                continue;
            }
            const convId = info.get_name();
            const transcriptPath = GLib.build_filenamev([
                rootPath,
                convId,
                '.system_generated',
                'logs',
                'transcript.jsonl',
            ]);
            try {
                const file = Gio.File.new_for_path(transcriptPath);
                if (!file.query_exists(null)) {
                    continue;
                }
                const stat = file.query_info('time::modified,standard::size', Gio.FileQueryInfoFlags.NONE, null);
                const mtimeMs = stat.get_attribute_uint64('time::modified') * 1000;
                if (mtimeMs > 0 && mtimeMs < cutoffMs) {
                    continue;
                }
                const fileSize = stat.get_size();
                seenIds.add(convId);

                const cached = cache ? cache.get(convId) : null;
                if (cached && cached.mtimeMs === mtimeMs && cached.size === fileSize) {
                    if (cached.isRunning && (nowMs - cached.lastActivityMs) <= recencyMs) {
                        sessions.push({
                            conversationId: convId,
                            title: cached.title || convId.slice(0, 8) || 'unknown',
                            model: cached.model || 'Default',
                            lastActivityMs: cached.lastActivityMs,
                        });
                    }
                    continue;
                }

                let tailLines = [];
                let headLines = [];
                if (fileSize <= RUNNING_TAIL_BYTES) {
                    const fullText = readFileSliceUtf8(file, 0, Math.max(1, fileSize));
                    tailLines = fullText.split('\n');
                    headLines = tailLines;
                } else {
                    const tailOffset = fileSize - RUNNING_TAIL_BYTES;
                    let tailText = readFileSliceUtf8(file, tailOffset, RUNNING_TAIL_BYTES);
                    const firstNewline = tailText.indexOf('\n');
                    if (firstNewline >= 0) {
                        tailText = tailText.slice(firstNewline + 1);
                    }
                    tailLines = tailText.split('\n');

                    if ((!cached || !cached.title) && !extractLatestTitleFromLines(tailLines, convId)) {
                        const headText = readFileSliceUtf8(file, 0, RUNNING_HEAD_BYTES);
                        headLines = headText.split('\n');
                    }
                }

                const res = extractRunningSessionFromSlices(
                    tailLines,
                    headLines,
                    convId,
                    mtimeMs,
                    nowMs,
                    recencyMs,
                    cached ? cached.title : null
                );

                if (cache) {
                    cache.set(convId, {
                        mtimeMs,
                        size: fileSize,
                        title: res.isRunning ? res.title : (res.title || (cached ? cached.title : null)),
                        model: res.model,
                        isRunning: res.isRunning,
                        lastActivityMs: res.lastActivityMs,
                    });
                }

                if (res.isRunning) {
                    sessions.push({
                        conversationId: res.conversationId,
                        title: res.title,
                        model: res.model,
                        lastActivityMs: res.lastActivityMs,
                    });
                }
            } catch (_e) {
                // Skip unreadable conversation transcript
            }
        }
        enumerator.close(null);
    } catch (_e) {
        return {count: 0, sessions: []};
    }

    if (cache) {
        for (const key of cache.keys()) {
            if (!seenIds.has(key)) {
                cache.delete(key);
            }
        }
    }

    sessions.sort((a, b) => b.lastActivityMs - a.lastActivityMs);
    return {count: sessions.length, sessions};
}

function parseShellMajorVersion(packageVersion) {
    const match = String(packageVersion || '').match(/^(\d+)/);
    return match ? Number(match[1]) : 0;
}

function buildVerticalBoxProps(props = {}, shellMajor = 0, verticalOrientation = null) {
    if (shellMajor >= 48 && verticalOrientation !== null && verticalOrientation !== undefined) {
        return {
            orientation: verticalOrientation,
            ...props,
        };
    }
    return {
        vertical: true,
        ...props,
    };
}

function createVerticalBoxLayout(props = {}) {
    const shellMajor = parseShellMajorVersion(Config.PACKAGE_VERSION);
    return new St.BoxLayout(buildVerticalBoxProps(props, shellMajor, Clutter.Orientation.VERTICAL));
}

const AntigravityUsageIndicator = GObject.registerClass(
class AntigravityUsageIndicator extends PanelMenu.Button {
    _init(extensionPath, extensionVersion = '2.3.0') {
        super._init(0.5, 'Antigravity Usage Monitor', true);

        this._extensionPath = extensionPath;
        this._extensionVersion = extensionVersion || '2.3.0';

        const config = loadConfig();
        this._onlyGemini = typeof config.only_gemini === 'boolean' ? config.only_gemini : true;
        this._alertsEnabled = typeof config.alerts_enabled === 'boolean' ? config.alerts_enabled : true;
        this._lastUpdateCheckMs = typeof config.last_update_check_ms === 'number' ? config.last_update_check_ms : 0;
        this._availableUpdate = null;
        if (config.cached_latest_release &&
            typeof config.cached_latest_release.version === 'string' &&
            typeof config.cached_latest_release.url === 'string' &&
            isNewerVersion(config.cached_latest_release.version, this._extensionVersion)) {
            this._availableUpdate = {
                version: config.cached_latest_release.version.replace(/^[vV]/, ''),
                url: config.cached_latest_release.url,
            };
        }

        this._snapshot = null;
        this._lastGoodSnapshot = null;
        this._isStale = false;
        this._lastError = null;
        this._lastErrorHint = null;
        this._alertState = {lowNotified: {}};
        this._expandedDescriptions = new Set();
        this._showStats = false;
        this._statsWindowHours = STATS_WINDOWS_HOURS.includes(config.stats_window_hours)
            ? config.stats_window_hours
            : 5;
        this._statsData = null;
        this._panelSeverity = 'ok';
        this._runningSessions = {count: 0, sessions: []};
        this._loading = false;
        this._checkingUpdate = false;
        this._destroyed = false;
        this._pollTimerId = 0;
        this._runningPollTimerId = 0;
        this._countdownTimerId = 0;
        this._hoverPollId = 0;
        this._outsideTicks = 0;

        this._appGIcon = this._loadIconFile('icon.svg');
        this._panelIcons = {
            ok: this._loadIconFile('panel-icon-ok.svg'),
            warn: this._loadIconFile('panel-icon-warn.svg'),
            crit: this._loadIconFile('panel-icon-crit.svg'),
        };

        this._buildPanelButton();
        this._buildPopupCard();
        this._setupHoverBehavior();

        this._triggerRefresh();
        this._refreshRunningSessions();
        this._checkForUpdatesIfDue();
        this._pollTimerId = GLib.timeout_add_seconds(
            GLib.PRIORITY_DEFAULT,
            REFRESH_INTERVAL_SECONDS,
            () => {
                this._triggerRefresh();
                this._checkForUpdatesIfDue();
                return GLib.SOURCE_CONTINUE;
            }
        );
        this._runningPollTimerId = GLib.timeout_add_seconds(
            GLib.PRIORITY_DEFAULT,
            RUNNING_POLL_INTERVAL_SECONDS,
            () => {
                this._refreshRunningSessions();
                return GLib.SOURCE_CONTINUE;
            }
        );
        this._countdownTimerId = GLib.timeout_add_seconds(
            GLib.PRIORITY_DEFAULT,
            30,
            () => {
                if (this._snapshot && this._snapshot.ok) {
                    this._renderSnapshot(this._snapshot);
                }
                return GLib.SOURCE_CONTINUE;
            }
        );
    }

    _loadIconFile(filename) {
        try {
            const iconPath = GLib.build_filenamev([this._extensionPath, filename]);
            if (GLib.file_test(iconPath, GLib.FileTest.EXISTS)) {
                return Gio.icon_new_for_string(iconPath);
            }
        } catch (_e) {
            // Fallback gracefully
        }
        return null;
    }

    _buildPanelButton() {
        const panelBox = new St.BoxLayout({
            style_class: 'agy-panel-box',
            y_align: Clutter.ActorAlign.CENTER,
        });

        this._panelIcon = null;
        this._dotLabel = null;

        if (this._panelIcons.ok) {
            this._panelIcon = new St.Icon({
                gicon: this._panelIcons.ok,
                style_class: 'agy-panel-icon',
                y_align: Clutter.ActorAlign.CENTER,
            });
            panelBox.add_child(this._panelIcon);
        } else {
            if (this._appGIcon) {
                this._panelIcon = new St.Icon({
                    gicon: this._appGIcon,
                    style_class: 'agy-panel-icon',
                    y_align: Clutter.ActorAlign.CENTER,
                });
                panelBox.add_child(this._panelIcon);
            }
            this._dotLabel = new St.Label({
                text: '●',
                style_class: 'agy-panel-dot agy-level-ok',
                y_align: Clutter.ActorAlign.CENTER,
            });
            panelBox.add_child(this._dotLabel);
        }

        this._panelTaskBadgeLabel = new St.Label({
            text: '',
            style_class: 'agy-panel-task-badge-label',
            x_align: Clutter.ActorAlign.CENTER,
            y_align: Clutter.ActorAlign.CENTER,
        });
        this._panelTaskBadge = new St.Bin({
            style_class: 'agy-panel-task-badge agy-task-badge-ok',
            x_align: Clutter.ActorAlign.CENTER,
            y_align: Clutter.ActorAlign.CENTER,
            child: this._panelTaskBadgeLabel,
            visible: false,
        });
        panelBox.add_child(this._panelTaskBadge);

        this._panelLabel = new St.Label({
            text: 'AGY …',
            style_class: 'agy-panel-label',
            y_align: Clutter.ActorAlign.CENTER,
        });
        panelBox.add_child(this._panelLabel);

        this.add_child(panelBox);
    }

    _buildPopupCard() {
        this._isPopupOpen = false;
        this._boxPointer = new BoxPointer.BoxPointer(St.Side.TOP);
        this._boxPointer.style_class = 'agy-popup-boxpointer';
        this._boxPointer.reactive = true;

        const card = createVerticalBoxLayout({
            style_class: 'agy-card',
            x_expand: true,
        });
        card.set_style(
            'background-color: #181a20; color: #e8ecf2; border-radius: 12px; ' +
            'border: 1px solid rgba(255, 255, 255, 0.14);'
        );

        const header = new St.BoxLayout({
            style_class: 'agy-header',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });

        if (this._appGIcon) {
            header.add_child(new St.Icon({
                gicon: this._appGIcon,
                style_class: 'agy-header-icon',
                y_align: Clutter.ActorAlign.CENTER,
            }));
        }

        const title = new St.Label({
            text: 'Antigravity',
            style_class: 'agy-title',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });
        header.add_child(title);

        this._updateBtn = new St.Button({
            label: '',
            style_class: 'agy-update-btn',
            reactive: true,
            can_focus: true,
            visible: false,
        });
        this._updateBtn.connect('clicked', () => {
            if (this._availableUpdate && this._availableUpdate.url) {
                try {
                    Gio.AppInfo.launch_default_for_uri(this._availableUpdate.url, null);
                } catch (_e) {
                    // Ignore URI launch errors
                }
            }
        });
        header.add_child(this._updateBtn);
        this._updateHeaderUpdateButton();

        this._statsBtn = new St.Button({
            label: '📊',
            style_class: 'agy-icon-btn',
            reactive: true,
            can_focus: true,
        });
        this._statsBtn.connect('clicked', () => {
            this._showStats = !this._showStats;
            if (this._showStats) {
                this._statsBtn.add_style_class_name('agy-icon-btn-active');
                this._refreshStats();
            } else {
                this._statsBtn.remove_style_class_name('agy-icon-btn-active');
                if (this._statsBox) {
                    this._statsBox.visible = false;
                }
            }
        });
        header.add_child(this._statsBtn);

        this._filterBtn = new St.Button({
            label: this._onlyGemini ? 'Gemini' : 'All',
            style_class: 'agy-pill-btn',
            reactive: true,
            can_focus: true,
        });
        this._filterBtn.connect('clicked', () => {
            this._onlyGemini = !this._onlyGemini;
            this._filterBtn.label = this._onlyGemini ? 'Gemini' : 'All';
            saveConfigPatch({only_gemini: Boolean(this._onlyGemini)});
            if (this._snapshot) {
                this._renderSnapshot(this._snapshot);
            }
        });
        header.add_child(this._filterBtn);

        this._alertBtn = new St.Button({
            label: this._alertsEnabled ? '🔔' : '🔕',
            style_class: this._alertsEnabled ? 'agy-icon-btn' : 'agy-icon-btn agy-icon-btn-muted',
            reactive: true,
            can_focus: true,
        });
        this._alertBtn.connect('clicked', () => {
            this._alertsEnabled = !this._alertsEnabled;
            this._alertBtn.label = this._alertsEnabled ? '🔔' : '🔕';
            if (this._alertsEnabled) {
                this._alertBtn.remove_style_class_name('agy-icon-btn-muted');
            } else {
                this._alertBtn.add_style_class_name('agy-icon-btn-muted');
            }
            saveConfigPatch({alerts_enabled: Boolean(this._alertsEnabled)});
        });
        header.add_child(this._alertBtn);

        this._refreshBtn = new St.Button({
            label: '↻',
            style_class: 'agy-icon-btn',
            reactive: true,
            can_focus: true,
        });
        this._refreshBtn.connect('clicked', () => {
            this._triggerRefresh();
            this._refreshRunningSessions();
            if (this._showStats) {
                this._refreshStats();
            }
        });
        header.add_child(this._refreshBtn);

        card.add_child(header);

        this._groupsBox = createVerticalBoxLayout({
            style_class: 'agy-groups-box',
            x_expand: true,
        });
        card.add_child(this._groupsBox);

        this._runningBox = createVerticalBoxLayout({
            style_class: 'agy-running-box',
            x_expand: true,
            visible: false,
        });
        card.add_child(this._runningBox);

        this._statsBox = createVerticalBoxLayout({
            style_class: 'agy-stats-box',
            x_expand: true,
            visible: false,
        });
        card.add_child(this._statsBox);

        this._boxPointer.bin.set_child(card);

        Main.layoutManager.addChrome(this._boxPointer);
        this._boxPointer.hide();
    }

    _openPopup() {
        if (!this._boxPointer || this._isPopupOpen) {
            return;
        }
        this._isPopupOpen = true;
        this._boxPointer.setPosition(this, 0.5);
        this._boxPointer.open(BoxPointer.PopupAnimation.NONE);
        const parent = this._boxPointer.get_parent();
        if (parent) {
            parent.set_child_above_sibling(this._boxPointer, null);
        }
        this.add_style_pseudo_class('active');
        this._outsideTicks = 0;
        this._ensureHoverWatcher();
        this._refreshRunningSessions();
        if (this._showStats) {
            this._refreshStats();
        }
    }

    _closePopup() {
        this._stopHoverWatcher();
        this.remove_style_pseudo_class('active');
        if (this._boxPointer && this._isPopupOpen) {
            this._isPopupOpen = false;
            this._boxPointer.close(BoxPointer.PopupAnimation.NONE);
        }
    }

    _setupHoverBehavior() {
        this.reactive = true;

        this.connect('enter-event', () => {
            this._openPopup();
            return Clutter.EVENT_PROPAGATE;
        });

        this.connect('button-press-event', () => {
            if (this._isPopupOpen) {
                this._closePopup();
            } else {
                this._openPopup();
            }
            return Clutter.EVENT_STOP;
        });
    }

    _ensureHoverWatcher() {
        if (this._hoverPollId) {
            return;
        }
        this._hoverPollId = GLib.timeout_add(
            GLib.PRIORITY_DEFAULT,
            HOVER_POLL_INTERVAL_MS,
            () => {
                if (this._destroyed || !this._boxPointer || !this._isPopupOpen) {
                    this._hoverPollId = 0;
                    return GLib.SOURCE_REMOVE;
                }

                const [px, py] = global.get_pointer();
                const inPanel = isPointInsideActor(px, py, this, 8, 8, 4, 24);
                const inMenu = isPointInsideActor(px, py, this._boxPointer, 8, 8, 12, 8);

                if (inPanel || inMenu) {
                    this._outsideTicks = 0;
                    return GLib.SOURCE_CONTINUE;
                }

                this._outsideTicks += 1;
                if (this._outsideTicks >= 2) {
                    this._closePopup();
                    return GLib.SOURCE_REMOVE;
                }
                return GLib.SOURCE_CONTINUE;
            }
        );
    }

    _stopHoverWatcher() {
        if (this._hoverPollId) {
            GLib.source_remove(this._hoverPollId);
            this._hoverPollId = 0;
        }
    }

    _triggerRefresh() {
        if (this._loading || this._destroyed) {
            return;
        }
        const binary = findAgyBinary();
        if (!binary) {
            this._applySnapshot({
                ok: false,
                groups: [],
                error: 'agy CLI not found',
                errorHint: 'Install: curl -fsSL https://antigravity.google/cli/install.sh | bash',
            });
            return;
        }

        this._loading = true;
        this._refreshBtn.reactive = false;

        try {
            const proc = Gio.Subprocess.new(
                [binary, 'usage', '--json'],
                Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE
            );
            proc.communicate_utf8_async(null, null, (source, res) => {
                if (this._destroyed) {
                    return;
                }
                this._loading = false;
                this._refreshBtn.reactive = true;
                try {
                    const [, stdout, stderr] = source.communicate_utf8_finish(res);
                    const outText = (stdout || '').trim();
                    const errText = (stderr || '').trim();

                    if (!source.get_successful() && !outText) {
                        const lastLine = errText ? errText.split('\n').pop() : 'agy command failed';
                        this._applySnapshot({
                            ok: false,
                            groups: [],
                            error: lastLine,
                            errorHint: 'Run `agy login` in a terminal to sign in',
                        });
                        return;
                    }

                    const payload = JSON.parse(outText);
                    this._applySnapshot(parseUsagePayload(payload));
                } catch (_err) {
                    this._applySnapshot({
                        ok: false,
                        groups: [],
                        error: 'Failed to parse JSON from agy',
                        errorHint: 'Run `agy usage --json` in a terminal to inspect',
                    });
                }
            });
        } catch (err) {
            this._loading = false;
            this._refreshBtn.reactive = true;
            this._applySnapshot({
                ok: false,
                groups: [],
                error: `Failed to run agy: ${err.message}`,
                errorHint: 'Check ~/.local/bin/agy permissions',
            });
        }
    }

    _updateHeaderUpdateButton() {
        if (!this._updateBtn) {
            return;
        }
        if (this._availableUpdate && this._availableUpdate.version) {
            this._updateBtn.label = `v${this._availableUpdate.version} ↑`;
            this._updateBtn.visible = true;
        } else {
            this._updateBtn.visible = false;
        }
    }

    _checkForUpdatesIfDue() {
        if (this._destroyed || this._checkingUpdate) {
            return;
        }
        const nowMs = Date.now();
        if (this._lastUpdateCheckMs > 0 && (nowMs - this._lastUpdateCheckMs) < UPDATE_CHECK_INTERVAL_MS) {
            return;
        }
        const curlBin = GLib.find_program_in_path('curl');
        if (!curlBin) {
            return;
        }

        this._checkingUpdate = true;
        this._lastUpdateCheckMs = nowMs;
        saveConfigPatch({last_update_check_ms: nowMs});

        try {
            const proc = Gio.Subprocess.new(
                [
                    curlBin,
                    '-fsSL',
                    '--max-time',
                    '8',
                    '-H',
                    'User-Agent: AntigravityUsageExtension',
                    GITHUB_RELEASES_API_URL,
                ],
                Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE
            );
            proc.communicate_utf8_async(null, null, (source, res) => {
                this._checkingUpdate = false;
                if (this._destroyed) {
                    return;
                }
                try {
                    const [, stdout] = source.communicate_utf8_finish(res);
                    if (!source.get_successful() || !stdout) {
                        return;
                    }
                    const data = JSON.parse(stdout);
                    if (!data || typeof data !== 'object' || data.draft || data.prerelease) {
                        return;
                    }
                    const tag = typeof data.tag_name === 'string' ? data.tag_name.trim() : '';
                    const url = typeof data.html_url === 'string' ? data.html_url.trim() : '';
                    if (!tag || !url || !/^https?:\/\//i.test(url)) {
                        return;
                    }
                    const cleanVersion = tag.replace(/^[vV]/, '');
                    saveConfigPatch({
                        last_update_check_ms: nowMs,
                        cached_latest_release: {version: cleanVersion, url},
                    });
                    if (isNewerVersion(cleanVersion, this._extensionVersion)) {
                        this._availableUpdate = {version: cleanVersion, url};
                    } else {
                        this._availableUpdate = null;
                    }
                    this._updateHeaderUpdateButton();
                } catch (_e) {
                    // Fail silently on network or parse errors
                }
            });
        } catch (_e) {
            this._checkingUpdate = false;
            // Fail silently if curl fails to launch
        }
    }

    _applySnapshot(snapshot) {
        if (snapshot.ok) {
            this._lastGoodSnapshot = snapshot;
            this._isStale = false;
            this._lastError = null;
            this._lastErrorHint = null;
            this._snapshot = snapshot;

            const alerts = evaluateQuotaAlerts(snapshot.groups, this._alertState);
            if (this._alertsEnabled && !this._destroyed) {
                for (const alert of alerts) {
                    try {
                        Main.notify('Antigravity Usage', alert.message);
                    } catch (_e) {
                        // Ignore notification errors
                    }
                }
            }
        } else if (this._lastGoodSnapshot !== null) {
            this._isStale = true;
            this._lastError = snapshot.error || 'Refresh failed';
            this._lastErrorHint = snapshot.errorHint || null;
            this._snapshot = this._lastGoodSnapshot;
        } else {
            this._isStale = false;
            this._lastError = snapshot.error || null;
            this._lastErrorHint = snapshot.errorHint || null;
            this._snapshot = snapshot;
        }

        this._updatePanelSummary(this._snapshot);
        this._renderSnapshot(this._snapshot);
    }

    _setPanelSeverity(level) {
        this._panelSeverity = level;
        if (this._panelIcon && this._panelIcons[level]) {
            this._panelIcon.gicon = this._panelIcons[level];
        }
        if (this._panelTaskBadge) {
            this._panelTaskBadge.remove_style_class_name('agy-task-badge-ok');
            this._panelTaskBadge.remove_style_class_name('agy-task-badge-warn');
            this._panelTaskBadge.remove_style_class_name('agy-task-badge-crit');
            this._panelTaskBadge.add_style_class_name(`agy-task-badge-${level}`);
        }
        if (this._dotLabel) {
            this._dotLabel.remove_style_class_name('agy-level-ok');
            this._dotLabel.remove_style_class_name('agy-level-warn');
            this._dotLabel.remove_style_class_name('agy-level-crit');
            this._dotLabel.add_style_class_name(`agy-level-${level}`);
        }
    }

    _refreshRunningSessions() {
        if (this._destroyed) {
            return;
        }
        this._runningSessions = detectRunningSessions(Date.now());
        this._updatePanelTaskBadge();
        this._renderRunningSessions();
    }

    _updatePanelTaskBadge() {
        const count = (this._runningSessions && this._runningSessions.count) || 0;
        const badgeText = formatTaskBadgeText(count);
        const showBadge = badgeText.length > 0;

        if (this._panelIcon) {
            this._panelIcon.visible = !showBadge;
        }
        if (this._dotLabel) {
            this._dotLabel.visible = !showBadge;
        }
        if (this._panelTaskBadgeLabel) {
            this._panelTaskBadgeLabel.text = badgeText;
            if (badgeText.length > 1) {
                this._panelTaskBadgeLabel.add_style_class_name('agy-panel-task-badge-compact');
            } else {
                this._panelTaskBadgeLabel.remove_style_class_name('agy-panel-task-badge-compact');
            }
        }
        if (this._panelTaskBadge) {
            this._panelTaskBadge.visible = showBadge;
        }
    }

    _renderRunningSessions() {
        if (!this._runningBox) {
            return;
        }
        this._runningBox.destroy_all_children();
        const count = (this._runningSessions && this._runningSessions.count) || 0;
        if (count <= 0) {
            this._runningBox.visible = false;
            return;
        }
        this._runningBox.visible = true;

        const headerRow = new St.BoxLayout({
            style_class: 'agy-running-header',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });
        headerRow.add_child(new St.Label({
            text: '●',
            style_class: 'agy-running-dot',
            y_align: Clutter.ActorAlign.CENTER,
        }));
        headerRow.add_child(new St.Label({
            text: count === 1 ? '1 Running Task' : `${count} Running Tasks`,
            style_class: 'agy-running-title',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        }));
        this._runningBox.add_child(headerRow);

        const sessions = this._runningSessions.sessions.slice(0, 4);
        for (const sess of sessions) {
            const row = new St.BoxLayout({
                style_class: 'agy-running-item',
                x_expand: true,
                y_align: Clutter.ActorAlign.CENTER,
            });
            const nameLabel = new St.Label({
                text: sess.title,
                style_class: 'agy-running-name',
                x_expand: true,
                y_align: Clutter.ActorAlign.CENTER,
            });
            nameLabel.clutter_text.ellipsize = Pango.EllipsizeMode.END;
            row.add_child(nameLabel);

            const modelLabel = new St.Label({
                text: sess.model,
                style_class: 'agy-running-model',
                y_align: Clutter.ActorAlign.CENTER,
            });
            modelLabel.clutter_text.ellipsize = Pango.EllipsizeMode.END;
            row.add_child(modelLabel);

            this._runningBox.add_child(row);
        }
    }

    _updatePanelSummary(snapshot) {
        if (!snapshot.ok) {
            this._setPanelSeverity('warn');
            this._panelLabel.text = 'AGY !';
            return;
        }

        const primary = filterGroups(snapshot.groups, true)[0] || snapshot.groups[0];
        if (!primary) {
            this._setPanelSeverity(this._isStale ? 'warn' : 'ok');
            this._panelLabel.text = 'AGY';
            return;
        }

        const fiveH = primary.buckets.find(b => b.label === '5h');
        const weekly = primary.buckets.find(b => b.label === 'Weekly');

        const severities = primary.buckets.map(b => severityForRemaining(b.remainingFraction));
        let worst = 'ok';
        if (severities.includes('crit')) {
            worst = 'crit';
        } else if (severities.includes('warn')) {
            worst = 'warn';
        }
        if (this._isStale && worst === 'ok') {
            worst = 'warn';
        }
        this._setPanelSeverity(worst);

        if (fiveH && weekly) {
            const p5 = Math.round(fiveH.remainingFraction * 100);
            const pw = Math.round(weekly.remainingFraction * 100);
            this._panelLabel.text = `${p5}% · ${pw}%`;
        } else if (fiveH) {
            this._panelLabel.text = `5h ${Math.round(fiveH.remainingFraction * 100)}%`;
        } else if (weekly) {
            this._panelLabel.text = `W ${Math.round(weekly.remainingFraction * 100)}%`;
        } else {
            this._panelLabel.text = 'AGY';
        }
    }

    _renderSnapshot(snapshot) {
        this._groupsBox.destroy_all_children();

        if (!snapshot.ok) {
            const errBox = createVerticalBoxLayout({
                style_class: 'agy-group-box',
                x_expand: true,
            });
            const errTitle = new St.Label({
                text: snapshot.error || 'Failed to load usage',
                style_class: 'agy-error-title',
            });
            errTitle.clutter_text.line_wrap = true;
            errBox.add_child(errTitle);

            if (snapshot.errorHint) {
                const errHint = new St.Label({
                    text: snapshot.errorHint,
                    style_class: 'agy-error-hint',
                });
                errHint.clutter_text.line_wrap = true;
                errBox.add_child(errHint);
            }
            this._groupsBox.add_child(errBox);
            return;
        }

        if (this._isStale) {
            const rawErr = (this._lastError || 'Offline').replace(/\s+/g, ' ').trim();
            const shortErr = rawErr.length > 64 ? `${rawErr.slice(0, 61)}…` : rawErr;
            const staleBanner = new St.BoxLayout({
                style_class: 'agy-stale-banner',
                x_expand: true,
            });
            const staleLabel = new St.Label({
                text: `Cached · ${shortErr}`,
                style_class: 'agy-stale-text',
                x_expand: true,
            });
            staleLabel.clutter_text.line_wrap = true;
            staleLabel.clutter_text.ellipsize = Pango.EllipsizeMode.NONE;
            staleBanner.add_child(staleLabel);
            this._groupsBox.add_child(staleBanner);
        }

        const visible = filterGroups(snapshot.groups, this._onlyGemini);
        if (visible.length === 0) {
            const emptyBox = createVerticalBoxLayout({
                style_class: 'agy-group-box',
                x_expand: true,
            });
            emptyBox.add_child(new St.Label({
                text: 'No Gemini model group found',
                style_class: 'agy-error-hint',
            }));
            this._groupsBox.add_child(emptyBox);
            return;
        }

        for (const group of visible) {
            this._groupsBox.add_child(this._buildGroupBox(group));
        }
    }

    _buildGroupBox(group) {
        const box = createVerticalBoxLayout({
            style_class: 'agy-group-box',
            x_expand: true,
        });

        if (group.description) {
            const isPinned = this._expandedDescriptions.has(group.id);
            const titleRow = new St.BoxLayout({
                style_class: 'agy-group-header',
                x_expand: true,
                y_align: Clutter.ActorAlign.CENTER,
            });
            titleRow.add_child(new St.Label({
                text: group.name,
                style_class: 'agy-group-title',
                x_expand: true,
                y_align: Clutter.ActorAlign.CENTER,
            }));

            const descLabel = new St.Label({
                text: group.description,
                style_class: 'agy-group-desc',
                visible: isPinned,
            });
            descLabel.clutter_text.line_wrap = true;
            descLabel.clutter_text.ellipsize = Pango.EllipsizeMode.NONE;

            const infoBtn = new St.Button({
                label: 'ⓘ',
                style_class: isPinned ? 'agy-info-btn agy-info-btn-active' : 'agy-info-btn',
                reactive: true,
                can_focus: true,
                y_align: Clutter.ActorAlign.CENTER,
            });
            infoBtn.connect('enter-event', () => {
                descLabel.visible = true;
                return Clutter.EVENT_PROPAGATE;
            });
            infoBtn.connect('leave-event', () => {
                descLabel.visible = this._expandedDescriptions.has(group.id);
                return Clutter.EVENT_PROPAGATE;
            });
            infoBtn.connect('clicked', () => {
                if (this._expandedDescriptions.has(group.id)) {
                    this._expandedDescriptions.delete(group.id);
                    infoBtn.remove_style_class_name('agy-info-btn-active');
                    descLabel.visible = false;
                } else {
                    this._expandedDescriptions.add(group.id);
                    infoBtn.add_style_class_name('agy-info-btn-active');
                    descLabel.visible = true;
                }
            });

            titleRow.add_child(infoBtn);
            box.add_child(titleRow);
            box.add_child(descLabel);
        } else {
            box.add_child(new St.Label({
                text: group.name,
                style_class: 'agy-group-title',
            }));
        }

        for (const bucket of group.buckets) {
            box.add_child(this._buildBucketRow(bucket));
        }

        return box;
    }

    _refreshStats() {
        if (this._destroyed) {
            return;
        }
        this._statsData = analyzeLocalTranscripts(this._statsWindowHours, Date.now());
        this._renderStats();
    }

    _buildStatsShareBar(share, barClass = 'agy-stats-bar-fill') {
        const clamped = clamp01(share);
        const fillWidth = Math.max(4, Math.round(STATS_BAR_WIDTH * clamped));
        const track = new St.BoxLayout({
            style_class: 'agy-stats-bar-track',
        });
        const fill = new St.Widget({
            style_class: barClass,
            width: fillWidth,
            x_expand: false,
        });
        track.add_child(fill);
        return track;
    }

    _renderStats() {
        if (!this._statsBox) {
            return;
        }
        this._statsBox.destroy_all_children();
        if (!this._showStats) {
            this._statsBox.visible = false;
            return;
        }
        this._statsBox.visible = true;

        const data = this._statsData || analyzeLocalTranscripts(this._statsWindowHours, Date.now());

        const toolbar = new St.BoxLayout({
            style_class: 'agy-stats-toolbar',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });
        toolbar.add_child(new St.Label({
            text: 'Local Tokens',
            style_class: 'agy-stats-heading',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        }));

        for (const winHours of STATS_WINDOWS_HOURS) {
            const active = winHours === this._statsWindowHours;
            const pill = new St.Button({
                label: formatWindowLabel(winHours),
                style_class: active ? 'agy-win-pill agy-win-pill-active' : 'agy-win-pill',
                reactive: true,
                can_focus: true,
            });
            pill.connect('clicked', () => {
                if (this._statsWindowHours !== winHours) {
                    this._statsWindowHours = winHours;
                    saveConfigPatch({stats_window_hours: winHours});
                    this._refreshStats();
                }
            });
            toolbar.add_child(pill);
        }
        this._statsBox.add_child(toolbar);

        if (!data || data.totalTurns === 0) {
            const emptyBox = createVerticalBoxLayout({
                style_class: 'agy-stats-section',
                x_expand: true,
            });
            emptyBox.add_child(new St.Label({
                text: `No local transcripts in the last ${formatWindowLabel(this._statsWindowHours)}`,
                style_class: 'agy-stats-empty',
            }));
            this._statsBox.add_child(emptyBox);
            return;
        }

        // 1. Per-Model Burn Rate section
        const modelSection = createVerticalBoxLayout({
            style_class: 'agy-stats-section',
            x_expand: true,
        });
        const modelHeadRow = new St.BoxLayout({
            style_class: 'agy-stats-top',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });
        modelHeadRow.add_child(new St.Label({
            text: 'Models (Burn Rate)',
            style_class: 'agy-stats-subhead',
            x_expand: true,
        }));
        modelHeadRow.add_child(new St.Label({
            text: `${formatTokenCount(data.totalTokens)} · ${formatBurnRate(data.totalTokens, data.windowHours)}`,
            style_class: 'agy-stats-rate',
        }));
        modelSection.add_child(modelHeadRow);

        for (const m of data.models.slice(0, 5)) {
            const row = createVerticalBoxLayout({
                style_class: 'agy-stats-row',
                x_expand: true,
            });
            const top = new St.BoxLayout({
                style_class: 'agy-stats-top',
                x_expand: true,
                y_align: Clutter.ActorAlign.CENTER,
            });
            const nameLabel = new St.Label({
                text: m.model,
                style_class: 'agy-stats-name',
                x_expand: true,
            });
            nameLabel.clutter_text.ellipsize = Pango.EllipsizeMode.END;
            top.add_child(nameLabel);

            top.add_child(new St.Label({
                text: formatTokenCount(m.totalTokens),
                style_class: 'agy-stats-metric',
            }));
            top.add_child(new St.Label({
                text: formatBurnRate(m.totalTokens, data.windowHours),
                style_class: 'agy-stats-rate',
            }));
            row.add_child(top);
            row.add_child(this._buildStatsShareBar(m.share));
            row.add_child(new St.Label({
                text: `In ${formatTokenCount(m.inputTokens)} · Out ${formatTokenCount(m.outputTokens)} · Cache ${formatTokenCount(m.cacheReadTokens)} · ${m.turns}t`,
                style_class: 'agy-stats-meta',
            }));
            modelSection.add_child(row);
        }
        this._statsBox.add_child(modelSection);

        // 2. Top Token-Consuming Conversations section
        const convSection = createVerticalBoxLayout({
            style_class: 'agy-stats-section',
            x_expand: true,
        });
        convSection.add_child(new St.Label({
            text: 'Top Conversations',
            style_class: 'agy-stats-subhead',
        }));

        for (const conv of data.topConversations) {
            const row = createVerticalBoxLayout({
                style_class: 'agy-stats-row',
                x_expand: true,
            });
            const top = new St.BoxLayout({
                style_class: 'agy-stats-top',
                x_expand: true,
                y_align: Clutter.ActorAlign.CENTER,
            });
            const titleLabel = new St.Label({
                text: conv.title,
                style_class: 'agy-stats-name',
                x_expand: true,
            });
            titleLabel.clutter_text.ellipsize = Pango.EllipsizeMode.END;
            top.add_child(titleLabel);

            const pct = Math.round(conv.share * 100);
            top.add_child(new St.Label({
                text: `${formatTokenCount(conv.totalTokens)} (${pct}%)`,
                style_class: 'agy-stats-metric',
            }));
            row.add_child(top);

            let barClass = 'agy-stats-bar-fill';
            if (conv.share >= 0.65) {
                barClass = 'agy-stats-bar-fill agy-stats-bar-fill-crit';
            } else if (conv.share >= 0.40) {
                barClass = 'agy-stats-bar-fill agy-stats-bar-fill-warn';
            }
            row.add_child(this._buildStatsShareBar(conv.share, barClass));

            const metaLabel = new St.Label({
                text: `${conv.primaryModel} · ${conv.turns} turns`,
                style_class: 'agy-stats-meta',
            });
            metaLabel.clutter_text.ellipsize = Pango.EllipsizeMode.END;
            row.add_child(metaLabel);
            convSection.add_child(row);
        }
        this._statsBox.add_child(convSection);

        this._statsBox.add_child(new St.Label({
            text: 'Parsed from ~/.gemini/antigravity/brain',
            style_class: 'agy-stats-footnote',
        }));
    }

    _buildBucketRow(bucket) {
        const row = new St.BoxLayout({
            style_class: 'agy-bucket-row',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });

        row.add_child(new St.Label({
            text: bucket.label,
            style_class: 'agy-bucket-label',
            y_align: Clutter.ActorAlign.CENTER,
        }));

        const sev = severityForRemaining(bucket.remainingFraction);
        const fillWidth = Math.max(4, Math.round(BAR_TRACK_WIDTH * bucket.remainingFraction));

        const track = new St.BoxLayout({
            style_class: 'agy-bar-track',
            y_align: Clutter.ActorAlign.CENTER,
        });
        const fill = new St.Widget({
            style_class: `agy-bar-fill agy-fill-${sev}`,
            width: fillWidth,
            x_expand: false,
            y_align: Clutter.ActorAlign.CENTER,
        });
        track.add_child(fill);
        row.add_child(track);

        const pctValue = Math.round(bucket.remainingFraction * 100);
        row.add_child(new St.Label({
            text: `${pctValue}%`,
            style_class: `agy-pct agy-level-${sev}`,
            y_align: Clutter.ActorAlign.CENTER,
        }));

        row.add_child(new St.Label({
            text: formatCountdown(bucket.resetTime),
            style_class: 'agy-reset',
            y_align: Clutter.ActorAlign.CENTER,
        }));

        return row;
    }

    destroy() {
        this._destroyed = true;
        this._stopHoverWatcher();
        if (this._pollTimerId) {
            GLib.source_remove(this._pollTimerId);
            this._pollTimerId = 0;
        }
        if (this._runningPollTimerId) {
            GLib.source_remove(this._runningPollTimerId);
            this._runningPollTimerId = 0;
        }
        if (this._countdownTimerId) {
            GLib.source_remove(this._countdownTimerId);
            this._countdownTimerId = 0;
        }
        if (this._boxPointer) {
            Main.layoutManager.removeChrome(this._boxPointer);
            this._boxPointer.destroy();
            this._boxPointer = null;
        }
        super.destroy();
    }
});

export default class AntigravityUsageExtension extends Extension {
    enable() {
        const version = (this.metadata && this.metadata['version-name']) || '2.3.0';
        this._indicator = new AntigravityUsageIndicator(this.path, version);
        Main.panel.addToStatusArea(this.uuid, this._indicator, 1, 'right');
    }

    disable() {
        if (this._indicator) {
            this._indicator.destroy();
            this._indicator = null;
        }
    }
}
