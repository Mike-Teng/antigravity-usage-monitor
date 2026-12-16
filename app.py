#!/usr/bin/env python3
"""Compact floating GTK4 widget for monitoring Antigravity 5h & Weekly usage."""

from __future__ import annotations

import argparse
from datetime import datetime
import json
from pathlib import Path
import sys
import threading

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, Gio, GLib, Gtk  # noqa: E402

from usage_parser import (  # noqa: E402
    ModelGroupUsage,
    UsageBucket,
    UsageSnapshot,
    build_demo_snapshot,
    fetch_usage,
    filter_groups,
)

APP_ID = "dev.mike.AgyUsageWidget"
CONFIG_PATH = Path.home() / ".config" / "agy-usage-widget" / "config.json"


def load_config() -> dict[str, bool]:
    """Load persisted widget preferences."""
    defaults = {"only_gemini": True}
    try:
        data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("only_gemini"), bool):
            defaults["only_gemini"] = data["only_gemini"]
    except (OSError, json.JSONDecodeError):
        pass
    return defaults


def save_config(only_gemini: bool) -> None:
    """Persist widget preferences to ~/.config/agy-usage-widget/config.json."""
    try:
        CONFIG_PATH.parent.mkdir(parents=True, exist_ok=True)
        CONFIG_PATH.write_text(
            json.dumps({"only_gemini": only_gemini}, indent=2) + "\n",
            encoding="utf-8",
        )
    except OSError:
        pass


CSS = """
window.agy-widget {
    background-color: rgba(24, 26, 32, 0.94);
    color: #e8ecf2;
    border-radius: 12px;
    border: 1px solid rgba(255, 255, 255, 0.10);
}

.card-root {
    padding: 10px 12px 10px 12px;
}

.header-title {
    font-weight: 700;
    font-size: 12px;
    letter-spacing: 0.4px;
    color: #f3f6fb;
}

.demo-badge {
    font-size: 10px;
    font-weight: 700;
    padding: 1px 6px;
    border-radius: 999px;
    background-color: rgba(96, 165, 250, 0.22);
    color: #93c5fd;
}

button.icon-btn {
    min-width: 22px;
    min-height: 22px;
    padding: 0 5px;
    border-radius: 6px;
    background: transparent;
    color: #9aa4b2;
    border: none;
    box-shadow: none;
    font-size: 12px;
}

button.icon-btn:hover {
    background-color: rgba(255, 255, 255, 0.10);
    color: #ffffff;
}

button.mode-btn {
    min-height: 20px;
    padding: 1px 7px;
    border-radius: 6px;
    background-color: rgba(255, 255, 255, 0.07);
    color: #cbd5e1;
    border: none;
    box-shadow: none;
    font-size: 10px;
    font-weight: 600;
}

button.mode-btn:hover {
    background-color: rgba(255, 255, 255, 0.14);
    color: #ffffff;
}

.group-box {
    background-color: rgba(255, 255, 255, 0.04);
    border-radius: 8px;
    padding: 7px 9px;
    border: 1px solid rgba(255, 255, 255, 0.05);
}

.group-title {
    font-size: 11px;
    font-weight: 600;
    color: #9aa4b2;
}

.bucket-label {
    font-size: 11px;
    font-weight: 700;
    color: #dbe3ee;
    min-width: 44px;
}

.bucket-pct {
    font-size: 11px;
    font-weight: 700;
    font-family: monospace;
    min-width: 34px;
}

.bucket-reset {
    font-size: 10px;
    font-family: monospace;
    color: #8b95a5;
    min-width: 48px;
}

progressbar.usage-bar trough {
    min-height: 7px;
    border-radius: 4px;
    background-color: rgba(255, 255, 255, 0.10);
}

progressbar.usage-bar progress {
    min-height: 7px;
    border-radius: 4px;
}

progressbar.level-ok progress {
    background-color: #34d399;
}

progressbar.level-warn progress {
    background-color: #fbbf24;
}

progressbar.level-crit progress {
    background-color: #f87171;
}

.pct-ok {
    color: #34d399;
}

.pct-warn {
    color: #fbbf24;
}

.pct-crit {
    color: #f87171;
}

.error-title {
    font-size: 12px;
    font-weight: 600;
    color: #fca5a5;
}

.error-hint {
    font-size: 10px;
    color: #9aa4b2;
}

.footer-text {
    font-size: 10px;
    color: #6b7688;
}
"""


def _severity_class(used_fraction: float) -> str:
    if used_fraction >= 0.85:
        return "crit"
    if used_fraction >= 0.60:
        return "warn"
    return "ok"


