"""The home page's numbers over one set of repos: the overview and the top
tables. The console builds two (`console_cache.Cache`): `all`, over every
repo but the incidental ones, and `forged`, over the repos that publish a
package on mojo-forge (`?forge=1`)."""

from deps import Depended, most_depended
from incidental import without_incidental
from model import Gain, Library
from overview import Builder, Overview, rising_score, top_gains


comptime RISING_SHOWN = 10
comptime STARRED_SHOWN = 10
"""How many repos Most stars lists."""
comptime ACTIVE_SHOWN = 10
comptime DEPENDED_SHOWN = 10


struct Board(Movable):
    var ov: Overview
    var active_repos: List[String]
    """The `ACTIVE_SHOWN` repos with the most commits in the last 30 days."""
    var active_commits: List[Int64]
    var active_lines: List[Int64]
    """Their net change in lines of Mojo over the 30 days."""
    var rising: List[String]
    """The `RISING_SHOWN` repos with the highest `rising_score`."""
    var rising_gain: List[Int64]
    """Stars gained in the last 30 days."""
    var rising_forks: List[Int64]
    """Forks gained in the last 30 days."""
    var rising_used_by: List[Int64]
    var rising_score: List[Int64]
    var rising_stars: List[Int64]
    """Stars now."""
    var starred: List[String]
    """The `STARRED_SHOWN` repos with the most stars now."""
    var starred_stars: List[Int64]
    var starred_gain: List[Int64]
    """Stars gained in the last 30 days."""
    var starred_forks: List[Int64]
    """Forks now."""
    var starred_used_by: List[Int64]
    var depended: List[Depended]
    """The `DEPENDED_SHOWN` rows of Most depended on (`most_depended`):
    the repos the most census repos depend on, an owner's collapsed into
    `owner/*` when two or more would be shown."""

    def __init__(out self):
        self.ov = Overview()
        self.active_repos = List[String]()
        self.active_commits = List[Int64]()
        self.active_lines = List[Int64]()
        self.rising = List[String]()
        self.rising_gain = List[Int64]()
        self.rising_forks = List[Int64]()
        self.rising_used_by = List[Int64]()
        self.rising_score = List[Int64]()
        self.rising_stars = List[Int64]()
        self.starred = List[String]()
        self.starred_stars = List[Int64]()
        self.starred_gain = List[Int64]()
        self.starred_forks = List[Int64]()
        self.starred_used_by = List[Int64]()
        self.depended = List[Depended]()


def board_of(
    b: Builder,
    libs: List[Library],
    out_of_it: List[Bool],
    commits30: List[Int64],
    lines_delta: List[Int64],
    gains: Dict[String, Gain],
) raises -> Board:
    """The board over the repos of `libs` that `out_of_it` doesn't mark; the
    other lists are in `libs`' order, `gains` by name. Who uses a repo counts
    over all of `libs`. The issue
    curves are the caller's to add (`issues.add_issue_months`)."""
    var o = Board()
    var skip = Dict[String, Bool]()
    var names = List[String]()
    var stars = List[Int64]()
    var forks = List[Int64]()
    var users = List[List[String]]()
    var scores = List[Int64]()
    for i in range(len(libs)):
        ref l = libs[i]
        if out_of_it[i]:
            skip[l.repo] = True
        names.append(l.repo)
        stars.append(l.stars)
        forks.append(l.forks)
        users.append(List[String]() if out_of_it[i] else l.used_by.copy())
        var g = gains.get(l.repo, Gain(0, 0))
        scores.append(rising_score(g.stars, g.forks, Int64(len(l.used_by))))
    o.ov = b.finish(len(libs), skip)
    scores = without_incidental(scores, out_of_it)
    for i in top_gains(scores, RISING_SHOWN):
        var g = gains.get(libs[i].repo, Gain(0, 0))
        o.rising.append(libs[i].repo)
        o.rising_gain.append(g.stars)
        o.rising_forks.append(g.forks)
        o.rising_used_by.append(Int64(len(libs[i].used_by)))
        o.rising_score.append(scores[i])
        o.rising_stars.append(libs[i].stars)
    for i in top_gains(without_incidental(stars, out_of_it), STARRED_SHOWN):
        o.starred.append(libs[i].repo)
        o.starred_stars.append(libs[i].stars)
        o.starred_gain.append(gains.get(libs[i].repo, Gain(0, 0)).stars)
        o.starred_forks.append(libs[i].forks)
        o.starred_used_by.append(Int64(len(libs[i].used_by)))
    for i in top_gains(without_incidental(commits30, out_of_it), ACTIVE_SHOWN):
        o.active_repos.append(libs[i].repo)
        o.active_commits.append(commits30[i])
        o.active_lines.append(lines_delta[i])
    o.depended = most_depended(names, users, stars, forks, DEPENDED_SHOWN)
    return o^
