"""The Spotlight section of This Week in Mojo: one active community
library a week, never one an earlier week had.

`candidates` ranks the libraries that were busy in the week, counted the
way the ecosystem section counts them (`model.libraries`, incidental Mojo
repos and Modular's own left out): at least `MIN_COMMITS` commits in the
week and `MIN_STARS` stars, a description, not archived. The score is the
week's commits (at most `COMMITS_CAP`, so one bulk import doesn't win)
plus twice the stars gained in the week; ties go to the one with more
stars. weekly_digest's spotlight step takes the best one no week has had
(`digest.spotlights`), and GLM 5.3 writes two short paragraphs about it
(`write_spotlight`) from the census's numbers, the week's commit subjects
and its README. The model is told to use only that material.
"""

from cols import col, i64_at, str_at
from draft import MODEL, ask_body
from ecosystem import _week_activity
from fetch import raw_file
from incidental import is_incidental
from jscan import Range, field, micros_to_iso, text
from lake import json_quote, try_load
from model import libraries
from overview import Builder

comptime SITE = "https://mojourney.dev"
comptime MIN_COMMITS = 3
comptime MIN_STARS = 5
comptime COMMITS_CAP = 30
comptime SUBJECTS_SHOWN = 40
comptime README_BYTES = 8000
comptime MIN_WORDS = 40
comptime MAX_WORDS = 250
comptime MAX_TOKENS = 16000

comptime SYSTEM = (
    "You write the Spotlight section of This Week in Mojo, a weekly"
    " newsletter for people who write Mojo. Each week it introduces one"
    " open-source Mojo project from the community. An editor revises your"
    " text before it is sent.\n"
    "\n"
    "The user message describes the project: facts from the census of"
    " public Mojo repositories (stars, commits, lines of Mojo, the Mojo"
    " version it uses, how many other census repositories depend on it),"
    " the subjects of its commits this week, and the start of its README.\n"
    "\n"
    "Write two short paragraphs, 80 to 150 words in all. The first says what"
    " the project is and does and who would use it. The second says what"
    " changed in it this week, from the commit subjects, in plain words;"
    " leave out merges, typo fixes and version bumps unless that is all"
    " there was.\n"
    "\n"
    "Use only what the material says. Don't guess at features, performance,"
    " users or plans, and don't compare it with other projects unless the"
    " README does. No praise words (amazing, powerful, blazing, exciting)."
    " No headings, lists or links, and don't open with the project's name"
    " as a title. Code names in `backticks`. Separate the paragraphs with a"
    " blank line."
)

comptime SCHEMA = (
    '{"type":"object","properties":{"text":{"type":"string"}},'
    '"required":["text"],"additionalProperties":false}'
)


@fieldwise_init
struct Candidate(Copyable, Movable):
    var repo: String
    """Its current name."""
    var description: String
    var stars: Int64
    var gained: Int64
    """Stars gained in the week."""
    var week_commits: Int
    var subjects: List[String]
    """The week's commit subjects, newest first, at most `SUBJECTS_SHOWN`."""
    var license: String
    var mojo_version: String
    var first_commit: Int64
    """Microseconds since the epoch."""
    var commits: Int
    var mojo_lines: Int64
    var used_by: Int
    var topics: List[String]
    var score: Int64


def owner_left_out(repo: String) -> Bool:
    """Modular's own repositories: the issue's first section covers them."""
    var owner = String(repo.split("/")[0]).lower()
    return owner == "modular" or owner == "modularml"


def rank(mut cands: List[Candidate]):
    """Best first: score, then stars, then name."""
    for i in range(1, len(cands)):
        var j = i
        while j > 0:
            ref a = cands[j - 1]
            ref b = cands[j]
            var swap = (
                a.score < b.score
                or (a.score == b.score and a.stars < b.stars)
                or (a.score == b.score and a.stars == b.stars and a.repo > b.repo)
            )
            if not swap:
                break
            cands.swap_elements(j - 1, j)
            j -= 1


