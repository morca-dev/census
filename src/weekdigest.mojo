"""A week of modular/modular as facts for This Week in Mojo: which commits
touched Mojo and MAX, grouped by area, what the two nightly changelogs
gained, and which nightlies and releases shipped.

Everything here works on text git already printed (`modularweek` runs git):
`parse_week_log` reads `git log --name-only`, `classify` gives a commit its
product and area from the paths it changed (`AREAS`), `changelog_diff`
compares a changelog file at the week's two ends, entry by entry, and
`nightly_of` reads a nightly's versions from its lockfile-pin commit. Each
becomes a `Fact` with an id the draft cites (`c:<sha>`, `mojo-cl:<n>`,
`max-cl:<n>`, `n:<version>`, `tag:<name>`), a row of `digest.modular`.
"""

from history import cut_subject


comptime MOJO = "mojo"
comptime MAX = "max"

comptime WAS = "\n[was]\n"
"""Separates a changed entry's gained lines, in its fact's body, from the
lines it lost (`changelog_diff`); `draft` sends them apart."""

comptime BODY_MAX = 1500
"""Bytes of a changelog entry kept in a fact (cut on a codepoint boundary)."""
comptime CONTEXT = 4
"""Unchanged words shown on each side of a changed entry's runs."""

comptime REPO_URL = "https://github.com/modular/modular"
comptime MOJO_CHANGELOG = "Mojo/docs/site/nightly-changelog.md"
comptime MAX_CHANGELOG = "max/docs/site/nightly-changelog.md"
comptime MOJO_CHANGELOG_URL = "https://mojolang.org/releases/nightly/"
comptime MAX_CHANGELOG_URL = "https://max.modular.com/nightly-changelog/"

comptime PIN_PREFIX = "[Release] Pin lockfiles to Mojo "
"""How the subject of a nightly's lockfile-pin commit starts; the rest is
`<Mojo version>, MAX <MAX version>`."""


@fieldwise_init
struct AreaRule(Copyable, Movable):
    """Paths under `prefix` belong to `area` of `product`."""

    var prefix: String
    var product: String
    var area: String


def area_rules() -> List[AreaRule]:
    """The rules `area_of` applies, the first whose prefix matches winning,
    so a directory's exceptions come before it. The areas are the ones the
    newsletter groups by: for Mojo the standard library, the language and
    compiler, the tooling (the `mojo` command, LSP, formatter, debugger,
    Jupyter), GPU, Python interop and the docs; for MAX the kernels (Mojo
    code), the models and serving, the Python API, the engine and the docs.
    """
    var r = List[AreaRule]()
    for p in ["Mojo/stdlib/std/gpu/", "Mojo/stdlib/std/_gpu/", "Mojo/stdlib/test/gpu/", "Mojo/stdlib/test/_gpu/"]:
        r.append(AreaRule(p, MOJO, "gpu"))
    r.append(AreaRule("Mojo/stdlib/", MOJO, "stdlib"))
    for p in [
        "Mojo/tools/mojo-lsp", "Mojo/tools/mblack/", "Mojo/tools/mojo-format/",
        "Mojo/tools/mojo-jupyter", "Mojo/tools/mojo-repl", "Mojo/tools/mojo/",
        "Mojo/utils/", "Mojo/lib/MojoTooling/", "Mojo/lib/MojoJupyter/",
        "Mojo/lib/MojoLLDB/", "Mojo/lib/REPLSupport/", "Mojo/lib/ToolCommon/",
        "Mojo/test/mojo-lsp", "Mojo/test/mojo-debug/", "Mojo/test/mojo-jupyter/",
        "Mojo/test/mojo-repl/", "Mojo/test/mojo-tool/",
    ]:
        r.append(AreaRule(p, MOJO, "tooling"))
    for p in ["Mojo/lib/", "Mojo/include/", "Mojo/test/", "Mojo/unittests/", "Mojo/tools/"]:
        r.append(AreaRule(p, MOJO, "language"))
    r.append(AreaRule("Mojo/python/", MOJO, "python"))
    for p in ["Mojo/docs/", "Mojo/examples/", "Mojo/proposals/"]:
        r.append(AreaRule(p, MOJO, "docs"))
    r.append(AreaRule("Mojo/", MOJO, "other"))
    r.append(AreaRule("max/kernels/", MAX, "kernels"))
    for p in ["max/python/max/pipelines/", "max/python/max/serve/"]:
        r.append(AreaRule(p, MAX, "models"))
    r.append(AreaRule("max/python/", MAX, "python"))
    for p in ["max/mojo/", "max/lib/", "max/include/"]:
        r.append(AreaRule(p, MAX, "engine"))
    for p in ["max/docs/", "max/examples/"]:
        r.append(AreaRule(p, MAX, "docs"))
    r.append(AreaRule("max/", MAX, "other"))
    return r^


