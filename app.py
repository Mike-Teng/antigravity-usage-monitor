#!/usr/bin/env python3
"""Compact floating GTK4 widget for monitoring Antigravity 5h & Weekly usage."""

from __future__ import annotations

import argparse
from datetime import datetime
import json
from pathlib import Path
import shutil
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
VERSION = "1.0.0"
CONFIG_PATH = Path.home() / ".config" / "agy-usage-widget" / "config.json"
AUTOSTART_DIR = Path.home() / ".config" / "autostart"
AUTOSTART_FILE = AUTOSTART_DIR / f"{APP_ID}.desktop"

BASE_WIDTH = 340
MIN_SCALE = 0.75
MAX_SCALE = 2.50
RESIZE_MARGIN = 12


def _clamp_scale(value: float) -> float:
    return max(MIN_SCALE, min(MAX_SCALE, float(value)))


def load_config() -> dict[str, object]:
    """Load persisted widget preferences."""
    defaults: dict[str, object] = {"only_gemini": True, "scale": 1.0}
    try:
        data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            if isinstance(data.get("only_gemini"), bool):
                defaults["only_gemini"] = data["only_gemini"]
            if isinstance(data.get("scale"), (int, float)):
                defaults["scale"] = _clamp_scale(data["scale"])
    except (OSError, json.JSONDecodeError):
        pass
    return defaults


