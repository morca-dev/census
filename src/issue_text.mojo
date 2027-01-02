"""The editor's text of an issue of This Week in Mojo: what they write by
hand in the console (/editor/weekly/<week>), around placeholders that
weekly_digest fills in when it assembles the issue.

A placeholder is a line of its own, `{{mojo}}`. The run puts that section
there and touches nothing else, so the editor's words are published as
they wrote them, on the site and in Kit's draft alike. Moving a
placeholder moves its section; without it the section is left out. A
week without a text gets `default_text`, every section in the usual
order.

One JSON file per week, `<root>/issues/<week>.json`, beside the spotlight
queue (`spotlight_queue.queue_root`): the console is the only writer and
the pipeline only reads.
"""

from morca import Week
from morca.civil import days_from_civil
from objectstore.fileio import FileIOResolver

from command import make_dirs
from issue import inline_text
from jscan import Range, field, micros_to_iso, text
from lake import json_quote


@fieldwise_init
struct IssueText(Copyable, Movable):
    var week: String
    """`2026-W53`."""
    var text: String
    """Markdown, with placeholders."""
    var saved_at: Int64
    """Seconds since the epoch."""
    var saved_by: String


def placeholders() -> List[Tuple[String, String]]:
    """Each placeholder's name, in the usual order, and what it stands for."""
    return [
        ("intro", "a short intro, written by the model"),
        ("mojo", "the Mojo section, written by the model"),
        ("max", "the MAX section, written by the model"),
        ("nightlies", "the week's nightlies and releases"),
        ("spotlight", "the library spotlight, from the queue if it has one"),
        ("ecosystem", "the census: new and rising libraries, releases"),
        ("forge", "packages new and updated on mojo-forge"),
        ("forum", "the forum's threads of the week, summarized by the model"),
        ("blogs", "the week's blog posts"),
    ]


def default_text() -> String:
    """Every section in the usual order and nothing else."""
    var out = String()
    for p in placeholders():
        if out:
            out += "\n"
        out.write("{{", p[0], "}}\n")
    return out^


def _known(name: String) -> Bool:
    for p in placeholders():
        if p[0] == name:
            return True
    return False


def placeholder_of(line: String) -> String:
    """The name in a line that is only `{{name}}`, in lower case; "" for any
    other line."""
    var l = String(line.strip())
    if not l.startswith("{{") or not l.endswith("}}") or l.byte_length() < 5:
        return String()
    var name = String(String(l[byte = 2 : l.byte_length() - 2]).strip()).lower()
    if "{" in name or "}" in name:
        return String()
    return name


def _add(mut out: String, block: String):
    """Appends `block`, a blank line after what is there; nothing for a
    blank one."""
    var b = String(block.strip("\n"))
    if b.strip():
        if out:
            out += "\n\n"
        out += b


def fill(body: String, sections: Dict[String, String]) -> String:
    """`body` with each placeholder line replaced by its section, blocks a
    blank line apart. An empty section leaves nothing, and so does a
    placeholder there is no section for: `{{…}}` is never published.
    mojo-forge's section is a part of the census's (`###`) only right after
    it; anywhere else it is one of its own (`##`)."""
    var out = String()
    var para = String()
    var after = String()

    for line in body.split("\n"):
        var name = placeholder_of(String(line))
        if not name:
            para.write(line, "\n")
            continue
        if para.strip():
            _add(out, para)
            after = String()
        para = String()
        var section = sections.get(name, String())
        if name == "forge" and after != "ecosystem" and section.startswith("### "):
            var own = String(section[byte=1:])
            section = own^
        if section.strip():
            _add(out, section)
            after = name
    _add(out, para)
    out += "\n"
    return out^


def make_mine(body: String, name: String, section: String) -> String:
    """`body` with its first `{{name}}` line replaced by `section`, as `fill`
    would put it there, and the other placeholders kept: the section is then
    the editor's own words, which no run changes. `body` as it is when it
    has no such line or the section is empty."""
    if not section.strip():
        return body
    var out = String()
    var done = False
    var after = String()
    for l in body.split("\n"):
        var line = String(l)
        var p = placeholder_of(line)
        if p == name and not done:
            done = True
            var own = String(section.strip("\n"))
            if name == "forge" and after != "ecosystem" and own.startswith("### "):
                var up = String(own[byte=1:])
                own = up^
            if out and not out.endswith("\n\n"):
                out += "\n"
            out.write(own, "\n\n")
            continue
        if done and out.endswith("\n\n") and not line.strip():
            continue
        if line.strip():
            after = p
        out.write(line, "\n")
    return String(out.strip("\n"), "\n")


