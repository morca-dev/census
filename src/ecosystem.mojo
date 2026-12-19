"""The ecosystem section of This Week in Mojo: what the census saw in one
ISO week, as facts (`week_facts`) and as Markdown (`ecosystem_markdown`).

The facts are counted the way the console counts them, from the same
readers, so the issue agrees with mojourney.dev: libraries under their
current names (`model.libraries`), incidental Mojo repos left out
(`incidental.is_incidental`), stars and pushes from mojo.activity, releases
from mojo.releases (GH Archive's ReleaseEvents, not every git tag) and Mojo
version moves from mojo.migrations. Nothing here is written by a model:
each line is a number or a repository's own words: its description on
GitHub, or without one the first sentence of its README (`described`).

Kinds of `EcoFact`:
- `total`: `text` names the number (`new`, `active`, `releases`, `stars`,
  `activity_days`: the days of the week mojo.activity has rows for), `value`
  is it. With no activity day, mojo_activity hasn't reached the week (it
  writes mojo.activity and mojo.releases), so the section leaves out what
  comes from those tables rather than print zeros.
- `new`: a library whose first Mojo commit is in the week; `value` its
  stars.
- `rising`: a library that gained stars in the week, new ones left out;
  `value` the stars gained, `total` its stars now.
- `release`: a release published in the week; `text` the tag, `detail` the
  release's name, `value` the repository's stars (the order), `total` 1 for
  a pre-release.
- `version`: a Mojo version repositories moved to in the week; `text` the
  version, `value` how many moved.
"""

from model import libraries, migrations, releases_all
from overview import Builder
from incidental import is_incidental
from lake import try_load
from readme import readme, readme_summary
from cols import col, i32_at, i64_at, str_at
from versions import compare_versions

comptime SITE = "https://mojourney.dev"
comptime NEW_SHOWN = 8
comptime RISING_SHOWN = 8
comptime RELEASES_SHOWN = 10
comptime VERSIONS_SHOWN = 4
comptime RISING_MIN = 2
"""Stars a library must gain in the week to be listed as rising."""
comptime DESCRIPTION_CHARS = 160


@fieldwise_init
struct EcoFact(Copyable, Movable):
    var kind: String
    var rank: Int
    """The fact's place in its kind's list, from 0."""
    var repo: String
    var value: Int64
    var total: Int64
    var text: String
    var detail: String
    var url: String


@fieldwise_init
struct _Week(Copyable, Movable):
    var stars: Int64
    var pushes: Int64


def _week_activity(
    first_day: Int, last_day: Int, mut days: Dict[Int, Bool]
) raises -> Dict[String, _Week]:
    """Stars and pushes per repository name (as GH Archive had it) on the
    days `first_day` to `last_day`, from mojo.activity; `days` gets each of
    those days the table has a row for."""
    var out = Dict[String, _Week]()
    var t = try_load("mojo", "activity")
    if not t:
        return out^
    for b in t.value().scan().select(["repo", "day", "stars", "pushes"]).to_batches():
        var c_repo = col(b, "repo")
        var c_day = col(b, "day")
        var c_stars = col(b, "stars")
        var c_pushes = col(b, "pushes")
        for r in range(b.num_rows):
            var day = Int(i32_at(b.column(c_day), r))
            if day < first_day or day > last_day:
                continue
            days[day] = True
            var s = i64_at(b.column(c_stars), r)
            var p = i64_at(b.column(c_pushes), r)
            if s == 0 and p == 0:
                continue
            var repo = str_at(b.column(c_repo), r)
            var w = out.get(repo, _Week(0, 0))
            out[repo] = _Week(w.stars + s, w.pushes + p)
    return out^


def _clean(s: String) -> String:
    """A repository's description on one line, without the characters the
    issue's Markdown gives a meaning to, cut at `DESCRIPTION_CHARS`."""
    var out = String()
    var space = False
    for ch in s.codepoint_slices():
        var c = String(ch)
        if c == "\n" or c == "\r" or c == "\t" or c == " ":
            space = out.byte_length() > 0
            continue
        if c == "[" or c == "]":
            c = String("(") if c == "[" else String(")")
        elif c == "`":
            c = String("'")
        elif c == "<" or c == ">":
            continue
        if space:
            out += " "
            space = False
        out += c
    if out.byte_length() > DESCRIPTION_CHARS:
        var cut = String()
        for ch in out.codepoint_slices():
            if cut.byte_length() + ch.byte_length() > DESCRIPTION_CHARS - 1:
                break
            cut += String(ch)
        out = cut.rstrip() + "…"
    return out^


def described(repo: String, description: String) -> String:
    """What a library says it is, for its line in a list: its description,
    or, when GitHub has none, its README's first sentence; "" when it has
    neither or the README can't be read, which is no reason to fail the
    week."""
    var d = _clean(description)
    if d:
        return d^
    try:
        return _clean(readme_summary(readme(repo)))
    except e:
        print("ecosystem: the README of", repo, "didn't read:", e)
        return String()


