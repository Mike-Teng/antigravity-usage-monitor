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

BASE_WIDTH = 340
MIN_SCALE = 0.70
MAX_SCALE = 2.50
RESIZE_MARGIN = 8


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


_EDGE_CURSORS: dict[Gdk.SurfaceEdge, str] = {
    Gdk.SurfaceEdge.NORTH_WEST: "nwse-resize",
    Gdk.SurfaceEdge.SOUTH_EAST: "nwse-resize",
    Gdk.SurfaceEdge.NORTH_EAST: "nesw-resize",
    Gdk.SurfaceEdge.SOUTH_WEST: "nesw-resize",
    Gdk.SurfaceEdge.WEST: "ew-resize",
    Gdk.SurfaceEdge.EAST: "ew-resize",
    Gdk.SurfaceEdge.NORTH: "ns-resize",
    Gdk.SurfaceEdge.SOUTH: "ns-resize",
}


def _detect_resize_edge(
    x: float,
    y: float,
    width: int,
    height: int,
    margin: int = RESIZE_MARGIN,
) -> Gdk.SurfaceEdge | None:
    """Return the window resize edge/corner under (x, y), or None if inside."""
    if width <= 0 or height <= 0:
        return None
    left = x < margin
    right = x >= width - margin
    top = y < margin
    bottom = y >= height - margin
    if top and left:
        return Gdk.SurfaceEdge.NORTH_WEST
    if top and right:
        return Gdk.SurfaceEdge.NORTH_EAST
    if bottom and left:
        return Gdk.SurfaceEdge.SOUTH_WEST
    if bottom and right:
        return Gdk.SurfaceEdge.SOUTH_EAST
    if left:
        return Gdk.SurfaceEdge.WEST
    if right:
        return Gdk.SurfaceEdge.EAST
    if top:
        return Gdk.SurfaceEdge.NORTH
    if bottom:
        return Gdk.SurfaceEdge.SOUTH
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
        self._aspect_ratio: float | None = None
        self._syncing_size = False
        self._resize_timer_id: int | None = None
        self._last_resize_edge: Gdk.SurfaceEdge | None = None
        self._loading = False
        self._snapshot: UsageSnapshot | None = None

        self.set_decorated(False)
        self.set_resizable(True)
        self.set_default_size(round(BASE_WIDTH * self.scale), 1)
        self.set_icon_name(APP_ID)
        self.add_css_class("agy-widget")

        self._apply_css_scale(self.scale)
        self._build_ui()
        self._setup_shortcuts()
        self._setup_resize_handles()

        self.connect("notify::default-width", self._on_default_size_changed)
        self.connect("notify::default-height", self._on_default_size_changed)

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
            "Close (Q) · Drag edges to resize (+/- zoom, 0 reset) · Alt+Space Pin"
        )
        close_btn.connect("clicked", lambda *_: self.close())
        self.header_box.append(close_btn)

        # Main dynamic content area
        self.content_box = Gtk.Box(
            orientation=Gtk.Orientation.VERTICAL, spacing=self._scaled_px(7)
        )
        self.root_box.append(self.content_box)

    def _setup_resize_handles(self) -> None:
        motion = Gtk.EventControllerMotion()
        motion.connect("motion", self._on_pointer_motion)
        motion.connect("leave", self._on_pointer_leave)
        self.add_controller(motion)

        click = Gtk.GestureClick()
        click.set_button(1)
        click.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        click.connect("pressed", self._on_resize_press)
        self.add_controller(click)

    def _on_pointer_motion(
        self, _controller: Gtk.EventControllerMotion, x: float, y: float
    ) -> None:
        edge = _detect_resize_edge(x, y, self.get_width(), self.get_height())
        if edge is None:
            self.set_cursor(None)
        else:
            self.set_cursor(Gdk.Cursor.new_from_name(_EDGE_CURSORS[edge], None))

    def _on_pointer_leave(self, _controller: Gtk.EventControllerMotion) -> None:
        self.set_cursor(None)

    def _on_resize_press(
        self, gesture: Gtk.GestureClick, _n_press: int, x: float, y: float
    ) -> None:
        edge = _detect_resize_edge(x, y, self.get_width(), self.get_height())
        if edge is None:
            return
        surface = self.get_surface()
        if not isinstance(surface, Gdk.Toplevel):
            return
        self._last_resize_edge = edge
        event = gesture.get_last_event(gesture.get_current_sequence())
        device = event.get_device() if event is not None else None
        timestamp = event.get_time() if event is not None else Gdk.CURRENT_TIME
        surface.begin_resize(edge, device, 1, x, y, timestamp)
        gesture.set_state(Gtk.EventSequenceState.CLAIMED)

    def _on_default_size_changed(self, *_args: object) -> None:
        if self._syncing_size:
            return
        if self._resize_timer_id is not None:
            GLib.source_remove(self._resize_timer_id)
        self._resize_timer_id = GLib.timeout_add(30, self._apply_locked_resize)

    def _apply_locked_resize(self) -> bool:
        self._resize_timer_id = None
        if self._syncing_size:
            return False

        w = self.get_width()
        h = self.get_height()
        if w <= 0 or h <= 0:
            return False

        if (
            self._last_resize_edge in (Gdk.SurfaceEdge.NORTH, Gdk.SurfaceEdge.SOUTH)
            and self._aspect_ratio
        ):
            new_scale = _clamp_scale((h * self._aspect_ratio) / BASE_WIDTH)
        else:
            new_scale = _clamp_scale(w / BASE_WIDTH)

        self._set_scale(new_scale, persist=True)
        return False

    def _record_aspect_ratio(self) -> bool:
        w = self.get_width()
        h = self.get_height()
        if w > 0 and h > 0:
            self._aspect_ratio = w / h
        return False

    def _set_scale(self, scale: float, persist: bool = False) -> None:
        new_scale = _clamp_scale(scale)
        scale_changed = abs(new_scale - self.scale) >= 0.005
        self.scale = new_scale

        if scale_changed:
            self._apply_css_scale(self.scale)
            self.root_box.set_spacing(self._scaled_px(8))
            self.header_box.set_spacing(self._scaled_px(6))
            self.content_box.set_spacing(self._scaled_px(7))
            if self._snapshot is not None:
                self._render_snapshot(self._snapshot, reset_aspect=False)

        target_w = round(BASE_WIDTH * self.scale)
        target_h = (
            round(target_w / self._aspect_ratio)
            if self._aspect_ratio and self._aspect_ratio > 0
            else 1
        )
        self._syncing_size = True
        self.set_default_size(target_w, target_h)
        GLib.idle_add(self._finish_size_sync)

        if persist:
            save_config(self.only_gemini, self.scale)

    def _finish_size_sync(self) -> bool:
        self._syncing_size = False
        return False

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
            self._render_snapshot(self._snapshot, reset_aspect=True)

    def _on_timer_refresh(self) -> bool:
        self.trigger_refresh()
        return True

    def _on_countdown_tick(self) -> bool:
        if self._snapshot is not None and self._snapshot.ok:
            self._render_snapshot(self._snapshot, reset_aspect=False)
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
        first_load = self._snapshot is None
        self._snapshot = snapshot
        self._render_snapshot(snapshot, reset_aspect=first_load)
        return False

    def _clear_content(self) -> None:
        child = self.content_box.get_first_child()
        while child is not None:
            nxt = child.get_next_sibling()
            self.content_box.remove(child)
            child = nxt

    def _render_snapshot(
        self, snapshot: UsageSnapshot, reset_aspect: bool = True
    ) -> None:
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

        if reset_aspect:
            self._syncing_size = True
            self.set_default_size(round(BASE_WIDTH * self.scale), 1)
            GLib.idle_add(self._finish_size_sync)
            GLib.timeout_add(60, self._record_aspect_ratio)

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