def save_config(only_gemini: bool, scale: float = 1.0) -> None:
    """Persist widget preferences to ~/.config/agy-usage-widget/config.json."""
    try:
        CONFIG_PATH.parent.mkdir(parents=True, exist_ok=True)
        CONFIG_PATH.write_text(
            json.dumps(
                {"only_gemini": only_gemini, "scale": round(_clamp_scale(scale), 3)},
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )
    except OSError:
        pass


def build_css(scale: float = 1.0) -> str:
    """Build GTK4 CSS scaled proportionally by `scale`."""
    s = _clamp_scale(scale)

    def px(val: float, minimum: float = 1.0) -> str:
        return f"{max(minimum, val * s):.1f}px"

    return f"""
window.agy-widget {{
    background-color: rgba(24, 26, 32, 0.94);
    color: #e8ecf2;
    border-radius: {px(12)};
    border: 1px solid rgba(255, 255, 255, 0.10);
}}

.card-root {{
    padding: {px(10)} {px(12)} {px(10)} {px(12)};
}}

.header-title {{
    font-weight: 700;
    font-size: {px(12, 8)};
    letter-spacing: {px(0.4, 0.1)};
    color: #f3f6fb;
}}

.demo-badge {{
    font-size: {px(10, 7)};
    font-weight: 700;
    padding: {px(1)} {px(6)};
    border-radius: 999px;
    background-color: rgba(96, 165, 250, 0.22);
    color: #93c5fd;
}}

button.icon-btn {{
    min-width: {px(22, 14)};
    min-height: {px(22, 14)};
    padding: 0 {px(5)};
    border-radius: {px(6)};
    background: transparent;
    color: #9aa4b2;
    border: none;
    box-shadow: none;
    font-size: {px(12, 8)};
}}

button.icon-btn:hover {{
    background-color: rgba(255, 255, 255, 0.10);
    color: #ffffff;
}}

button.mode-btn {{
    min-height: {px(20, 14)};
    padding: {px(1)} {px(7)};
    border-radius: {px(6)};
    background-color: rgba(255, 255, 255, 0.07);
    color: #cbd5e1;
    border: none;
    box-shadow: none;
    font-size: {px(10, 7)};
    font-weight: 600;
}}

button.mode-btn:hover {{
    background-color: rgba(255, 255, 255, 0.14);
    color: #ffffff;
}}

.group-box {{
    background-color: rgba(255, 255, 255, 0.04);
    border-radius: {px(8)};
    padding: {px(7)} {px(9)};
    border: 1px solid rgba(255, 255, 255, 0.05);
}}

.group-title {{
    font-size: {px(11, 8)};
    font-weight: 600;
    color: #9aa4b2;
}}

.bucket-label {{
    font-size: {px(11, 8)};
    font-weight: 700;
    color: #dbe3ee;
    min-width: {px(44, 28)};
}}

.bucket-pct {{
    font-size: {px(11, 8)};
    font-weight: 700;
    font-family: monospace;
    min-width: {px(34, 22)};
}}

.bucket-reset {{
    font-size: {px(10, 7)};
    font-family: monospace;
    color: #8b95a5;
    min-width: {px(48, 30)};
}}

progressbar.usage-bar trough {{
    min-height: {px(7, 4)};
    border-radius: {px(4, 2)};
    background-color: rgba(255, 255, 255, 0.10);
}}

progressbar.usage-bar progress {{
    min-height: {px(7, 4)};
    border-radius: {px(4, 2)};
}}

progressbar.level-ok progress {{
    background-color: #34d399;
}}

progressbar.level-warn progress {{
    background-color: #fbbf24;
}}

progressbar.level-crit progress {{
    background-color: #f87171;
}}

.pct-ok {{
    color: #34d399;
}}

.pct-warn {{
    color: #fbbf24;
}}

.pct-crit {{
    color: #f87171;
}}

.error-title {{
    font-size: {px(12, 8)};
    font-weight: 600;
    color: #fca5a5;
}}

.error-hint {{
    font-size: {px(10, 7)};
    color: #9aa4b2;
}}

.footer-text {{
    font-size: {px(10, 7)};
    color: #6b7688;
}}
"""


CSS = build_css(1.0)


def _severity_class(used_fraction: float) -> str:
    if used_fraction >= 0.85:
        return "crit"
    if used_fraction >= 0.60:
        return "warn"
    return "ok"


_EDGE_CURSORS: dict[str, str] = {
    "se": "nwse-resize",
    "e": "ew-resize",
    "s": "ns-resize",
}


def _detect_resize_edge(
    x: float,
    y: float,
    width: int,
    height: int,
    header_height: int = 36,
    margin: int = RESIZE_MARGIN,
) -> str | None:
    """Return 'se', 'e', or 's' if (x, y) is in a resize zone, else None.

    Only right edge (below header), bottom edge, and bottom-right corner trigger
    resizing so header buttons (like Close) remain unobstructed and Wayland
    top-left anchoring stays smooth.
    """
    if width <= 0 or height <= 0:
        return None
    right = x >= width - margin
    bottom = y >= height - margin
    if right and bottom:
        return "se"
    if bottom:
        return "s"
    if right and y >= header_height:
        return "e"
    return None


class UsageWidgetWindow(Gtk.ApplicationWindow):
    """Frameless-style compact floating window displaying Antigravity quotas."""

    def __init__(
        self,
        app: Gtk.Application,
        interval_seconds: int = 60,
        demo: bool = False,
        agy_path: str | None = None,
        only_gemini: bool | None = None,
        css_provider: Gtk.CssProvider | None = None,
    ) -> None:
        super().__init__(application=app, title="Antigravity Usage")
        self.interval_seconds = max(15, interval_seconds)
        self.demo = demo
        self.agy_path = agy_path
        self._css_provider = css_provider

        prefs = load_config()
        self.only_gemini = (
            bool(prefs["only_gemini"]) if only_gemini is None else only_gemini
        )
        self.scale = _clamp_scale(float(prefs["scale"]))
        self._drag_edge: str | None = None
        self._drag_start_scale: float = self.scale
        self._drag_start_w: int = BASE_WIDTH
        self._drag_start_h: int = 115
        self._loading = False
        self._snapshot: UsageSnapshot | None = None

        self.set_decorated(False)
        self.set_resizable(False)
        self.set_default_size(round(BASE_WIDTH * self.scale), -1)
        self.set_icon_name(APP_ID)
        self.add_css_class("agy-widget")

        self._apply_css_scale(self.scale)
        self._build_ui()
        self._setup_shortcuts()
        self._setup_resize_handles()

        # Initial load + periodic refresh
        self.trigger_refresh()
        GLib.timeout_add_seconds(self.interval_seconds, self._on_timer_refresh)
        GLib.timeout_add_seconds(30, self._on_countdown_tick)

    def _scaled_px(self, base: float, minimum: int = 1) -> int:
        return max(minimum, round(base * self.scale))

    def _apply_css_scale(self, scale: float) -> None:
        if self._css_provider is not None:
            self._css_provider.load_from_data(build_css(scale).encode("utf-8"))

    def _build_ui(self) -> None:
        self.root_box = Gtk.Box(
            orientation=Gtk.Orientation.VERTICAL, spacing=self._scaled_px(8)
        )
        self.root_box.add_css_class("card-root")
        self.set_child(self.root_box)

        # Draggable header bar via Gtk.WindowHandle
        handle = Gtk.WindowHandle()
        self.header_box = Gtk.Box(
            orientation=Gtk.Orientation.HORIZONTAL, spacing=self._scaled_px(6)
        )
        handle.set_child(self.header_box)
        self.root_box.append(handle)

        title = Gtk.Label(label="Antigravity")
        title.add_css_class("header-title")
        title.set_xalign(0.0)
        self.header_box.append(title)

        if self.demo:
            badge = Gtk.Label(label="DEMO")
            badge.add_css_class("demo-badge")
            self.header_box.append(badge)

        spacer = Gtk.Box()
        spacer.set_hexpand(True)
        self.header_box.append(spacer)

        self.filter_btn = Gtk.Button(label="Gemini" if self.only_gemini else "All")
        self.filter_btn.add_css_class("mode-btn")
        self.filter_btn.set_tooltip_text("Toggle: Gemini only / All models")
        self.filter_btn.connect("clicked", self._on_toggle_filter)
        self.header_box.append(self.filter_btn)

        self.refresh_btn = Gtk.Button(label="↻")
        self.refresh_btn.add_css_class("icon-btn")
        self.refresh_btn.set_tooltip_text("Refresh now (R)")
        self.refresh_btn.connect("clicked", lambda *_: self.trigger_refresh())
        self.header_box.append(self.refresh_btn)

        close_btn = Gtk.Button(label="✕")
        close_btn.add_css_class("icon-btn")
        close_btn.set_tooltip_text(
            "Close (Q) · Drag right/bottom edge to resize (+/- zoom, 0 reset)"
        )
        close_btn.connect("clicked", lambda *_: self.close())
        self.header_box.append(close_btn)

        # Main dynamic content area
        self.content_box = Gtk.Box(
            orientation=Gtk.Orientation.VERTICAL, spacing=self._scaled_px(7)
        )
        self.root_box.append(self.content_box)

    def _header_height(self) -> int:
        return max(32, self.header_box.get_height() + self._scaled_px(12))

    def _setup_resize_handles(self) -> None:
        motion = Gtk.EventControllerMotion()
        motion.connect("motion", self._on_pointer_motion)
        motion.connect("leave", self._on_pointer_leave)
        self.add_controller(motion)

        drag = Gtk.GestureDrag()
        drag.set_button(1)
        drag.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        drag.connect("drag-begin", self._on_drag_begin)
        drag.connect("drag-update", self._on_drag_update)
        drag.connect("drag-end", self._on_drag_end)
        self.add_controller(drag)

    def _on_pointer_motion(
        self, _controller: Gtk.EventControllerMotion, x: float, y: float
    ) -> None:
        if self._drag_edge is not None:
            return
        edge = _detect_resize_edge(
            x, y, self.get_width(), self.get_height(), self._header_height()
        )
        if edge is None:
            self.set_cursor(None)
        else:
            self.set_cursor(Gdk.Cursor.new_from_name(_EDGE_CURSORS[edge], None))

    def _on_pointer_leave(self, _controller: Gtk.EventControllerMotion) -> None:
        if self._drag_edge is None:
            self.set_cursor(None)

    def _on_drag_begin(
        self, gesture: Gtk.GestureDrag, start_x: float, start_y: float
    ) -> None:
        edge = _detect_resize_edge(
            start_x,
            start_y,
            self.get_width(),
            self.get_height(),
            self._header_height(),
        )
        if edge is None:
            self._drag_edge = None
            return
        self._drag_edge = edge
        self._drag_start_scale = self.scale
        self._drag_start_w = max(1, self.get_width())
        self._drag_start_h = max(1, self.get_height())
        gesture.set_state(Gtk.EventSequenceState.CLAIMED)

    def _on_drag_update(
        self, _gesture: Gtk.GestureDrag, offset_x: float, offset_y: float
    ) -> None:
        if self._drag_edge is None:
            return
        if self._drag_edge == "e":
            ratio = (self._drag_start_w + offset_x) / self._drag_start_w
        elif self._drag_edge == "s":
            ratio = (self._drag_start_h + offset_y) / self._drag_start_h
        else:  # "se" corner: smooth average of horizontal & vertical ratios
            rx = (self._drag_start_w + offset_x) / self._drag_start_w
            ry = (self._drag_start_h + offset_y) / self._drag_start_h
            ratio = 0.5 * (rx + ry)

        new_scale = _clamp_scale(self._drag_start_scale * ratio)
        if abs(new_scale - self.scale) >= 0.015:
            self._set_scale(new_scale, persist=False)

    def _on_drag_end(
        self, _gesture: Gtk.GestureDrag, _offset_x: float, _offset_y: float
    ) -> None:
        if self._drag_edge is not None:
            self._drag_edge = None
            self.set_cursor(None)
            save_config(self.only_gemini, self.scale)

    def _update_layout_spacings(self) -> None:
        self.root_box.set_spacing(self._scaled_px(8))
        self.header_box.set_spacing(self._scaled_px(6))
        self.content_box.set_spacing(self._scaled_px(7))
        group_child = self.content_box.get_first_child()
        while group_child is not None:
            if isinstance(group_child, Gtk.Box):
                group_child.set_spacing(self._scaled_px(5))
                row_child = group_child.get_first_child()
                while row_child is not None:
                    if isinstance(row_child, Gtk.Box):
                        row_child.set_spacing(self._scaled_px(7))
                    row_child = row_child.get_next_sibling()
            group_child = group_child.get_next_sibling()

    def _set_scale(self, scale: float, persist: bool = False) -> None:
        new_scale = _clamp_scale(scale)
        self.scale = new_scale
        self._apply_css_scale(self.scale)
        self._update_layout_spacings()
        self.set_default_size(round(BASE_WIDTH * self.scale), -1)
        if persist:
            save_config(self.only_gemini, self.scale)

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
        if keyval in (Gdk.KEY_plus, Gdk.KEY_equal, Gdk.KEY_KP_Add):
            self._set_scale(self.scale + 0.1, persist=True)
            return True
        if keyval in (Gdk.KEY_minus, Gdk.KEY_KP_Subtract):
            self._set_scale(self.scale - 0.1, persist=True)
            return True
        if keyval in (Gdk.KEY_0, Gdk.KEY_KP_0):
            self._set_scale(1.0, persist=True)
            return True
        return False

    def _on_toggle_filter(self, _button: Gtk.Button) -> None:
        self.only_gemini = not self.only_gemini
        self.filter_btn.set_label("Gemini" if self.only_gemini else "All")
        save_config(self.only_gemini, self.scale)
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
            err_box = Gtk.Box(
                orientation=Gtk.Orientation.VERTICAL, spacing=self._scaled_px(4)
            )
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
                empty_box = Gtk.Box(
                    orientation=Gtk.Orientation.VERTICAL, spacing=self._scaled_px(4)
                )
                empty_box.add_css_class("group-box")
                empty_lbl = Gtk.Label(label="No Gemini model group found")
                empty_lbl.add_css_class("error-hint")
                empty_lbl.set_xalign(0.0)
                empty_box.append(empty_lbl)
                self.content_box.append(empty_box)
            else:
                for group in visible_groups:
                    self.content_box.append(self._build_group_widget(group))

        self.set_default_size(round(BASE_WIDTH * self.scale), -1)

        local_time = datetime.now().strftime("%H:%M:%S")
        self.refresh_btn.set_tooltip_text(
            f"Refresh now (R) · Updated {local_time} ({self.interval_seconds}s)"
        )

    def _build_group_widget(self, group: ModelGroupUsage) -> Gtk.Widget:
        box = Gtk.Box(
            orientation=Gtk.Orientation.VERTICAL, spacing=self._scaled_px(5)
        )
        box.add_css_class("group-box")

        title = Gtk.Label(label=group.name)
        title.add_css_class("group-title")
        title.set_xalign(0.0)
        box.append(title)

        for bucket in group.buckets:
            box.append(self._build_bucket_row(bucket))

        return box

    def _build_bucket_row(self, bucket: UsageBucket) -> Gtk.Widget:
        row = Gtk.Box(
            orientation=Gtk.Orientation.HORIZONTAL, spacing=self._scaled_px(7)
        )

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
                css_provider=provider,
            )
        self._window.present()


