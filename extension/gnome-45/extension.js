/* Antigravity Usage Monitor — GNOME Shell Extension (GNOME 45-48 / Ubuntu 24.04+)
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
import * as BoxPointer from 'resource:///org/gnome/shell/ui/boxpointer.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';

const REFRESH_INTERVAL_SECONDS = 60;
const HOVER_POLL_INTERVAL_MS = 150;
const BAR_TRACK_WIDTH = 130;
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

const AntigravityUsageIndicator = GObject.registerClass(
class AntigravityUsageIndicator extends PanelMenu.Button {
    _init(extensionPath, extensionVersion = '2.1.0') {
        super._init(0.5, 'Antigravity Usage Monitor', true);

        this._extensionPath = extensionPath;
        this._extensionVersion = extensionVersion || '2.1.0';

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
        this._loading = false;
        this._checkingUpdate = false;
        this._destroyed = false;
        this._pollTimerId = 0;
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
                panelBox.add_child(new St.Icon({
                    gicon: this._appGIcon,
                    style_class: 'agy-panel-icon',
                    y_align: Clutter.ActorAlign.CENTER,
                }));
            }
            this._dotLabel = new St.Label({
                text: '●',
                style_class: 'agy-panel-dot agy-level-ok',
                y_align: Clutter.ActorAlign.CENTER,
            });
            panelBox.add_child(this._dotLabel);
        }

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

        const card = new St.BoxLayout({
            vertical: true,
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
        });
        header.add_child(this._refreshBtn);

        card.add_child(header);

        this._groupsBox = new St.BoxLayout({
            vertical: true,
            style_class: 'agy-groups-box',
            x_expand: true,
        });
        card.add_child(this._groupsBox);

        this._boxPointer.bin.set_child(card);

        Main.layoutManager.addChrome(this._boxPointer, {
            affectsInputRegion: true,
            trackFullscreen: true,
        });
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
        if (this._panelIcon && this._panelIcons[level]) {
            this._panelIcon.gicon = this._panelIcons[level];
        }
        if (this._dotLabel) {
            this._dotLabel.remove_style_class_name('agy-level-ok');
            this._dotLabel.remove_style_class_name('agy-level-warn');
            this._dotLabel.remove_style_class_name('agy-level-crit');
            this._dotLabel.add_style_class_name(`agy-level-${level}`);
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
            const errBox = new St.BoxLayout({
                vertical: true,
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
            const emptyBox = new St.BoxLayout({
                vertical: true,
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
        const box = new St.BoxLayout({
            vertical: true,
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
        const version = (this.metadata && this.metadata['version-name']) || '2.1.0';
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
