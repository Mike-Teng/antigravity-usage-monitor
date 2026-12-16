"""Unit tests for usage_parser."""

from datetime import datetime, timedelta, timezone
import unittest

from usage_parser import (
    UsageBucket,
    build_demo_snapshot,
    fetch_usage,
    filter_groups,
    parse_usage_payload,
)


class UsageParserTests(unittest.TestCase):
    def test_parse_standard_agy_usage_json(self) -> None:
        now = datetime(2026, 12, 15, 13, 0, 0, tzinfo=timezone.utc)
        payload = {
            "command": {
                "name": "usage",
                "status": "SUCCESS",
                "data": {
                    "groups": [
                        {
                            "id": "gemini",
                            "name": "Gemini Models (Flash & Pro)",
                            "buckets": [
                                {
                                    "id": "7d",
                                    "limit_type": "rolling_7d",
                                    "remaining_fraction": 0.921,
                                    "reset_time": "2026-12-18T17:00:00Z",
                                },
                                {
                                    "id": "5h",
                                    "limit_type": "rolling_5h",
                                    "remaining_fraction": 0.854,
                                    "reset_time": "2026-12-15T15:15:00Z",
                                },
                            ],
                        }
                    ]
                },
            }
        }
        snap = parse_usage_payload(payload, fetched_at=now)
        self.assertTrue(snap.ok)
        self.assertEqual(len(snap.groups), 1)
        group = snap.groups[0]
        self.assertEqual(group.name, "Gemini Models (Flash & Pro)")
        # Should be sorted: 5h first, Weekly second
        self.assertEqual([b.label for b in group.buckets], ["5h", "Weekly"])
        self.assertAlmostEqual(group.buckets[0].used_percent, 14.6, places=1)
        self.assertEqual(group.buckets[0].format_countdown(now), "2h15m")
        self.assertEqual(group.buckets[1].format_countdown(now), "3d4h")

    def test_parse_error_status(self) -> None:
        payload = {
            "command": {
                "name": "usage",
                "status": "ERROR",
                "error": "Not authenticated",
            }
        }
        snap = parse_usage_payload(payload)
        self.assertFalse(snap.ok)
        self.assertIn("Not authenticated", snap.error or "")

    def test_missing_agy_binary(self) -> None:
        snap = fetch_usage(agy_path="/nonexistent/path/to/agy")
        self.assertFalse(snap.ok)
        self.assertIsNotNone(snap.error)

    def test_countdown_edge_cases(self) -> None:
        now = datetime(2026, 12, 15, 13, 0, 0, tzinfo=timezone.utc)
        b_soon = UsageBucket("5h", "5h", 0.5, reset_time=now - timedelta(seconds=5))
        self.assertEqual(b_soon.format_countdown(now), "Soon")
        b_mins = UsageBucket("5h", "5h", 0.5, reset_time=now + timedelta(minutes=12))
        self.assertEqual(b_mins.format_countdown(now), "12m")

    def test_demo_snapshot(self) -> None:
        snap = build_demo_snapshot()
        self.assertTrue(snap.ok)
        self.assertTrue(snap.is_demo)
        self.assertGreaterEqual(len(snap.groups), 2)

    def test_filter_groups_only_gemini(self) -> None:
        snap = build_demo_snapshot()
        gemini_only = filter_groups(snap.groups, only_gemini=True)
        self.assertEqual(len(gemini_only), 1)
        self.assertEqual(gemini_only[0].group_id, "gemini")

        all_groups = filter_groups(snap.groups, only_gemini=False)
        self.assertEqual(len(all_groups), len(snap.groups))

    def test_parse_live_v1531_payload(self) -> None:
        now = datetime(2026, 12, 16, 1, 26, 0, tzinfo=timezone.utc)
        payload = {
            "status": "SUCCESS",
            "command": {
                "name": "usage",
                "data": {
                    "groups": [
                        {
                            "name": "Gemini Models",
                            "buckets": [
                                {
                                    "id": "gemini-weekly",
                                    "name": "Weekly Limit Remaining",
                                    "window": "weekly",
                                    "remaining_fraction": 0.881,
                                    "reset_time": "2026-12-21T06:47:34Z",
                                },
                                {
                                    "id": "gemini-5h",
                                    "name": "Five Hour Limit Remaining",
                                    "window": "5h",
                                    "remaining_fraction": 0.982,
                                    "reset_time": "2026-12-16T06:25:09Z",
                                },
                            ],
                        },
                        {
                            "name": "Claude and GPT models",
                            "buckets": [
                                {
                                    "id": "3p-weekly",
                                    "name": "Weekly Limit Remaining",
                                    "window": "weekly",
                                    "remaining_fraction": 1,
                                }
                            ],
                        },
                    ]
                },
            },
        }
        snap = parse_usage_payload(payload, fetched_at=now)
        self.assertTrue(snap.ok)
        gemini = filter_groups(snap.groups, only_gemini=True)
        self.assertEqual(len(gemini), 1)
        self.assertEqual([b.label for b in gemini[0].buckets], ["5h", "Weekly"])
        self.assertAlmostEqual(gemini[0].buckets[0].used_percent, 1.8, places=1)
        self.assertAlmostEqual(gemini[0].buckets[1].used_percent, 11.9, places=1)


if __name__ == "__main__":
    unittest.main()
