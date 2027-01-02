"""The ecosystem section of This Week in Mojo: what the census saw in one
ISO week, as facts (`week_facts`) and as Markdown (`ecosystem_markdown`).

The facts are counted the way the console counts them, from the same
readers, so the issue agrees with mojourney.dev: libraries under their
current names (`model.libraries`), incidental Mojo repos left out
(`incidental.is_incidental`), commits from mojo.commits, stars from the
daily counts in mojo.repo_stats, releases from mojo.releases and the
packages on mojo-forge from mojo.forge_packages. Nothing here is written by a model:
each line is a number or a repository's own words: its description on
GitHub, or without one the first sentence of its README (`described`).

Kinds of `EcoFact`:
- `total`: `text` names the number (`new`, `active`: the libraries with a
  commit in the week, `stars`: the stars gained), `value` is it. Without
  star counts from both ends of the week there is no `stars` and no
  `rising`, and the section says nothing of stars rather than print zero.
- `new`: a library whose first Mojo commit is in the week; `value` its
  stars.
- `rising`: a library that gained stars in the week, new ones left out;
  `value` the stars gained, `total` its stars now.
- `release`: a release published in the week; `text` the tag, `detail` the
  release's name, `value` the repository's stars (the order), `total` 1 for
  a pre-release. They are GH Archive's ReleaseEvents, of which it now has
  few, so the section lists them and gives no count.
- `forge_new`: a package first published on mojo-forge in the week; `repo`
  the repository that published it ("" when unknown), `text` the package,
  `detail` its version, `url` its page on prefix.dev, `value` the
  repository's stars (the order).
- `forge_updated`: the same for an older package with a new file in the week.
  The totals `forge`, `forge_new` and `forge_updated` count the packages at
  the week's end, the new and the updated ones; there are none without
  mojo_forge's rows for the week, and the section is left out.
"""

from forge import FORGE_URL, forge_url, forge_week, read_forge_rows
from model import Library, libraries, releases_all
from overview import Builder
from incidental import is_incidental
from lake import try_load
from readme import readme, readme_summary
from cols import col, i32_at, i64_at, is_valid, str_at

comptime SITE = "https://mojourney.dev"
comptime NEW_SHOWN = 8
comptime RISING_SHOWN = 8
comptime RELEASES_SHOWN = 10
comptime FORGE_SHOWN = 10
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


comptime BASE_DAYS = 3
"""How many days before the week's Monday a star count may be from and
still be what the week started with."""


@fieldwise_init
struct StarCount(Copyable, Movable):
    """A library's stars on one day: a row of mojo.repo_stats, under the
    library's current name."""

    var repo: String
    var day: Int
    """Days since 1970-01-01; the count is from 06:00 UTC that day."""
    var stars: Int64


def week_gains(
    counts: List[StarCount], created: Dict[String, Int], first_day: Int, so_far: Bool = False
) raises -> Optional[Dict[String, Int64]]:
    """The stars each library gained in the seven days from `first_day`: its
    newest count up to the day after the week, less its newest one up to
    `first_day` (at most `BASE_DAYS` older). That is the net change, stars
    taken back included, and only libraries with more than before are in it.
    One `created` (its day) in the week started with none; one the census
    only found in the week counts from its first count. None when the counts
    don't reach from one end of the week to the other (mojo_stats behind, or
    a week before 2026-11-08): a part of a week would read as a quiet one.
    With `so_far`, for a week under way, any day after the first will do."""
    var base = Dict[String, StarCount]()
    var first = Dict[String, StarCount]()
    var last = Dict[String, StarCount]()
    var newest = -1
    for ref c in counts:
        if c.day < first_day - BASE_DAYS or c.day > first_day + 7:
            continue
        if c.day <= first_day:
            if c.repo not in base or base[c.repo].day < c.day:
                base[c.repo] = c.copy()
            continue
        newest = max(newest, c.day)
        if c.repo not in first or first[c.repo].day > c.day:
            first[c.repo] = c.copy()
        if c.repo not in last or last[c.repo].day < c.day:
            last[c.repo] = c.copy()
    if len(base) == 0 or newest < first_day + (1 if so_far else 6):
        return None
    var out = Dict[String, Int64]()
    for e in last.items():
        var before = first[e.key].stars
        if e.key in base:
            before = base[e.key].stars
        elif created.get(e.key, 0) >= first_day:
            before = 0
        if e.value.stars > before:
            out[e.key] = e.value.stars - before
    return out^