def area_of(rules: List[AreaRule], path: StringSpan) -> Tuple[String, String]:
    """`path`'s product and area, or two empty strings for a path outside
    `Mojo/` and `max/` (the compiler's shared libraries, Bazel, CI)."""
    for ref r in rules:
        if path.startswith(r.prefix):
            return (r.product, r.area)
    return (String(), String())


@fieldwise_init
struct WeekCommit(Copyable, Movable):
    """One commit as `git log --name-only` printed it."""

    var sha: String
    var at: Int64
    """The committer's time, in microseconds: when the nightly sync put it
    on main."""
    var subject: String
    var paths: List[String]


def parse_week_log(output: String) -> List[WeekCommit]:
    """The commits of `git log --name-only --format='@@%H %ct %s'`, in
    git's order (newest first). Lines that fit neither a header nor a path
    are skipped."""
    var out = List[WeekCommit]()
    for line in output.split("\n"):
        if line.startswith("@@"):
            var rest = line[byte=2:]
            var a = rest.find(" ").or_else(-1)
            if a < 0:
                continue
            var b = rest.find(" ", a + 1).or_else(-1)
            var time = rest[byte = a + 1 : b] if b >= 0 else rest[byte = a + 1 :]
            var at: Int64
            try:
                at = Int64(Int(String(time))) * 1_000_000
            except:
                continue
            var subject = cut_subject(rest[byte = b + 1 :]) if b >= 0 else String()
            out.append(WeekCommit(String(rest[byte=:a]), at, subject^, List[String]()))
        elif line.byte_length() > 0 and len(out) > 0:
            out[len(out) - 1].paths.append(String(line))
    return out^


@fieldwise_init
struct Fact(Copyable, Movable):
    """One thing that happened in the week, as a row of `digest.modular`."""

    var id: String
    """What a draft's bullet cites: `c:<10 of sha>`, `mojo-cl:<n>`,
    `max-cl:<n>`, `n:<Mojo version>` or `tag:<name>`."""
    var kind: String
    """`commit`, `changelog`, `nightly` or `tag`."""
    var product: String
    """`mojo` or `max`."""
    var area: String
    """A commit's area (`area_rules`), a changelog entry's section heading,
    else empty."""
    var at: Int64
    """Microseconds; 0 for a changelog entry, which has no time of its own."""
    var sha: String
    """The commit; for a changelog entry, the week's last commit, where the
    entry reads as in `body`."""
    var title: String
    """A commit's subject, a changelog entry's first line, a version or a
    tag."""
    var body: String
    """A changelog entry's text (for a changed one, its first line and what
    it gained, then `WAS` and what it lost), a
    commit's busiest directories, a nightly's MAX version."""
    var change: String
    """`added` or `changed` for a changelog entry, else empty."""
    var files: Int64
    """Files a commit changed under its product's directory."""
    var notes: Bool
    """Whether a commit edited a nightly changelog: its author thought it
    worth telling users about."""
    var url: String


def _cut(s: String, n: Int) -> String:
    """`s` to at most `n` bytes on a codepoint boundary, marked when cut."""
    if s.byte_length() <= n:
        return s.copy()
    var out = String()
    for cp in s.codepoint_slices():
        if out.byte_length() + cp.byte_length() > n:
            break
        out += cp
    out += " […]"
    return out^


def _dir(path: String, depth: Int) -> String:
    """`path`'s directory, at most `depth` components deep."""
    var parts = path.split("/")
    var n = min(len(parts) - 1, depth)
    var out = String()
    for i in range(n):
        if i > 0:
            out += "/"
        out += parts[i]
    return out^


def _busiest(paths: List[String], prefix: String) -> String:
    """The three directories (four deep) under `prefix` with most of
    `paths`, as `dir (n), dir (n)`."""
    var names = List[String]()
    var counts = List[Int]()
    for ref p in paths:
        if not p.startswith(prefix):
            continue
        var d = _dir(p, 4)
        var at = -1
        for i in range(len(names)):
            if names[i] == d:
                at = i
                break
        if at < 0:
            names.append(d^)
            counts.append(1)
        else:
            counts[at] += 1
    var out = String()
    for _ in range(3):
        var best = -1
        for i in range(len(names)):
            if counts[i] > 0 and (best < 0 or counts[i] > counts[best]):
                best = i
        if best < 0:
            break
        if out.byte_length() > 0:
            out += ", "
        out += String(names[best], " (", counts[best], ")")
        counts[best] = 0
    return out^


def nightly_of(subject: String) -> Tuple[String, String]:
    """The Mojo and MAX versions a lockfile-pin commit names, or two empty
    strings for any other subject."""
    if not subject.startswith(PIN_PREFIX):
        return (String(), String())
    var rest = subject[byte = PIN_PREFIX.byte_length() :]
    var comma = rest.find(", MAX ").or_else(-1)
    if comma < 0:
        return (String(rest.strip()), String())
    return (String(rest[byte=:comma].strip()), String(rest[byte = comma + 6 :].strip()))


