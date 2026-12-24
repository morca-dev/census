"""The rows of gharchive.missing_hours and when an hour is looked for (src/gaps.mojo)."""

from std.testing import TestSuite, assert_equal

from days import days_of
from gaps import (
    FILLED,
    MISSING,
    MissingHour,
    hour_after,
    hour_end,
    missing_batch,
    missing_rows,
    next_look,
    open_hours,
    settle,
)


def _row(day: String, hour: Int, status: String, first: Int, settled: Int = 0) raises -> MissingHour:
    return MissingHour(days_of(day), hour, "u", status, Int64(first), Int64(settled))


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
    var rows = missing_rows(missing_batch([
        _row("2026-12-23", 16, MISSING, 5), _row("2026-12-24", 0, FILLED, 6, 7),
    ]))
    assert_equal(len(rows), 2)
    assert_equal(rows[0].day, days_of("2026-12-23"))
    assert_equal(rows[0].hour, 16)
    assert_equal(rows[0].url, "u")
    assert_equal(rows[0].status, MISSING)
    assert_equal(rows[0].settled_at, 0)
    assert_equal(rows[1].status, FILLED)
    assert_equal(rows[1].first_missed, 6)
    assert_equal(rows[1].settled_at, 7)


def test_open_hours_are_the_days_missing_ones_once() raises:
    # Hour 16 twice (the day was loaded twice), after an earlier look settled
    # it; hour 3 settled; another day's hour.
    var rows: List[MissingHour] = [
        _row("2026-12-23", 16, FILLED, 4, 5),
        _row("2026-12-23", 16, MISSING, 9),
        _row("2026-12-23", 16, MISSING, 8),
        _row("2026-12-23", 3, FILLED, 1, 2),
        _row("2026-12-22", 5, MISSING, 1),
    ]
    var open = open_hours(rows, days_of("2026-12-23"))
    assert_equal(len(open), 1)
    assert_equal(open[0].hour, 16)
    assert_equal(open[0].first_missed, 4)
    open[0].status = FILLED
    var after = settle(rows, open)
    # One row for hour 16, and the others as they were.
    assert_equal(len(after), 3)
    assert_equal(len(open_hours(after, days_of("2026-12-23"))), 0)
    assert_equal(len(open_hours(after, days_of("2026-12-22"))), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