class UsageWidgetWindow(Gtk.ApplicationWindow):
    """Frameless-style compact floating window displaying Antigravity quotas."""

    def __init__(
        self,
        app: Gtk.Application,
        interval_seconds: int = 60,
        demo: bool = False,
        agy_path: str | None = None,
        only_gemini: bool | None = None,
    ) -> None:
        super().__init__(application=app, title="Antigravity Usage")
        self.interval_seconds = max(15, interval_seconds)
        self.demo = demo
        self.agy_path = agy_path

        prefs = load_config()
        self.only_gemini = prefs["only_gemini"] if only_gemini is None else only_gemini
        self._loading = False
        self._snapshot: UsageSnapshot | None = None

        self.set_decorated(False)
        self.set_resizable(False)
        self.set_default_size(270, -1)
        self.set_icon_name(APP_ID)
        self.add_css_class("agy-widget")

        self._build_ui()
        self._setup_shortcuts()

        # Initial load + periodic refresh
        self.trigger_refresh()
        GLib.timeout_add_seconds(self.interval_seconds, self._on_timer_refresh)
        GLib.timeout_add_seconds(30, self._on_countdown_tick)

    def _build_ui(self) -> None:
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        root.add_css_class("card-root")
        self.set_child(root)

        # Draggable header bar via Gtk.WindowHandle
        handle = Gtk.WindowHandle()
        header = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        handle.set_child(header)
        root.append(handle)

        title = Gtk.Label(label="Antigravity")
        title.add_css_class("header-title")
        title.set_xalign(0.0)
        header.append(title)

        if self.demo:
            badge = Gtk.Label(label="DEMO")
            badge.add_css_class("demo-badge")
            header.append(badge)

        spacer = Gtk.Box()
        spacer.set_hexpand(True)
        header.append(spacer)

        self.filter_btn = Gtk.Button(label="Gemini" if self.only_gemini else "All")
        self.filter_btn.add_css_class("mode-btn")
        self.filter_btn.set_tooltip_text("Toggle: Gemini only / All models")
        self.filter_btn.connect("clicked", self._on_toggle_filter)
        header.append(self.filter_btn)

        self.refresh_btn = Gtk.Button(label="↻")
        self.refresh_btn.add_css_class("icon-btn")
        self.refresh_btn.set_tooltip_text("Refresh now (R)")
        self.refresh_btn.connect("clicked", lambda *_: self.trigger_refresh())
        header.append(self.refresh_btn)

        close_btn = Gtk.Button(label="✕")
        close_btn.add_css_class("icon-btn")
        close_btn.set_tooltip_text("Close (Q) · Alt+Space for Always on Top")
        close_btn.connect("clicked", lambda *_: self.close())
        header.append(close_btn)

        # Main dynamic content area
        self.content_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=7)
        root.append(self.content_box)

    def _setup_shortcuts(self) -> None:
        controller = Gtk.EventControllerKey()
        controller.connect("key-pressed", self._on_key_pressed)
        self.add_controller(controller)

    def _on_key_pressed(
        self,
        _controller: Gtk.EventControllerKey,
        keyval: int,
        _keycode: int,
        _state: Gdk.ModifierType,
    ) -> bool:
        if keyval in (Gdk.KEY_r, Gdk.KEY_R):
            self.trigger_refresh()
            return True
        if keyval in (Gdk.KEY_q, Gdk.KEY_Q):
            self.close()
            return True
        return False

    def _on_toggle_filter(self, _button: Gtk.Button) -> None:
        self.only_gemini = not self.only_gemini
        self.filter_btn.set_label("Gemini" if self.only_gemini else "All")
        save_config(self.only_gemini)
        if self._snapshot is not None:
            self._render_snapshot(self._snapshot)

    def _on_timer_refresh(self) -> bool:
        self.trigger_refresh()
        return True

    def _on_countdown_tick(self) -> bool:
        if self._snapshot is not None and self._snapshot.ok:
            self._render_snapshot(self._snapshot)
        return True

    def trigger_refresh(self) -> None:
        if self._loading:
            return
        self._loading = True
        self.refresh_btn.set_sensitive(False)
        self.refresh_btn.set_tooltip_text("Refreshing…")

        def worker() -> None:
            snapshot = (
                build_demo_snapshot()
                if self.demo
                else fetch_usage(agy_path=self.agy_path)
            )
            GLib.idle_add(self._on_refresh_done, snapshot)

        threading.Thread(target=worker, daemon=True).start()

    def _on_refresh_done(self, snapshot: UsageSnapshot) -> bool:
        self._loading = False
        self.refresh_btn.set_sensitive(True)
        self._snapshot = snapshot
        self._render_snapshot(snapshot)
        return False

    def _clear_content(self) -> None:
        child = self.content_box.get_first_child()
        while child is not None:
            nxt = child.get_next_sibling()
            self.content_box.remove(child)
            child = nxt

    def _render_snapshot(self, snapshot: UsageSnapshot) -> None:
        self._clear_content()

        if not snapshot.ok:
            err_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
            err_box.add_css_class("group-box")

            err_title = Gtk.Label(label=snapshot.error or "Failed to load usage")
            err_title.add_css_class("error-title")
            err_title.set_xalign(0.0)
            err_title.set_wrap(True)
            err_title.set_max_width_chars(30)
            err_box.append(err_title)

            if snapshot.error_hint:
                err_hint = Gtk.Label(label=snapshot.error_hint)
                err_hint.add_css_class("error-hint")
                err_hint.set_xalign(0.0)
                err_hint.set_wrap(True)
                err_hint.set_max_width_chars(32)
                err_hint.set_selectable(True)
                err_box.append(err_hint)

            self.content_box.append(err_box)
        else:
            visible_groups = filter_groups(snapshot.groups, only_gemini=self.only_gemini)
            if not visible_groups:
                empty_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
                empty_box.add_css_class("group-box")
                empty_lbl = Gtk.Label(label="No Gemini model group found")
                empty_lbl.add_css_class("error-hint")
                empty_lbl.set_xalign(0.0)
                empty_box.append(empty_lbl)
                self.content_box.append(empty_box)
            else:
                for group in visible_groups:
                    self.content_box.append(self._build_group_widget(group))

        # Shrink height cleanly when toggling between Gemini-only and all models
        self.set_default_size(270, 1)

        local_time = datetime.now().strftime("%H:%M:%S")
        self.refresh_btn.set_tooltip_text(
            f"Refresh now (R) · Updated {local_time} ({self.interval_seconds}s)"
        )

    def _build_group_widget(self, group: ModelGroupUsage) -> Gtk.Widget:
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=5)
        box.add_css_class("group-box")

        title = Gtk.Label(label=group.name)
        title.add_css_class("group-title")
        title.set_xalign(0.0)
        box.append(title)

        for bucket in group.buckets:
            box.append(self._build_bucket_row(bucket))

        return box

    def _build_bucket_row(self, bucket: UsageBucket) -> Gtk.Widget:
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=7)

        lbl = Gtk.Label(label=bucket.label)
        lbl.add_css_class("bucket-label")
        lbl.set_xalign(0.0)
        row.append(lbl)

        severity = _severity_class(bucket.used_fraction)
        fraction = bucket.remaining_fraction
        pct_value = bucket.remaining_percent

        bar = Gtk.ProgressBar()
        bar.set_fraction(max(0.0, min(1.0, fraction)))
        bar.set_hexpand(True)
        bar.set_valign(Gtk.Align.CENTER)
        bar.add_css_class("usage-bar")
        bar.add_css_class(f"level-{severity}")
        row.append(bar)

        pct = Gtk.Label(label=f"{pct_value:3.0f}%")
        pct.add_css_class("bucket-pct")
        pct.add_css_class(f"pct-{severity}")
        pct.set_xalign(1.0)
        row.append(pct)

        reset = Gtk.Label(label=bucket.format_countdown())
        reset.add_css_class("bucket-reset")
        reset.set_xalign(1.0)
        reset.set_tooltip_text(
            f"Remaining {bucket.remaining_percent:.1f}% · Used {bucket.used_percent:.1f}%"
        )
        row.append(reset)

        return row