def configure_autostart(enable: bool) -> int:
    """Enable or disable desktop autostart for the current user."""
    if enable:
        AUTOSTART_DIR.mkdir(parents=True, exist_ok=True)
        cmd = shutil.which("agy-usage-widget") or f"python3 {Path(__file__).resolve()}"
        desktop_entry = (
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=Antigravity Usage\n"
            "Comment=Compact floating widget for Antigravity 5h & Weekly usage\n"
            f"Exec={cmd}\n"
            f"Icon={APP_ID}\n"
            "Terminal=false\n"
            "Categories=Utility;\n"
            f"StartupWMClass={APP_ID}\n"
        )
        AUTOSTART_FILE.write_text(desktop_entry, encoding="utf-8")
        print(f"Autostart enabled: {AUTOSTART_FILE}")
        return 0

    removed = False
    for path in (AUTOSTART_FILE, AUTOSTART_DIR / "agy-usage-widget.desktop"):
        if path.exists():
            path.unlink()
            print(f"Autostart disabled (removed {path})")
            removed = True
    if not removed:
        print("Autostart is already disabled.")
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="agy-usage-widget",
        description="Compact GTK4 floating widget for Antigravity 5h & Weekly usage.",
    )
    parser.add_argument(
        "--version",
        action="version",
        version=f"%(prog)s {VERSION}",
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
    parser.add_argument(
        "--autostart",
        choices=("on", "off"),
        default=None,
        help="Enable or disable autostart on desktop login, then exit.",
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
    if args.autostart is not None:
        return configure_autostart(args.autostart == "on")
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
