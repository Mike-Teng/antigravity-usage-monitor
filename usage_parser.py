"""Fetcher and parser for `agy usage --json` output."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
from typing import Any


@dataclass(frozen=True)
class UsageBucket:
    """A single rate-limit window such as 5h or 7d (weekly)."""

    bucket_id: str
    label: str
    remaining_fraction: float  # 0.0 .. 1.0
    reset_time: datetime | None = None

    @property
    def used_fraction(self) -> float:
        return max(0.0, min(1.0, 1.0 - self.remaining_fraction))

    @property
    def used_percent(self) -> float:
        return self.used_fraction * 100.0

    @property
    def remaining_percent(self) -> float:
        return max(0.0, min(1.0, self.remaining_fraction)) * 100.0

    def format_countdown(self, now: datetime | None = None) -> str:
        """Format time until reset as a compact string like '2h15m' or '3d4h'."""
        if self.reset_time is None:
            return "--"
        if now is None:
            now = datetime.now(timezone.utc)
        delta_seconds = int((self.reset_time - now).total_seconds())
        if delta_seconds <= 0:
            return "Soon"
        minutes, _ = divmod(delta_seconds, 60)
        hours, minutes = divmod(minutes, 60)
        days, hours = divmod(hours, 24)
        if days > 0:
            return f"{days}d{hours}h"
        if hours > 0:
            return f"{hours}h{minutes:02d}m"
        return f"{max(1, minutes)}m"


@dataclass(frozen=True)
class ModelGroupUsage:
    """Usage buckets for one Antigravity model group."""

    group_id: str
    name: str
    buckets: list[UsageBucket] = field(default_factory=list)


@dataclass(frozen=True)
class UsageSnapshot:
    """Result of a single `agy usage --json` poll."""

    groups: list[ModelGroupUsage] = field(default_factory=list)
    fetched_at: datetime = field(default_factory=lambda: datetime.now(timezone.utc))
    error: str | None = None
    error_hint: str | None = None
    is_demo: bool = False

    @property
    def ok(self) -> bool:
        return self.error is None


def find_agy_binary() -> str | None:
    """Locate the `agy` CLI binary in PATH or standard user bin directories."""
    found = shutil.which("agy")
    if found:
        return found
    candidates = [
        Path.home() / ".local" / "bin" / "agy",
        Path("/usr/local/bin/agy"),
    ]
    for path in candidates:
        if path.is_file() and os.access(path, os.X_OK):
            return str(path)
    return None


def _parse_iso_datetime(value: Any) -> datetime | None:
    if not value or not isinstance(value, str):
        return None
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(text)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _normalize_bucket_label(bucket_id: str, limit_type: str) -> tuple[str, int]:
    """Return (display_label, sort_order) for a bucket."""
    key = f"{bucket_id} {limit_type}".lower()
    if "5h" in key or "5_h" in key or "5-h" in key or "session" in key:
        return ("5h", 0)
    if "7d" in key or "week" in key:
        return ("Weekly", 1)
    if "24h" in key or "1d" in key or "day" in key or "daily" in key:
        return ("Daily", 2)
    return (bucket_id or limit_type or "Quota", 9)


def _extract_remaining_fraction(raw: dict[str, Any]) -> float | None:
    if "remaining_fraction" in raw and raw["remaining_fraction"] is not None:
        return max(0.0, min(1.0, float(raw["remaining_fraction"])))
    if "remainingFraction" in raw and raw["remainingFraction"] is not None:
        return max(0.0, min(1.0, float(raw["remainingFraction"])))
    if "remaining_percent" in raw and raw["remaining_percent"] is not None:
        return max(0.0, min(1.0, float(raw["remaining_percent"]) / 100.0))
    if "used_fraction" in raw and raw["used_fraction"] is not None:
        return max(0.0, min(1.0, 1.0 - float(raw["used_fraction"])))
    if "used_percent" in raw and raw["used_percent"] is not None:
        return max(0.0, min(1.0, 1.0 - float(raw["used_percent"]) / 100.0))
    return None


def parse_usage_payload(payload: dict[str, Any], fetched_at: datetime | None = None) -> UsageSnapshot:
    """Parse JSON returned by `agy usage --json` into a UsageSnapshot."""
    now = fetched_at or datetime.now(timezone.utc)

    # Check top-level or command envelope status if present
    top_status = str(payload.get("status", "")).upper()
    if top_status and top_status != "SUCCESS":
        msg = payload.get("error") or payload.get("message") or f"agy returned status: {top_status}"
        return UsageSnapshot(
            fetched_at=now,
            error=str(msg),
            error_hint="Run `agy login` in a terminal to sign in with your Google account",
        )

    command = payload.get("command")
    if isinstance(command, dict):
        status = str(command.get("status", "")).upper()
        if status and status != "SUCCESS":
            msg = (
                command.get("error")
                or command.get("message")
                or f"agy returned status: {status}"
            )
            return UsageSnapshot(
                fetched_at=now,
                error=str(msg),
                error_hint="Run `agy login` in a terminal to sign in with your Google account",
            )
        data = command.get("data") if isinstance(command.get("data"), dict) else {}
    elif isinstance(payload.get("data"), dict):
        data = payload["data"]
    else:
        data = payload

    raw_groups = data.get("groups")
    if not isinstance(raw_groups, list):
        return UsageSnapshot(
            fetched_at=now,
            error="No usage groups found in output",
            error_hint="Run `agy usage --json` to verify CLI version (>= 1.5.22)",
        )

    groups: list[ModelGroupUsage] = []
    for raw_group in raw_groups:
        if not isinstance(raw_group, dict):
            continue
        group_id = str(raw_group.get("id") or "default")
        name = str(raw_group.get("name") or group_id)
        raw_buckets = raw_group.get("buckets")
        if not isinstance(raw_buckets, list):
            continue

        parsed_buckets: list[tuple[int, UsageBucket]] = []
        for raw_bucket in raw_buckets:
            if not isinstance(raw_bucket, dict):
                continue
            rem = _extract_remaining_fraction(raw_bucket)
            if rem is None:
                continue
            bid = str(raw_bucket.get("id") or "")
            ltype = str(
                raw_bucket.get("window")
                or raw_bucket.get("limit_type")
                or raw_bucket.get("limitType")
                or raw_bucket.get("name")
                or ""
            )
            label, order = _normalize_bucket_label(bid, ltype)
            reset_raw = (
                raw_bucket.get("reset_time")
                or raw_bucket.get("resetTime")
                or raw_bucket.get("reset_at")
            )
            reset_dt = _parse_iso_datetime(reset_raw)
            parsed_buckets.append(
                (
                    order,
                    UsageBucket(
                        bucket_id=bid or label.lower(),
                        label=label,
                        remaining_fraction=rem,
                        reset_time=reset_dt,
                    ),
                )
            )

        parsed_buckets.sort(key=lambda item: item[0])
        if parsed_buckets:
            groups.append(
                ModelGroupUsage(
                    group_id=group_id,
                    name=name,
                    buckets=[b for _, b in parsed_buckets],
                )
            )

    if not groups:
        return UsageSnapshot(
            fetched_at=now,
            error="No quota data returned for this account",
            error_hint="Note: Quota lookup is unavailable when using a raw API key",
        )

    return UsageSnapshot(groups=groups, fetched_at=now)


def filter_groups(
    groups: list[ModelGroupUsage],
    only_gemini: bool = False,
    keyword: str | None = None,
) -> list[ModelGroupUsage]:
    """Filter model groups by Gemini-only mode or an optional keyword."""
    if not only_gemini and not keyword:
        return list(groups)

    needle = (keyword or "gemini").strip().lower()
    matched = [
        group
        for group in groups
        if needle in group.group_id.lower() or needle in group.name.lower()
    ]
    return matched


def fetch_usage(timeout_seconds: int = 15, agy_path: str | None = None) -> UsageSnapshot:
    """Execute `agy usage --json` and parse its output."""
    now = datetime.now(timezone.utc)
    binary = agy_path or find_agy_binary()
    if not binary:
        return UsageSnapshot(
            fetched_at=now,
            error="agy CLI not found",
            error_hint="Install: curl -fsSL https://antigravity.google/cli/install.sh | bash",
        )

    try:
        proc = subprocess.run(
            [binary, "usage", "--json"],
            capture_output=True,
            text=True,
            timeout=timeout_seconds,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return UsageSnapshot(
            fetched_at=now,
            error=f"Request timed out (>{timeout_seconds}s)",
            error_hint="Check your network connection and refresh",
        )
    except OSError as exc:
        return UsageSnapshot(
            fetched_at=now,
            error=f"Failed to launch agy: {exc}",
            error_hint="Check that ~/.local/bin/agy is executable",
        )

    stdout = (proc.stdout or "").strip()
    stderr = (proc.stderr or "").strip()

    if proc.returncode != 0 and not stdout:
        short_err = stderr.splitlines()[-1] if stderr else f"Exit code {proc.returncode}"
        return UsageSnapshot(
            fetched_at=now,
            error=short_err,
            error_hint="Run `agy` in a terminal to sign in first",
        )

    try:
        payload = json.loads(stdout)
    except json.JSONDecodeError:
        return UsageSnapshot(
            fetched_at=now,
            error="Failed to parse JSON from agy",
            error_hint=stderr.splitlines()[-1] if stderr else "Run `agy usage --json` in a terminal to inspect",
        )

    if not isinstance(payload, dict):
        return UsageSnapshot(
            fetched_at=now,
            error="Unexpected output format from agy",
            error_hint="Please update agy CLI to the latest version",
        )

    return parse_usage_payload(payload, fetched_at=now)


def build_demo_snapshot() -> UsageSnapshot:
    """Return realistic mock data for previewing the widget UI."""
    now = datetime.now(timezone.utc)
    from datetime import timedelta

    return UsageSnapshot(
        fetched_at=now,
        is_demo=True,
        groups=[
            ModelGroupUsage(
                group_id="gemini",
                name="Gemini Models",
                buckets=[
                    UsageBucket(
                        bucket_id="5h",
                        label="5h",
                        remaining_fraction=0.68,
                        reset_time=now + timedelta(hours=2, minutes=18),
                    ),
                    UsageBucket(
                        bucket_id="7d",
                        label="Weekly",
                        remaining_fraction=0.84,
                        reset_time=now + timedelta(days=3, hours=11),
                    ),
                ],
            ),
            ModelGroupUsage(
                group_id="claude_gpt",
                name="Claude & GPT",
                buckets=[
                    UsageBucket(
                        bucket_id="5h",
                        label="5h",
                        remaining_fraction=0.22,
                        reset_time=now + timedelta(hours=1, minutes=5),
                    ),
                    UsageBucket(
                        bucket_id="7d",
                        label="Weekly",
                        remaining_fraction=0.51,
                        reset_time=now + timedelta(days=4, hours=6),
                    ),
                ],
            ),
        ],
    )
