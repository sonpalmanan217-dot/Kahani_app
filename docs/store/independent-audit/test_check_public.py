"""Read-only, offline fixtures for the release checker."""
import io
import json
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

import check_public as checker


def catalog():
    episodes = [
        dict(id=f"part-{n}", series_id="regular", episode_number=n, access="free", media="hls", publish_at="2025-01-01T00:00:00Z")
        for n in range(1, 6)
    ]
    episodes[1]["app_code"] = "K482"
    return {
        "genres": [{"id": "drama"}],
        "series": [{"id": "regular"}],
        "episodes": episodes,
        "shorts": [dict(id="short", series_id="regular", episode_id="part-2", media="legacy", publish_at="2025-02-01T00:00:00Z")],
    }


class PublicReadinessTest(unittest.TestCase):
    def checks(self, data):
        with redirect_stdout(io.StringIO()):
            return checker.catalog_checks(data)

    def test_synthetic_review_story(self):
        self.assertTrue(all(self.checks(catalog()).values()))

    def test_empty_feed_does_not_pass(self):
        checks = self.checks({k: [] for k in catalog()})
        self.assertFalse(checks["Free playback candidate on both stores"])
        self.assertFalse(checks["Shorts in a regular series"])

    def test_bad_duplicate_and_paid_codes_do_not_pass(self):
        for code in ("K1", "K123456", "K９９", "", None):
            feed = catalog()
            feed["episodes"][1]["app_code"] = code
            self.assertFalse(self.checks(feed)["Free reviewer code for current notes"])
        for target in (0, 2, -1):
            feed = catalog()
            feed["episodes"][target]["app_code"] = "K482"
            self.assertFalse(self.checks(feed)["Free reviewer code for current notes"])

    def test_bad_media_missing_dates_and_old_restrictions(self):
        for field, value in [("media", None), ("media", "none"), ("access", "ad"),
                             ("access", "premium"), ("access", None), ("series_id", "unknown"),
                             ("publish_at", "2999-01-01T00:00:00Z"), ("publish_at", "not a timestamp")]:
            feed = catalog()
            feed["episodes"][1][field] = value
            checks = self.checks(feed)
            self.assertFalse(checks["Free reviewer code for current notes"])
            self.assertFalse(checks["Shorts in a regular series"])
            self.assertFalse(all(checks.values()))

    def test_orphans_invalid_shorts_and_duplicate_parts(self):
        for field, value in [("media", ""), ("episode_id", "unknown"), ("publish_at", None)]:
            feed = catalog()
            feed["shorts"][0][field] = value
            self.assertFalse(self.checks(feed)["Shorts in a regular series"])
        feed = catalog()
        feed["series"].append({"id": "empty"})
        self.assertFalse(all(self.checks(feed).values()))
        feed["episodes"][0]["series_id"] = "empty"
        feed["shorts"][0]["episode_id"] = "part-1"
        self.assertFalse(self.checks(feed)["Shorts in a regular series"])
        feed = catalog()
        feed["episodes"][1]["episode_number"] = 1
        self.assertFalse(all(self.checks(feed).values()))

    def test_exclusive_content_cannot_stand_in_for_android(self):
        feed = catalog()
        feed["series"][0]["exclusive"] = True
        checks = self.checks(feed)
        self.assertFalse(checks["Free playback candidate on both stores"])
        self.assertFalse(checks["Shorts in a regular series"])

    def test_previous_disclosures_must_be_replaced(self):
        for page, text in [
            ("privacy", "usage is <strong>on by default</strong>. Clears the clipboard."),
            ("delete-account", "Downloads stay on the phone until uninstallation"),
            ("support", "The app pastes automatically at launch"),
        ]:
            self.assertTrue(list(checker.disclosure_checks(page, text)))

    def test_legal_drafts_match_the_new_choices(self):
        legal = Path(__file__).resolve().parents[2] / "legal"
        for page, filename in [("privacy", "privacy-policy"), ("delete-account", "delete-account"),
                               ("support", "support"), ("terms", "terms-of-service")]:
            text = (legal / (filename + ".md")).read_text()
            self.assertEqual(list(checker.disclosure_checks(page, text)), [])

    def test_visible_minimum_age_on_every_relevant_page(self):
        other = "Off by default. Paste. Does not automatically read. Free to watch. No ads or subscriptions. "
        for page in ("privacy", "terms", "support"):
            current = other + "For viewers <strong>13&nbsp;or older</strong>."
            self.assertEqual(list(checker.disclosure_checks(page, current)), [])
            for stale in ("18 or older", "adults only", "aged 18 and over", "18+"):
                self.assertTrue(list(checker.disclosure_checks(page, current + " " + stale)))
            self.assertTrue(list(checker.disclosure_checks(page, other + "<script>13 or older</script>")))

    def test_paid_release_disclosures_conflict_with_free_viewing(self):
        other = "13 or older. Off by default. Does not automatically read. Free to watch. No ads or subscriptions. "
        for stale in ("Manage subscriptions", "Non-personalised ads.", "AdMob", "RevenueCat", "Premium"):
            self.assertTrue(list(checker.disclosure_checks("privacy", other + stale)))
            self.assertTrue(list(checker.disclosure_checks("delete-account", stale)))

    def test_network_failure_is_not_an_empty_success(self):
        with patch.object(checker, "fetch", side_effect=ValueError("unavailable")), redirect_stdout(io.StringIO()):
            self.assertEqual(checker.main(), 1)

    def test_valid_catalog_with_old_live_wording_blocks_release(self):
        def urls(url):
            if url == checker.FEED:
                return json.dumps(catalog())
            return ("kahani guest iphone 18 or older agree hello@tracksync.dev delete my data support id "
                    "off by default paste does not automatically read also clears your local "
                    "non-personalised ads with teen protections")
        with patch.object(checker, "fetch", side_effect=urls), redirect_stdout(io.StringIO()):
            self.assertEqual(checker.main(), 1)


if __name__ == "__main__":
    unittest.main()
