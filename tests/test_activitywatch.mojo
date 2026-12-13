"""activitywatch.behind: when mojo.activity is too old."""

from std.testing import TestSuite, assert_equal

from activitywatch import BEHIND_DAYS, behind


def test_behind() raises:
    # 20_799 is 2026-12-12.
    assert_equal(behind(20_799 - BEHIND_DAYS, 20_799), "")
    assert_equal(behind(20_799, 20_799), "")
    assert_equal(
        behind(20_767, 20_799),
        "mojo_activity is behind: mojo.activity's newest day is 2026-11-10, 32 days ago",
    )
    assert_equal(behind(-1, 20_799), "mojo_activity is behind: mojo.activity has no rows")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