def stars_gained(
    libs: List[Library], name_of: Dict[String, String], first_day: Int, so_far: Bool = False
) raises -> Optional[Dict[String, Int64]]:
    """`week_gains` from mojo.repo_stats, by current name; `name_of` gives a
    library's by any lowercased name it had. A day without an answer from
    GitHub has no count."""
    var t = try_load("mojo", "repo_stats")
    if not t:
        return None
    var created = Dict[String, Int]()
    for ref l in libs:
        created[l.repo] = Int(l.created_at // 86_400_000_000)
    var counts = List[StarCount]()
    for b in t.value().scan().select(["repo", "as_of", "stars"]).to_batches():
        var c_repo = col(b, "repo")
        var c_day = col(b, "as_of")
        var c_stars = col(b, "stars")
        for r in range(b.num_rows):
            var day = Int(i32_at(b.column(c_day), r))
            if day < first_day - BASE_DAYS or day > first_day + 7 or not is_valid(b.column(c_stars), r):
                continue
            var key = str_at(b.column(c_repo), r).lower()
            if key in name_of:
                counts.append(StarCount(name_of[key], day, i64_at(b.column(c_stars), r)))
    return week_gains(counts, created, first_day, so_far)


def _committed(name_of: Dict[String, String], lo: Int64, hi: Int64) raises -> Dict[String, Bool]:
    """The libraries, by current name, with a commit on their default branch
    from `lo` to before `hi` (microseconds), from mojo.commits."""
    var out = Dict[String, Bool]()
    var t = try_load("mojo", "commits")
    if not t:
        return out^
    for b in t.value().scan().select(["repo", "committed_at"]).to_batches():
        var c_repo = col(b, "repo")
        var c_at = col(b, "committed_at")
        for r in range(b.num_rows):
            var at = i64_at(b.column(c_at), r)
            if at < lo or at >= hi:
                continue
            var key = str_at(b.column(c_repo), r).lower()
            if key in name_of:
                out[name_of[key]] = True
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
        match c:
            case "[" | "]":
                c = String("(") if c == "[" else String(")")
            case "`":
                c = String("'")
            case "<" | ">":
                continue
            case _:
                pass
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


def week_facts(start: Int64, so_far: Bool = False) raises -> List[EcoFact]:
    """The ecosystem facts of the week whose Monday 00:00 UTC is `start`
    (seconds since the epoch); `so_far` for a week that hasn't ended."""
    var first_day = Int(start // 86400)
    var lo = start * 1_000_000
    var hi = (start + 7 * 86400) * 1_000_000
    var b = Builder(first_day + 7)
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

    # Commits and stars gained in the week, by current name.
    var active = 0
    for e in _committed(name_of, lo, hi).items():
        if e.key not in skip:
            active += 1
    var gained = stars_gained(libs, name_of, first_day, so_far)
    var stars_sum = Int64(0)
    var rise_names = List[String]()
    var rise_gain = List[Int64]()
    if gained:
        for e in gained.value().items():
            if e.key in skip:
                continue
            stars_sum += e.value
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

    # The packages published on mojo-forge in the week.
    var forge = forge_week(read_forge_rows(), first_day)
    if forge:
        ref fw = forge.value()
        for new in [True, False]:
            var packages = fw.new.copy() if new else fw.updated.copy()
            var names = List[String]()
            var stars = List[Int64]()
            for ref p in packages:
                names.append(p.package)
                var key = p.repo.lower()
                stars.append(libs[lib_at[name_of[key]]].stars if key in name_of else 0)
            order = _order(stars, names)
            for k in range(min(len(order), FORGE_SHOWN)):
                ref p = packages[order[k]]
                out.append(EcoFact(
                    "forge_new" if new else "forge_updated", k, name_of.get(p.repo.lower(), p.repo),
                    stars[order[k]], 0, p.package, p.version, forge_url(p.package),
                ))
        out.append(EcoFact("total", 3, String(), Int64(fw.total), 0, "forge", String(), String()))
        out.append(EcoFact("total", 4, String(), Int64(len(fw.new)), 0, "forge_new", String(), String()))
        out.append(EcoFact("total", 5, String(), Int64(len(fw.updated)), 0, "forge_updated", String(), String()))

    out.append(EcoFact("total", 0, String(), Int64(len(new_names)), 0, "new", String(), String()))
    out.append(EcoFact("total", 1, String(), Int64(active), 0, "active", String(), String()))
    if gained:
        out.append(EcoFact("total", 2, String(), stars_sum, 0, "stars", String(), String()))
    return out^


def _total(facts: List[EcoFact], name: String) -> Optional[Int64]:
    for ref f in facts:
        if f.kind == "total" and f.text == name:
            return f.value
    return None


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


def forge_section(facts: List[EcoFact]) -> String:
    """The Forge section: how many packages mojo-forge has, the week's new
    ones, a line each, and the updated ones on one line; "" without a
    `forge` total."""
    var total = _total(facts, "forge")
    if not total:
        return String()
    var new = _total(facts, "forge_new").or_else(0)
    var updated = _total(facts, "forge_updated").or_else(0)
    var out = String(
        "### Forge\n\n[mojo-forge](", FORGE_URL, "), the community channel for Mojo packages, has ",
        _plural(total.value(), "package", "packages"), ": ", new, " new this week and ", updated, " updated.\n\n",
    )
    var news = _of(facts, "forge_new")
    for ref f in news:
        out.write("- [", f.text, "](", f.url, ") ", f.detail)
        if f.repo:
            out.write(", from [", f.repo, "](https://github.com/", f.repo, ")")
        out += "\n"
    if new > Int64(len(news)):
        out.write("- And ", new - Int64(len(news)), " more on [mojo-forge](", FORGE_URL, ").\n")
    if len(news) > 0:
        out += "\n"
    var ups = _of(facts, "forge_updated")
    for i in range(len(ups)):
        out.write("Updated: " if i == 0 else ", ", "[", ups[i].text, "](", ups[i].url, ") ", ups[i].detail)
    if len(ups) > 0:
        if updated > Int64(len(ups)):
            out.write(" and ", updated - Int64(len(ups)), " more")
        out += ".\n\n"
    return out^


def ecosystem_markdown(facts: List[EcoFact]) -> String:
    """The section as Markdown, with mojo-forge's packages last."""
    return String(census_section(facts), forge_section(facts))


def census_section(facts: List[EcoFact]) -> String:
    """A sentence of totals, then new libraries, rising ones and releases,
    each only when it has something. Without a `stars` total the sentence
    says nothing of stars."""
    var new = _total(facts, "new").or_else(0)
    var stars = _total(facts, "stars")
    var out = String(
        "## Around the ecosystem\n\n",
        "From [Mojourney](", SITE, ")'s census of public GitHub repos: ",
        _plural(new, "new Mojo library", "new Mojo libraries"), " this week",
        ", " if stars else " and ",
        _plural(_total(facts, "active").or_else(0), "repo", "repos"), " with commits",
    )
    if stars:
        out.write(" and ", _plural(stars.value(), "new star", "new stars"))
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
    if len(rising) > 0:
        out += "### Rising\n\n"
        for ref f in rising:
            out += String(
                "- [", f.repo, "](", f.url, ") gained ", _plural(f.value, "star", "stars"),
                ", to ", f.total, _described(f), "\n",
            )
        out += "\n"
    var rels = _of(facts, "release")
    if len(rels) > 0:
        out += "### Releases\n\n"
        for ref f in rels:
            var line = String("- [", f.repo, "](", SITE, "/repos/", f.repo, ") [", f.text, "](", f.url, ")")
            if f.detail.byte_length() > 0:
                line += String(": ", f.detail)
            if f.total == 1:
                line += " (pre-release)"
            out += line + "\n"
        out += "\n"
    return out^
