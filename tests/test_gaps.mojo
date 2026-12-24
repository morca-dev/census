"""The rows of gharchive.missing_hours and settled_hours, and when an hour is looked for (src/gaps.mojo)."""

from std.testing import TestSuite, assert_equal

from days import days_of
from gaps import (
    FILLED,
    GAVE_UP,
    MissingHour,
    SettledHour,
    hour_after,
    hour_end,
    missing_batch,
    missing_rows,
    next_look,
    open_hours,
    settled_batch,
    settled_rows,
)


def test_the_hours_after_cross_midnight() raises:
    var a = hour_after("2026-12-23", 16, 1)
    assert_equal(a[0], "2026-12-23")
    assert_equal(a[1], 17)
    var b = hour_after("2026-12-31", 23, 3)
    assert_equal(b[0], "2027-01-01")
    assert_equal(b[1], 2)


def test_hour_end() raises:
    # 2025-06-12 17:00-18:00 UTC.
    assert_equal(hour_end(days_of("2025-06-12"), 17), 1749751200)


def test_looks_are_six_hours_apart_then_a_day() raises:
    assert_equal(next_look(0), 6 * 3600)
    assert_equal(next_look(2 * 86400 - 1), 6 * 3600)
    assert_equal(next_look(2 * 86400), 86400)


def test_rows_round_trip() raises:
    var m = missing_rows(missing_batch([MissingHour(days_of("2026-12-23"), 16, "u", 5)]))
    assert_equal(len(m), 1)
    assert_equal(m[0].day, days_of("2026-12-23"))
    assert_equal(m[0].hour, 16)
    assert_equal(m[0].url, "u")
    assert_equal(m[0].missed_at, 5)
    var s = settled_rows(settled_batch([SettledHour(days_of("2026-12-24"), 3, FILLED, 6)]))
    assert_equal(len(s), 1)
    assert_equal(s[0].day, days_of("2026-12-24"))
    assert_equal(s[0].hour, 3)
    assert_equal(s[0].status, FILLED)
    assert_equal(s[0].settled_at, 6)


def test_open_hours_are_those_missed_since_they_were_settled() raises:
    var d = days_of("2026-12-23")
    var missing: List[MissingHour] = [
        MissingHour(d, 16, "u", 5),
        MissingHour(d, 16, "u", 8),  # missed again by a second load
        MissingHour(d, 3, "u", 5),
        MissingHour(d - 1, 7, "u", 5),
    ]
    # Hour 16 was settled between its two loads, hour 3 after its only one.
    var settled: List[SettledHour] = [
        SettledHour(d, 16, FILLED, 6),
        SettledHour(d, 3, GAVE_UP, 6),
    ]
    var open = open_hours(missing, settled, d)
    assert_equal(len(open), 1)
    assert_equal(open[0].hour, 16)
    assert_equal(open[0].missed_at, 8)
    # With nothing settled, an hour missed twice is there once.
    assert_equal(len(open_hours(missing, List[SettledHour](), d)), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