def problems(body: String) -> List[String]:
    """What in `body` won't come out as it looks: a placeholder that doesn't
    exist, is there twice, or shares its line with text."""
    var out = List[String]()
    var seen = Dict[String, Bool]()
    for l in body.split("\n"):
        var line = String(l)
        var name = placeholder_of(line)
        if not name:
            if "{{" in line and "}}" in line:
                out.append(String("A placeholder has to be on a line of its own: ", line.strip()))
            continue
        if not _known(name):
            out.append(String("There is no placeholder {{", name, "}}; the line will be left out."))
        elif name in seen:
            out.append(String("{{", name, "}} is there twice, and so will the section be."))
        seen[name] = True
    return out^


def left_out(body: String) -> List[String]:
    """The placeholders `body` doesn't have, whose sections the issue goes
    without."""
    var have = Dict[String, Bool]()
    for l in body.split("\n"):
        have[placeholder_of(String(l))] = True
    var out = List[String]()
    for p in placeholders():
        if p[0] not in have:
            out.append(p[0])
    return out^


def summary_of(md: String, fallback: String) -> String:
    """The issue's first paragraph on one line, as plain text (no `**`, `*`,
    `` ` `` or links' URLs): what the site's cards, the feed and the email's
    preview show. `fallback` when the issue has none."""
    var para = String()
    for l in md.split("\n"):
        var line = String(l.strip())
        if not line or line.startswith("#") or line.startswith("- "):
            if para:
                break
            continue
        if para:
            para += " "
        para += line
    if not para:
        return fallback
    return inline_text(para)


# ── weeks ────────────────────────────────────────────────────────────────────


def week_at(secs: Int64) raises -> Week:
    """The ISO week (UTC) `secs`, seconds since the epoch, is in."""
    var iso = micros_to_iso(secs * 1_000_000)
    return Week.containing(Int(String(iso[byte=0:4])), Int(String(iso[byte=5:7])), Int(String(iso[byte=8:10])), 0)


def week_start(week: Week) -> Int64:
    """The week's Monday at 00:00 UTC, in seconds since the epoch."""
    var d = week.monday()
    return days_from_civil(d.year, d.month, d.day) * 86400


def valid_week(week: String) -> Bool:
    """Whether `week` is written as `2026-W53` and is a week of its year."""
    try:
        return String(Week.parse(week)) == week
    except:
        return False


# ── the files ────────────────────────────────────────────────────────────────


def text_path(root: String, week: String) raises -> String:
    if not valid_week(week):
        raise Error("not a week: ", week)
    return String(root, "/issues/", week, ".json")


def save_text(root: String, t: IssueText) raises:
    var p = text_path(root, t.week)
    if "://" not in p:
        make_dirs(String(p[byte = 0 : p.rfind("/").or_else(0)]))
    var data = String(
        '{"week":', json_quote(t.week), ',"saved_at":', t.saved_at, ',"saved_by":',
        json_quote(t.saved_by), ',"text":', json_quote(t.text), "}\n",
    )
    FileIOResolver().write(p, data.as_bytes())


def load_text(root: String, week: String) raises -> Optional[IssueText]:
    """The week's text; None when nobody saved one. Raises when there is one
    that doesn't read: publishing without the editor's words would lose
    them from the email, which is made once."""
    var io = FileIOResolver()
    var p = text_path(root, week)
    if not io.exists(p):
        return None
    var body = io.read_text(p)
    var b = body.as_bytes()
    var all = Range(0, len(b))
    if text(b, field(b, all, "week")) != week:
        raise Error(p, ": not the text of ", week)
    var at = field(b, all, "saved_at")
    return IssueText(
        week, text(b, field(b, all, "text")),
        Int64(Int(String(StringSpan(unsafe_from_utf8=b[at.start : at.end])))),
        text(b, field(b, all, "saved_by")),
    )


def remove_text(root: String, week: String) raises:
    var io = FileIOResolver()
    var p = text_path(root, week)
    if io.exists(p):
        io.delete(p)
