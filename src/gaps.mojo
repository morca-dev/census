"""The hours the archive has no file for: when gharchive goes on without one,
and the rows of `gharchive.missing_hours` that gharchive_gaps works from.

A 404 is a gap rather than a file that is late when the hour ended long ago
(`events.hour_overdue`) or when the archive went on without it: one of the
next `LOOK_AHEAD` hours is published (`passed_over`).
"""

from morca.tables import BatchBuilder
from parquet import RecordBatch

from cols import col, i32_at, i64_at, str_at
from days import day_text, days_of
from events import hour_url
from fetch import head_status
from lake import add_ts_or_null, missing_hours_schema
from retry import env_int

comptime LOOK_AHEAD = 3
"""How many later hours `passed_over` asks for."""

comptime MAX_RECENT_GAPS = 3
"""The most recent hours a day is loaded without. More is an outage of the
archive, and the day fails, which alerts."""

comptime MISSING = "missing"
comptime FILLED = "filled"
comptime GAVE_UP = "gave_up"


def hour_end(day: Int64, hour: Int) -> Int:
    """When the hour ended, in Unix seconds."""
    return Int(day) * 86_400 + (hour + 1) * 3_600


def hour_after(day: String, hour: Int, n: Int) raises -> Tuple[String, Int]:
    """The day and hour `n` hours after `hour` of `day`."""
    var h = hour + n
    return (day_text(days_of(day) + Int64(h // 24)), h % 24)


def published(url: String) raises -> Bool:
    """Whether the archive has the file: True for a 200, False for a 404.
    Any other status raises, since it says neither."""
    var status = head_status(url)
    if status == 200:
        return True
    if status == 404:
        return False
    raise Error("HEAD ", url, ": HTTP ", status)


def passed_over(day: String, hour: Int) raises -> Bool:
    """Whether the archive has one of the `LOOK_AHEAD` hours after this one,
    so its 404 is a hole and not a file that is only late."""
    for n in range(1, LOOK_AHEAD + 1):
        var next = hour_after(day, hour, n)
        if published(hour_url(next[0], next[1])):
            return True
    return False


def give_up_seconds() raises -> Int:
    """`GHARCHIVE_GAP_DAYS` (default 14): how long after it ended an hour is
    looked for."""
    return env_int("GHARCHIVE_GAP_DAYS", 14) * 86_400


def next_look(age: Int) -> Int:
    """Seconds until an hour that ended `age` seconds ago is looked for
    again: 6 hours for its first two days, then a day."""
    return 6 * 3_600 if age < 2 * 86_400 else 86_400


@fieldwise_init
struct MissingHour(Copyable, Movable):
    """A row of `gharchive.missing_hours`."""

    var day: Int64
    """Days since 1970-01-01."""
    var hour: Int
    var url: String
    var status: String
    var first_missed: Int64
    """Microseconds, as `settled_at`."""
    var settled_at: Int64
    """0 while `status` is `missing`."""


def missing_batch(rows: List[MissingHour]) raises -> RecordBatch:
    var b = BatchBuilder(missing_hours_schema())
    var c = b.roots.copy()
    for ref m in rows:
        b.add_int(c[0], m.day)
        b.add_int(c[1], Int64(m.hour))
        b.add_str(c[2], m.url)
        b.add_str(c[3], m.status)
        b.add_int(c[4], m.first_missed)
        add_ts_or_null(b, c[5], m.settled_at)
    return b^.build()


def missing_rows(batch: RecordBatch) raises -> List[MissingHour]:
    var out = List[MissingHour]()
    var iday = col(batch, "day")
    var ihour = col(batch, "hour")
    var iurl = col(batch, "url")
    var istatus = col(batch, "status")
    var ifirst = col(batch, "first_missed")
    var isettled = col(batch, "settled_at")
    for r in range(batch.num_rows):
        out.append(MissingHour(
            i32_at(batch.column(iday), r), Int(i32_at(batch.column(ihour), r)),
            str_at(batch.column(iurl), r), str_at(batch.column(istatus), r),
            i64_at(batch.column(ifirst), r), i64_at(batch.column(isettled), r),
        ))
    return out^


def open_hours(rows: List[MissingHour], day: Int64) -> List[MissingHour]:
    """The day's hours with a `missing` row, one each, with the earliest
    `first_missed` any of the hour's rows has."""
    var out = List[MissingHour]()
    for ref m in rows:
        if m.day != day or m.status != MISSING:
            continue
        var seen = False
        for ref o in out:
            if o.hour == m.hour:
                seen = True
        if not seen:
            out.append(m.copy())
    for ref o in out:
        for ref m in rows:
            if m.day == day and m.hour == o.hour:
                o.first_missed = min(o.first_missed, m.first_missed)
    return out^


def settle(rows: List[MissingHour], settled: List[MissingHour]) -> List[MissingHour]:
    """`rows` with each hour of `settled` in place of its rows."""
    var out = List[MissingHour]()
    for ref m in rows:
        var replaced = False
        for ref s in settled:
            if s.day == m.day and s.hour == m.hour:
                replaced = True
        if not replaced:
            out.append(m.copy())
    for ref s in settled:
        out.append(s.copy())
    return out^