def _order(values: List[Int64], names: List[String]) -> List[Int]:
    """Indexes of `values`, largest first; ties by name."""
    var idx = List[Int]()
    for i in range(len(values)):
        idx.append(i)
    for i in range(1, len(idx)):
        var j = i
        while j > 0 and (
            values[idx[j - 1]] < values[idx[j]]
            or (values[idx[j - 1]] == values[idx[j]] and names[idx[j - 1]] > names[idx[j]])
        ):
            idx.swap_elements(j - 1, j)
            j -= 1
    return idx^


def week_facts(start: Int64) raises -> List[EcoFact]:
    """The ecosystem facts of the week whose Monday 00:00 UTC is `start`
    (seconds since the epoch)."""
    var first_day = Int(start // 86400)
    var last_day = first_day + 6
    var lo = start * 1_000_000
    var hi = (start + 7 * 86400) * 1_000_000
    var b = Builder(last_day + 1)
    var libs = libraries(b)
    # Current name by any name a library had, and which are incidental.
    var name_of = Dict[String, String]()
    var lib_at = Dict[String, Int]()
    var skip = Dict[String, Bool]()
    for i in range(len(libs)):
        ref l = libs[i]
        lib_at[l.repo] = i
        name_of[l.repo.lower()] = l.repo
        for ref a in l.aliases:
            name_of[a.lower()] = l.repo
        if is_incidental(l.found_by, l.mojo_lines, l.commits):
            skip[l.repo] = True
    var out = List[EcoFact]()

    # New libraries: their first Mojo commit in the week, as the console
    # counts new repos (not `first_seen`, which a backfill sets late).
    var new_names = List[String]()
    var new_stars = List[Int64]()
    var is_new = Dict[String, Bool]()
    for ref l in libs:
        if l.repo in skip or l.commits == 0 or l.first_commit < lo or l.first_commit >= hi:
            continue
        new_names.append(l.repo)
        new_stars.append(l.stars)
        is_new[l.repo] = True
    var order = _order(new_stars, new_names)
    for k in range(min(len(order), NEW_SHOWN)):
        ref l = libs[lib_at[new_names[order[k]]]]
        out.append(EcoFact(
            "new", k, l.repo, l.stars, l.stars, described(l.repo, l.description), String(),
            String(SITE, "/repos/", l.repo),
        ))

    # Stars and pushes in the week, by current name.
    var gained = Dict[String, Int64]()
    var active = Dict[String, Bool]()
    var stars_sum = Int64(0)
    var days = Dict[Int, Bool]()
    for e in _week_activity(first_day, last_day, days).items():
        var key = e.key.lower()
        if key not in name_of:
            continue
        var cur = name_of[key]
        if cur in skip:
            continue
        if e.value.stars > 0:
            gained[cur] = gained.get(cur, 0) + e.value.stars
            stars_sum += e.value.stars
        if e.value.pushes > 0:
            active[cur] = True
    var rise_names = List[String]()
    var rise_gain = List[Int64]()
    for e in gained.items():
        if e.value >= RISING_MIN and e.key not in is_new:
            rise_names.append(e.key)
            rise_gain.append(e.value)
    order = _order(rise_gain, rise_names)
    for k in range(min(len(order), RISING_SHOWN)):
        var i = order[k]
        ref l = libs[lib_at[rise_names[i]]]
        out.append(EcoFact(
            "rising", k, l.repo, rise_gain[i], l.stars, described(l.repo, l.description), String(),
            String(SITE, "/repos/", l.repo),
        ))

    # Releases published in the week (GH Archive's ReleaseEvents).
    var rel_repo = List[String]()
    var rel_tag = List[String]()
    var rel_name = List[String]()
    var rel_pre = List[Bool]()
    var rel_stars = List[Int64]()
    var rel_keys = List[String]()
    for e in releases_all().items():
        var key = e.key.lower()
        if key not in name_of:
            continue
        var cur = name_of[key]
        if cur in skip:
            continue
        for ref r in e.value:
            if r.source != "release" or r.at < lo or r.at >= hi:
                continue
            rel_repo.append(cur)
            rel_tag.append(r.tag)
            rel_name.append(r.name)
            rel_pre.append(r.prerelease)
            rel_stars.append(libs[lib_at[cur]].stars)
            rel_keys.append(String(cur, " ", r.tag))
    order = _order(rel_stars, rel_keys)
    for k in range(min(len(order), RELEASES_SHOWN)):
        var i = order[k]
        var name = _clean(rel_name[i])
        out.append(EcoFact(
            "release", k, rel_repo[i], rel_stars[i], Int64(1) if rel_pre[i] else Int64(0),
            rel_tag[i], name if name != rel_tag[i] else String(),
            String("https://github.com/", rel_repo[i], "/releases/tag/", rel_tag[i]),
        ))

    # Mojo versions repositories moved to in the week.
    var moved = Dict[String, Dict[String, Bool]]()
    for ref m in migrations():
        if m.kind != "mojo_version" or m.at < lo or m.at >= hi or m.to_value.byte_length() == 0:
            continue
        var key = m.repo.lower()
        if key not in name_of or name_of[key] in skip:
            continue
        if m.to_value not in moved:
            moved[m.to_value] = Dict[String, Bool]()
        moved[m.to_value][name_of[key]] = True
    var vers = List[String]()
    var counts = List[Int64]()
    for e in moved.items():
        vers.append(e.key)
        counts.append(Int64(len(e.value)))
    # Most repos first; ties, the newest version first.
    var vidx = List[Int]()
    for i in range(len(vers)):
        vidx.append(i)
    for i in range(1, len(vidx)):
        var j = i
        while j > 0 and (
            counts[vidx[j - 1]] < counts[vidx[j]]
            or (
                counts[vidx[j - 1]] == counts[vidx[j]]
                and compare_versions(vers[vidx[j - 1]], vers[vidx[j]]) < 0
            )
        ):
            vidx.swap_elements(j - 1, j)
            j -= 1
    for k in range(min(len(vidx), VERSIONS_SHOWN)):
        var i = vidx[k]
        out.append(EcoFact("version", k, String(), counts[i], 0, vers[i], String(), String()))

    out.append(EcoFact("total", 4, String(), Int64(len(days)), 0, "activity_days", String(), String()))
    out.append(EcoFact("total", 0, String(), Int64(len(new_names)), 0, "new", String(), String()))
    out.append(EcoFact("total", 1, String(), Int64(len(active)), 0, "active", String(), String()))
    out.append(EcoFact("total", 2, String(), Int64(len(rel_repo)), 0, "releases", String(), String()))
    out.append(EcoFact("total", 3, String(), stars_sum, 0, "stars", String(), String()))
    return out^


def _total(facts: List[EcoFact], name: String) -> Int64:
    for ref f in facts:
        if f.kind == "total" and f.text == name:
            return f.value
    return 0


def _plural(n: Int64, one: String, many: String) -> String:
    return String(n, " ", one if n == 1 else many)


def _of(facts: List[EcoFact], kind: String) -> List[EcoFact]:
    var out = List[EcoFact]()
    for ref f in facts:
        if f.kind == kind:
            out.append(f.copy())
    for i in range(1, len(out)):
        var j = i
        while j > 0 and out[j - 1].rank > out[j].rank:
            out.swap_elements(j - 1, j)
            j -= 1
    return out^


def _described(f: EcoFact) -> String:
    return String(": ", f.text) if f.text.byte_length() > 0 else String()


def ecosystem_markdown(facts: List[EcoFact]) -> String:
    """The section as Markdown: a sentence of totals, then new libraries,
    rising ones, releases and Mojo version moves, each list only when it has
    something. A week mojo.activity has no day of (`activity_days` 0) gets
    neither the totals nor the lists that come from it."""
    var new = _total(facts, "new")
    var has_activity = _total(facts, "activity_days") > 0
    var out = String(
        "## Around the ecosystem\n\n",
        "From [Mojourney](", SITE, ")'s census of public GitHub repos: ",
        _plural(new, "new Mojo library", "new Mojo libraries"), " this week",
    )
    if has_activity:
        out.write(
            ", ", _plural(_total(facts, "active"), "repo", "repos"), " with pushes, ",
            _plural(_total(facts, "releases"), "release", "releases"), " and ",
            _plural(_total(facts, "stars"), "new star", "new stars"),
        )
    out += ".\n\n"
    var news = _of(facts, "new")
    if len(news) > 0:
        out += "### New libraries\n\n"
        for ref f in news:
            out += String("- [", f.repo, "](", f.url, ")", _described(f), "\n")
        if new > Int64(len(news)):
            out += String("- And ", new - Int64(len(news)), " more on [Mojourney](", SITE, "/repos).\n")
        out += "\n"
    var rising = _of(facts, "rising")
    if has_activity and len(rising) > 0:
        out += "### Rising\n\n"
        for ref f in rising:
            out += String(
                "- [", f.repo, "](", f.url, ") gained ", _plural(f.value, "star", "stars"),
                ", to ", f.total, _described(f), "\n",
            )
        out += "\n"
    var rels = _of(facts, "release")
    if has_activity and len(rels) > 0:
        out += "### Releases\n\n"
        for ref f in rels:
            var line = String("- [", f.repo, "](", SITE, "/repos/", f.repo, ") [", f.text, "](", f.url, ")")
            if f.detail.byte_length() > 0:
                line += String(": ", f.detail)
            if f.total == 1:
                line += " (pre-release)"
            out += line + "\n"
        var all = _total(facts, "releases")
        if all > Int64(len(rels)):
            out += String("- And ", all - Int64(len(rels)), " more.\n")
        out += "\n"
    var vers = _of(facts, "version")
    if len(vers) > 0:
        out += "### Mojo versions\n\n"
        for ref f in vers:
            out += String("- ", _plural(f.value, "repo", "repos"), " moved to Mojo `", f.text, "`.\n")
        out += String("\nMore on [Migrations](", SITE, "/migrations).\n\n")
    return out^