def is_bookkeeping(subject: String) -> Bool:
    """A sync bot's commit that changes nothing a reader would care about."""
    return subject == "Mark external PRs as merged"


def classify(rules: List[AreaRule], c: WeekCommit) -> Optional[Fact]:
    """`c` as a fact: a nightly for a lockfile pin, a commit of the product
    and area most of its files are in, or none for bookkeeping and for a
    commit that touched neither `Mojo/` nor `max/`. A tie goes to Mojo, and
    to the area listed first in `area_rules`."""
    if is_bookkeeping(c.subject):
        return None
    var pin = nightly_of(c.subject)
    if pin[0].byte_length() > 0:
        return Fact(
            String("n:", pin[0]), "nightly", MOJO, "", c.at, c.sha, pin[0],
            String("MAX ", pin[1]) if pin[1].byte_length() > 0 else String(),
            "", 0, False, String(REPO_URL, "/commit/", c.sha),
        )
    var products = [0, 0]
    var areas = List[String]()
    var counts = List[Int]()
    var notes = False
    for ref p in c.paths:
        if p == MOJO_CHANGELOG or p == MAX_CHANGELOG:
            notes = True
        var a = area_of(rules, p)
        if a[0].byte_length() == 0:
            continue
        products[0 if a[0] == MOJO else 1] += 1
        var key = String(a[0], "/", a[1])
        var at = -1
        for i in range(len(areas)):
            if areas[i] == key:
                at = i
                break
        if at < 0:
            areas.append(key^)
            counts.append(1)
        else:
            counts[at] += 1
    if products[0] + products[1] == 0:
        return None
    var product = String(MOJO) if products[0] >= products[1] else String(MAX)
    # The product's busiest area; among equals, the one `area_rules` lists
    # first (the order the rules are in is the order areas are told in).
    var best = String()
    var best_n = 0
    for ref r in rules:
        if r.product != product:
            continue
        var key = String(r.product, "/", r.area)
        for i in range(len(areas)):
            if areas[i] == key and counts[i] > best_n:
                best = r.area.copy()
                best_n = counts[i]
    var files = products[0] if product == MOJO else products[1]
    return Fact(
        String("c:", c.sha[byte=:10]), "commit", product, best, c.at, c.sha,
        c.subject,
        _busiest(c.paths, "Mojo/" if product == MOJO else "max/"),
        "", Int64(files), notes, String(REPO_URL, "/commit/", c.sha),
    )


@fieldwise_init
struct Entry(Copyable, Movable):
    """One bullet of a changelog file, under its `##` section."""

    var section: String
    var lines: List[String]

    def text(self) -> String:
        var out = String()
        for i in range(len(self.lines)):
            if i > 0:
                out += "\n"
            out += self.lines[i]
        return out^


def changelog_entries(text: String) -> List[Entry]:
    """The top-level bullets of a changelog file (`- ` at the start of a
    line, with the indented lines under it), each with the `##` heading it
    is under; `###` headings are kept as `## heading / ### heading`.
    Paragraphs outside a bullet, and the front matter, are not entries."""
    var out = List[Entry]()
    var h2 = String()
    var h3 = String()
    var open = False
    for line in text.split("\n"):
        # A bullet's code blocks are indented, so a `#` at the start of a
        # line is always a heading.
        if line.startswith("## "):
            h2 = String(line[byte=3:].strip())
            h3 = String()
            open = False
        elif line.startswith("### "):
            h3 = String(line[byte=4:].strip())
            open = False
        elif line.startswith("- "):
            var section = h2.copy()
            if h3.byte_length() > 0:
                section += String(" / ", h3)
            out.append(Entry(section^, [String(line)]))
            open = True
        elif open:
            if line.byte_length() == 0 or line.startswith(" ") or line.startswith("\t"):
                out[len(out) - 1].lines.append(String(line))
            else:
                open = False
    # Blank lines between bullets belong to neither.
    for ref e in out:
        while len(e.lines) > 1 and e.lines[len(e.lines) - 1].strip().byte_length() == 0:
            _ = e.lines.pop()
    return out^


def _words(e: Entry) -> List[String]:
    """The entry's words, in order, whatever its line breaks."""
    var out = List[String]()
    for ref line in e.lines:
        for w in line.split():
            out.append(String(w))
    return out^


def _flat(e: Entry) -> String:
    """The entry's words, one space apart: equal for two entries that only
    wrap their lines differently."""
    var out = String()
    for ref w in _words(e):
        if out.byte_length() > 0:
            out += " "
        out += w
    return out^


