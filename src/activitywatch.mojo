"""When mojo.activity counts as behind, for pipelines/activity_watch.mojo."""

from days import day_text

comptime BEHIND_DAYS = 2
"""How old mojo.activity's newest day may be. GH Archive's day D is
complete a little after midnight UTC, gharchive loads it at 03:00 UTC and
mojo_activity follows within the hour, so at 13:15 UTC yesterday is in:
two days leaves a day's slack for a late GH Archive hour."""


def behind(newest: Int, today: Int) -> String:
    """Why mojo.activity is behind on `today`, or "" when it isn't."""
    if newest < 0:
        return String("mojo_activity is behind: mojo.activity has no rows")
    var late = today - newest
    if late <= BEHIND_DAYS:
        return String()
    return String(
        "mojo_activity is behind: mojo.activity's newest day is ", day_text(Int64(newest)),
        ", ", late, " days ago",
    )