def candidates(start: Int64, used: Dict[String, Bool]) raises -> List[Candidate]:
    """The libraries that may be the spotlight of the week whose Monday
    00:00 UTC is `start` (seconds since the epoch), best first; `used` holds
    the lowercased names earlier spotlights had, which are left out."""
    var first_day = Int(start // 86400)
    var last_day = first_day + 6
    var lo = start * 1_000_000
    var hi = (start + 7 * 86400) * 1_000_000
    var b = Builder(last_day + 1)
    var libs = libraries(b)
    var name_of = Dict[String, String]()
    var lib_at = Dict[String, Int]()
    for i in range(len(libs)):
        ref l = libs[i]
        lib_at[l.repo] = i
        name_of[l.repo.lower()] = l.repo
        for ref a in l.aliases:
            name_of[a.lower()] = l.repo

    # The week's commits, by current name.
    var counts = Dict[String, Int]()
    var subjects = Dict[String, List[String]]()
    var subject_at = Dict[String, List[Int64]]()
    var t = try_load("mojo", "commits")
    if t:
        for bt in t.value().scan().select(["repo", "committed_at", "subject"]).to_batches():
            var c_repo = col(bt, "repo")
            var c_at = col(bt, "committed_at")
            var c_subject = col(bt, "subject")
            for r in range(bt.num_rows):
                var at = i64_at(bt.column(c_at), r)
                if at < lo or at >= hi:
                    continue
                var key = str_at(bt.column(c_repo), r).lower()
                if key not in name_of:
                    continue
                var cur = name_of[key]
                counts[cur] = counts.get(cur, 0) + 1
                if cur not in subjects:
                    subjects[cur] = List[String]()
                    subject_at[cur] = List[Int64]()
                subjects[cur].append(str_at(bt.column(c_subject), r))
                subject_at[cur].append(at)

    var gained = Dict[String, Int64]()
    var days = Dict[Int, Bool]()
    for e in _week_activity(first_day, last_day, days).items():
        var key = e.key.lower()
        if key in name_of and e.value.stars > 0:
            var cur = name_of[key]
            gained[cur] = gained.get(cur, 0) + e.value.stars

    var out = List[Candidate]()
    for e in counts.items():
        ref l = libs[lib_at[e.key]]
        if (
            e.value < MIN_COMMITS
            or l.stars < MIN_STARS
            or l.archived
            or l.renamed_to.byte_length() > 0
            or String(l.description.strip()).byte_length() == 0
            or owner_left_out(l.repo)
            or is_incidental(l.found_by, l.mojo_lines, l.commits)
        ):
            continue
        var was_used = l.repo.lower() in used
        for ref a in l.aliases:
            if a.lower() in used:
                was_used = True
        if was_used:
            continue
        var g = gained.get(l.repo, 0)
        out.append(Candidate(
            l.repo, String(l.description.strip()), l.stars, g, e.value,
            _newest(subjects[e.key], subject_at[e.key]), l.license, l.mojo_version,
            l.first_commit, l.commits, l.mojo_lines, len(l.used_by), l.topics.copy(),
            Int64(min(e.value, COMMITS_CAP)) + 2 * g,
        ))
    rank(out)
    return out^


def _newest(subjects: List[String], at: List[Int64]) -> List[String]:
    """`subjects`, newest first, without empty or repeated ones, at most
    `SUBJECTS_SHOWN`."""
    var idx = List[Int]()
    for i in range(len(subjects)):
        idx.append(i)
    for i in range(1, len(idx)):
        var j = i
        while j > 0 and at[idx[j - 1]] < at[idx[j]]:
            idx.swap_elements(j - 1, j)
            j -= 1
    var out = List[String]()
    var seen = Dict[String, Bool]()
    for i in idx:
        var s = String(subjects[i].strip())
        if s.byte_length() == 0 or s in seen:
            continue
        seen[s] = True
        out.append(s^)
        if len(out) >= SUBJECTS_SHOWN:
            break
    return out^


def readme(repo: String) raises -> String:
    """The start of the repository's README from its default branch, at
    most `README_BYTES` (cut at a line), or "" without one."""
    var body = String()
    for name in ["README.md", "readme.md", "Readme.md", "README.markdown", "README"]:
        body = raw_file(repo, "HEAD", name)
        if body:
            break
    if body.byte_length() <= README_BYTES:
        return body^
    var b = body.as_bytes()
    var cut = README_BYTES
    while cut > 0 and b[cut] != 0x0A:
        cut -= 1
    if cut == 0:
        cut = README_BYTES
        while cut > 0 and (b[cut] & 0xC0) == 0x80:
            cut -= 1
    return String(StringSpan(unsafe_from_utf8=Span(b)[0:cut]), "\n[…]")


def _iso_date(micros: Int64) -> String:
    return String(micros_to_iso(micros)[byte=0:10])


def material(c: Candidate, readme_text: String) -> String:
    """The user message: the census's facts, the week's commit subjects and
    the README."""
    var out = String("Project: ", c.repo, " (https://github.com/", c.repo, ")\n")
    out += String("Description: ", c.description, "\n")
    out += String("Stars: ", c.stars, " (", c.gained, " gained this week)\n")
    if c.license:
        out += String("License: ", c.license, "\n")
    if c.first_commit > 0:
        out += String("First commit with Mojo: ", _iso_date(c.first_commit), "\n")
    out += String("Commits: ", c.commits, " in all, ", c.week_commits, " this week\n")
    out += String("Lines of Mojo: ", c.mojo_lines, "\n")
    if c.mojo_version:
        out += String("Mojo version it uses: ", c.mojo_version, "\n")
    if c.used_by > 0:
        out += String("Census repositories that depend on it: ", c.used_by, "\n")
    if len(c.topics) > 0:
        var t = String()
        for ref x in c.topics:
            if t:
                t += ", "
            t += x
        out += String("GitHub topics: ", t, "\n")
    out += "\nCommit subjects this week, newest first:\n"
    for ref s in c.subjects:
        out += String("- ", s, "\n")
    out += "\nREADME (start):\n\n"
    out += readme_text if readme_text else String("(none)")
    return out^


def request_body(user: String) -> String:
    return String(
        '{"model":', json_quote(MODEL),
        ',"max_tokens":', MAX_TOKENS,
        ',"reasoning_effort":"low"',
        ',"response_format":{"type":"json_schema","json_schema":{"name":"spotlight","schema":', SCHEMA, "}}",
        ',"messages":[{"role":"system","content":', json_quote(SYSTEM),
        '},{"role":"user","content":', json_quote(user), "}]}",
    )


def clean_text(s: String) -> String:
    """The model's text as the section's paragraphs: each line without
    what the issue's Markdown would read as a heading or a list item,
    paragraphs separated by one blank line."""
    var out = String()
    var blank = False
    for line in s.split("\n"):
        var l = String(String(line).strip())
        while l.startswith("#") or l.startswith("- ") or l.startswith("* "):
            l = String(String(l[byte=1:]).lstrip())
        if l.byte_length() == 0:
            blank = out.byte_length() > 0
            continue
        if out.byte_length() > 0:
            out += "\n\n" if blank else " "
        blank = False
        out += l
    return out^


def words(s: String) -> Int:
    var n = 0
    for w in s.split():
        if String(w).byte_length() > 0:
            n += 1
    return n


@fieldwise_init
struct Written(Copyable, Movable):
    var text: String
    """Empty when no answer was usable; `error` says why."""
    var error: String
    var raw: String
    var input_tokens: Int64
    var output_tokens: Int64
    var calls: Int


def parse_text(answer: String) raises -> String:
    """The `text` of the model's JSON, cleaned (`clean_text`); raises when
    it isn't there or is too short or too long."""
    var b = answer.as_bytes()
    var r = field(b, Range(0, len(b)), "text")
    if not r.found():
        raise Error("the answer is not the JSON object asked for")
    var t = clean_text(text(b, r))
    var n = words(t)
    if n < MIN_WORDS or n > MAX_WORDS:
        raise Error("the text has ", n, " words, not ", MIN_WORDS, " to ", MAX_WORDS)
    return t^


def write_spotlight(user: String) raises -> Written:
    """Asks the model for the section's text, once more if the first answer
    isn't usable."""
    var out = Written(String(), String(), String(), 0, 0, 0)
    var body = request_body(user)
    for _ in range(2):
        var a = ask_body(body)
        out.calls += 1
        out.input_tokens += a.input_tokens
        out.output_tokens += a.output_tokens
        if a.error.byte_length() > 0:
            out.error = a.error.copy()
            continue
        out.raw = a.text.copy()
        try:
            out.text = parse_text(a.text)
            out.error = String()
            return out^
        except e:
            out.error = String(e)
    return out^


def spotlight_markdown(repo: String, stars: Int64, text: String) -> String:
    """The section: a heading naming the library, the text, and links."""
    return String(
        "## Spotlight: ", repo, "\n\n", text.strip(), "\n\n",
        "[", repo, " on GitHub](https://github.com/", repo, ") · [on Mojourney](",
        SITE, "/repos/", repo, ") · ", stars, " stars\n",
    )