@fieldwise_init
struct WordDiff(Movable):
    """Which words of an old and a new entry their longest common
    subsequence keeps."""

    var common: Int
    var kept_old: List[Bool]
    var kept_new: List[Bool]


def word_diff(old: List[String], new: List[String]) -> WordDiff:
    """The longest common subsequence of two lists of words."""
    var n = len(old)
    var m = len(new)
    var w = m + 1
    var dp = List[Int32](length=(n + 1) * w, fill=0)
    for i in range(n - 1, -1, -1):
        for j in range(m - 1, -1, -1):
            if old[i] == new[j]:
                dp[i * w + j] = dp[(i + 1) * w + j + 1] + 1
            else:
                dp[i * w + j] = max(dp[(i + 1) * w + j], dp[i * w + j + 1])
    var kept_old = List[Bool](length=n, fill=False)
    var kept_new = List[Bool](length=m, fill=False)
    var i = 0
    var j = 0
    while i < n and j < m:
        if old[i] == new[j]:
            kept_old[i] = True
            kept_new[j] = True
            i += 1
            j += 1
        elif dp[(i + 1) * w + j] >= dp[i * w + j + 1]:
            i += 1
        else:
            j += 1
    return WordDiff(Int(dp[0]), kept_old^, kept_new^)


def changed_runs(words: List[String], kept: List[Bool]) -> String:
    """The words not kept, one line per run with up to `CONTEXT` kept words
    on each side and `…` where the entry goes on; runs fewer than twice
    that apart share a line."""
    var out = String()
    var n = len(words)
    var i = 0
    while i < n:
        if kept[i]:
            i += 1
            continue
        var end = i + 1
        var j = end
        while j < n:
            if not kept[j]:
                j += 1
                end = j
                continue
            var gap = 0
            while j + gap < n and kept[j + gap]:
                gap += 1
            if j + gap >= n or gap > 2 * CONTEXT:
                break
            j += gap
        var start = max(0, i - CONTEXT)
        var stop = min(n, end + CONTEXT)
        var line = String("… " if start > 0 else "")
        for k in range(start, stop):
            if k > start:
                line += " "
            line += words[k]
        if stop < n:
            line += " …"
        if out.byte_length() > 0:
            out += "\n"
        out += line
        i = end
    return out^


def changelog_diff(
    product: String, sha: String, old: String, new: String
) -> List[Fact]:
    """What the changelog `new` (the file at the week's last commit, `sha`)
    says that `old` (at the last commit before the week) didn't, as facts
    in the file's order. An entry whose words are an old entry's, however
    its lines are wrapped, is no fact. One that shares its first line, or
    half that entry's words, with an entry of `old` in the same section is
    `changed`: its body is its first line, then the runs of words it gained
    (`changed_runs`), then `WAS` and the runs of words it lost, so the
    draft can tell a corrected detail from news. Any other entry is
    `added`, with its whole text. Entries `old` had and `new` lacks
    (dropped, or moved to a release's page when the nightly changelog is
    reset) are not facts."""
    var before = changelog_entries(old)
    var after = changelog_entries(new)
    var known = Dict[String, Bool]()
    var old_words = List[List[String]]()
    for ref e in before:
        known[_flat(e)] = True
        old_words.append(_words(e))
    var out = List[Fact]()
    var url = String(MOJO_CHANGELOG_URL) if product == MOJO else String(MAX_CHANGELOG_URL)
    var n = 0
    for ref e in after:
        if _flat(e) in known:
            continue
        n += 1
        var change = String("added")
        var body = e.text()
        var words = _words(e)
        var best = -1
        var best_common = 0
        for k in range(len(before)):
            if before[k].section != e.section:
                continue
            var common = word_diff(old_words[k], words).common
            var same_first = before[k].lines[0] == e.lines[0]
            if (same_first or common * 2 >= len(old_words[k])) and (
                best < 0 or common > best_common
            ):
                best = k
                best_common = common
        if best >= 0:
            var d = word_diff(old_words[best], words)
            change = String("changed")
            body = String(
                e.lines[0], "\n", _cut(changed_runs(words, d.kept_new), BODY_MAX // 2)
            )
            var lost = changed_runs(old_words[best], d.kept_old)
            if lost.byte_length() > 0:
                body += String(WAS, _cut(lost, BODY_MAX // 2))
        out.append(Fact(
            String(product, "-cl:", n), "changelog", product, e.section, 0, sha,
            _cut(String(e.lines[0][byte=2:].strip()), 200), _cut(body, BODY_MAX),
            change, 0, False, url,
        ))
    return out^


def tag_product(tag: String) -> String:
    """Which product a release tag is of: `max/v26.7.0` is MAX's, and
    `mojo/v1.2.0` and the older `modular/v26.2.0` Mojo's."""
    return String(MAX) if tag.startswith("max/") else String(MOJO)
