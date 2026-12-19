"""The editor's spotlight queue: spotlights written or edited by hand in
the console (/editor/spotlights), each with a priority, for weekly_digest's
spotlight step to use before it picks one by itself.

One JSON file per library, `<root>/spotlights/<owner>/<name>.json`, where
the root is beside the warehouse (`queue_root`): `s3://bucket/editor` for
`s3://bucket/warehouse`. The console is the only writer and the pipeline
only reads, so no table and no commit are needed; files outside the
warehouse are also safe from its maintenance. An entry's `text` is the
section's paragraphs, as `spotlight.spotlight_markdown` takes them.

The step takes the entry with the highest priority (the oldest saved
first among equals) whose library no week has had as its spotlight;
`priority` 0 or less parks an entry: it is kept but never taken.
"""

from std.os import getenv
from std.os.path import exists

from command import make_dirs

from objectstore.fileio import FileIOResolver

from jscan import Range, field, text
from lake import json_quote


@fieldwise_init
struct Queued(Copyable, Movable):
    var repo: String
    """The library's name as it was saved (`owner/name`)."""
    var text: String
    var priority: Int
    var saved_at: Int64
    """Seconds since the epoch."""
    var saved_by: String


def queue_root() -> String:
    """`CONSOLE_EDITOR_DIR`, else the warehouse's sibling `editor`."""
    var d = getenv("CONSOLE_EDITOR_DIR")
    if d:
        return String(d.rstrip("/"))
    var w = String(getenv("MORCA_WAREHOUSE", "build/warehouse").rstrip("/"))
    if w.endswith("/warehouse"):
        return String(w[byte = 0 : w.byte_length() - 9], "editor")
    return String(w, "-editor")


def valid_repo(repo: String) -> Bool:
    """`owner/name` with GitHub's characters only."""
    var parts = repo.split("/")
    if len(parts) != 2:
        return False
    for p in parts:
        var b = p.as_bytes()
        if len(b) == 0 or len(b) > 100 or String(p) == "." or String(p) == "..":
            return False
        for c in b:
            if not (
                (c >= UInt8(ord("a")) and c <= UInt8(ord("z")))
                or (c >= UInt8(ord("A")) and c <= UInt8(ord("Z")))
                or (c >= UInt8(ord("0")) and c <= UInt8(ord("9")))
                or c == UInt8(ord("-"))
                or c == UInt8(ord("_"))
                or c == UInt8(ord("."))
            ):
                return False
    return True


def entry_path(root: String, repo: String) raises -> String:
    if not valid_repo(repo):
        raise Error("not a repository name: ", repo)
    return String(root, "/spotlights/", repo.lower(), ".json")


def encode(q: Queued) -> String:
    return String(
        '{"repo":', json_quote(q.repo), ',"priority":', q.priority,
        ',"saved_at":', q.saved_at, ',"saved_by":', json_quote(q.saved_by),
        ',"text":', json_quote(q.text), "}\n",
    )


def _int(b: Span[UInt8, _], r: Range) -> Int:
    if not r.found():
        return 0
    try:
        return Int(String(StringSpan(unsafe_from_utf8=b[r.start : r.end])))
    except:
        return 0


def decode(body: String) raises -> Queued:
    var b = body.as_bytes()
    var all = Range(0, len(b))
    var repo = text(b, field(b, all, "repo"))
    if not valid_repo(repo):
        raise Error("a queue entry without a repository")
    return Queued(
        repo, text(b, field(b, all, "text")), _int(b, field(b, all, "priority")),
        Int64(_int(b, field(b, all, "saved_at"))), text(b, field(b, all, "saved_by")),
    )


def save(root: String, q: Queued) raises:
    var data = encode(q)
    var p = entry_path(root, q.repo)
    if "://" not in p:
        make_dirs(String(p[byte = 0 : p.rfind("/").or_else(0)]))
    FileIOResolver().write(p, data.as_bytes())


def remove(root: String, repo: String) raises:
    var io = FileIOResolver()
    var p = entry_path(root, repo)
    if io.exists(p):
        io.delete(p)


def load(root: String, repo: String) raises -> Optional[Queued]:
    var io = FileIOResolver()
    var p = entry_path(root, repo)
    if not io.exists(p):
        return None
    return decode(io.read_text(p))


def before(a: Queued, b: Queued) -> Bool:
    """Whether `a` is taken before `b`: higher priority, then saved
    earlier, then by name."""
    if a.priority != b.priority:
        return a.priority > b.priority
    if a.saved_at != b.saved_at:
        return a.saved_at < b.saved_at
    return a.repo.lower() < b.repo.lower()


def sort_queue(mut qs: List[Queued]):
    for i in range(1, len(qs)):
        var j = i
        while j > 0 and before(qs[j], qs[j - 1]):
            qs.swap_elements(j - 1, j)
            j -= 1


def load_all(root: String) raises -> List[Queued]:
    """Every entry, in the order the step takes them; a file that doesn't
    read is left out, with a line on stdout."""
    var io = FileIOResolver()
    var out = List[Queued]()
    var prefix = String(root, "/spotlights/")
    if "://" not in prefix and not exists(prefix):
        return out^
    for ref p in io.list(prefix):
        if not p.endswith(".json"):
            continue
        try:
            out.append(decode(io.read_text(p)))
        except e:
            print("spotlight queue: skipping", p, ":", e)
    sort_queue(out)
    return out^