class AgyUsageApplication(Gtk.Application):
    """GTK4 application wrapper."""

    def __init__(
        self,
        interval: int,
        demo: bool,
        agy_path: str | None,
        only_gemini: bool | None = None,
    ) -> None:
        super().__init__(
            application_id=APP_ID,
            flags=Gio.ApplicationFlags.NON_UNIQUE,
        )
        self.interval = interval
        self.demo = demo
        self.agy_path = agy_path
        self.only_gemini = only_gemini
        self._window: UsageWidgetWindow | None = None

    def do_activate(self) -> None:
        if self._window is None:
            provider = Gtk.CssProvider()
            provider.load_from_data(CSS.encode("utf-8"))
            display = Gdk.Display.get_default()
            if display is not None:
                Gtk.StyleContext.add_provider_for_display(
                    display,
                    provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION,
                )
            self._window = UsageWidgetWindow(
                app=self,
                interval_seconds=self.interval,
                demo=self.demo,
                agy_path=self.agy_path,
                only_gemini=self.only_gemini,
            )
        self._window.present()


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Compact GTK4 floating widget for Antigravity 5h & Weekly usage."
    )
    parser.add_argument(
        "--interval",
        type=int,
        default=60,
        help="Auto-refresh interval in seconds (default: 60, minimum: 15).",
    )
    parser.add_argument(
        "--demo",
        action="store_true",
        help="Preview the widget using mock usage data.",
    )
    parser.add_argument(
        "--agy-path",
        type=str,
        default=None,
        help="Explicit path to the `agy` CLI binary.",
    )
    filter_group = parser.add_mutually_exclusive_group()
    filter_group.add_argument(
        "--only-gemini",
        action="store_true",
        help="Only show Gemini model usage (hide Claude & GPT).",
    )
    filter_group.add_argument(
        "--all-models",
        action="store_true",
        help="Show all model groups (including Claude & GPT).",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    only_gemini: bool | None = None
    if args.only_gemini:
        only_gemini = True
    elif args.all_models:
        only_gemini = False
    app = AgyUsageApplication(
        interval=args.interval,
        demo=args.demo,
        agy_path=args.agy_path,
        only_gemini=only_gemini,
    )
    return app.run(None)


if __name__ == "__main__":
    raise SystemExit(main())
