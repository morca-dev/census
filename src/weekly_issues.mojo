"""The issues of This Week in Mojo the console serves: each week's newest
row of `digest.issues` (`read_issues`)."""

from cols import col, i64_at, str_at
from lake import try_load


@fieldwise_init
struct WeeklyIssue(Copyable, Movable):
    var week: String
    """`2026-W49`."""
    var created_at: Int64
    """When it was assembled, in microseconds since the epoch."""
    var title: String
    var summary: String
    var html: String


def read_issues() raises -> List[WeeklyIssue]:
    """Each week's newest issue in `digest.issues`, newest week first."""
    var out = List[WeeklyIssue]()
    var t = try_load("digest", "issues")
    if not t or not t.value().metadata.has_current_snapshot:
        return out^
    var at = Dict[String, Int]()
    for b in t.value().scan().select(["week", "created_at", "title", "summary", "html"]).to_batches():
        var c_week = col(b, "week")
        var c_at = col(b, "created_at")
        var c_title = col(b, "title")
        var c_summary = col(b, "summary")
        var c_html = col(b, "html")
        for r in range(b.num_rows):
            var week = str_at(b.column(c_week), r)
            var created = i64_at(b.column(c_at), r)
            var row = WeeklyIssue(
                week, created, str_at(b.column(c_title), r),
                str_at(b.column(c_summary), r), str_at(b.column(c_html), r),
            )
            if week in at:
                if out[at[week]].created_at < created:
                    out[at[week]] = row^
            else:
                at[week] = len(out)
                out.append(row^)
    # Newest week first (`2026-W49` sorts as text).
    for i in range(1, len(out)):
        var j = i
        while j > 0 and out[j - 1].week < out[j].week:
            out.swap_elements(j - 1, j)
            j -= 1
    return out^
