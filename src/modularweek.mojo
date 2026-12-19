"""Reads a week of modular/modular from git, for `digest.modular`.

`read_week` keeps a bare clone without file contents in `WEEKLY_WORKDIR`
(default `$TMPDIR/weekly_digest`; `history.git_clone`, with its timeout
and retries), fetches main into it, and runs one `git log --first-parent
--name-only` over the week's commits by committer time, which is when the
nightly sync put them on main. It reads the two nightly changelogs at the
last commit before the week and at the week's last one (`git show`, which
fetches just those four files) and the tags made in the week. What they
say is turned into facts by `weekdigest`.

mojo.commits isn't the source, though it has modular/modular: it keeps
each commit's subject but not the paths it changed (only how many lines of
which kind of file, `filemix`), and the areas are decided by path. It reads
the same first-parent history, 26,318 commits to 2026-12-10 against the
72,333 GitHub counts. The rest came in through merges' second parents:
27,116 through the two merges that brought in Mojo's and MAX's earlier
histories (2026-08-18 and 2026-10-22), most of the others through the 2025
preview merges, and a few a day through the sync's "Mark external PRs as
merged" merges, whose side commits are the contributors' own branch: their
change is already on main as the synced commit, and the merge changes no
file. So a week's first-parent commits are all of its changes.
"""

from std.os import getenv
from std.os.path import isdir

from command import STDERR_DROP, STDERR_MERGE, git
from history import TAG_FORMAT, git_clone, git_net, git_timeout_ms, parse_tags, safe_repo
from weekdigest import (
    MAX,
    MAX_CHANGELOG,
    MOJO,
    MOJO_CHANGELOG,
    REPO_URL,
    Fact,
    area_rules,
    changelog_diff,
    classify,
    parse_week_log,
    tag_product,
)


comptime REPO = "modular/modular"
comptime HEAD_REF = "refs/digest/head"
"""Where the fetched main is kept in the clone."""
comptime WEEK_LOG_FORMAT = "--format=@@%H %ct %s"


def workdir() -> String:
    """`WEEKLY_WORKDIR`, else `$TMPDIR/weekly_digest`."""
    var d = getenv("WEEKLY_WORKDIR")
    if d:
        return d
    return String(getenv("TMPDIR", "/tmp").rstrip("/"), "/weekly_digest")


def _fetch(dir: String) raises -> Tuple[Int, String]:
    var args = git_net()
    for a in ["-C", dir, "fetch", "--quiet", "--filter=blob:none", "--tags", "origin", String("+HEAD:", HEAD_REF)]:
        args.append(String(a))
    return git(args, git_timeout_ms(), STDERR_MERGE)


def sync_clone(repo: String = REPO) raises -> String:
    """The clone's directory, with `repo`'s main as of now at `HEAD_REF`.
    A clone already there (an earlier week of the same backfill) is only
    fetched into; one that can't be is cloned again."""
    if not safe_repo(repo):
        raise Error("not a repository name: ", repo)
    var dir = String(workdir(), "/", repo.replace("/", "__"), ".git")
    if isdir(dir):
        var f = _fetch(dir)
        if f[0] == 0:
            return dir^
    var c = git_clone(repo, dir, ["--filter=blob:none", "--single-branch"])
    if c[0] != 0:
        raise Error("git clone ", repo, " failed: ", c[1])
    var f = _fetch(dir)
    if f[0] != 0:
        raise Error("git fetch ", repo, " failed: ", f[1].strip())
    return dir^


def _iso(seconds: Int64) -> String:
    """`seconds` since the epoch as git reads a date: `@<seconds>`."""
    return String("@", seconds)


def _last_before(dir: String, seconds: Int64) raises -> String:
    """The newest first-parent commit made before `seconds`, or "" if the
    history starts later."""
    var r = git(
        ["-C", dir, "rev-list", "-1", "--first-parent", String("--before=", _iso(seconds - 1)), HEAD_REF],
        stderr=STDERR_DROP,
    )
    if r[0] != 0:
        raise Error("git rev-list failed in ", dir)
    return String(r[1].strip())


def _show(dir: String, sha: String, file: String) raises -> String:
    """`file` at `sha`, or "" if it isn't there (or `sha` is empty). In a
    clone without file contents this fetches the one file."""
    if sha.byte_length() == 0:
        return String()
    var args = git_net()
    for a in ["-C", dir, "show", String(sha, ":", file)]:
        args.append(String(a))
    var r = git(args, git_timeout_ms(), STDERR_DROP)
    if r[0] != 0:
        return String()
    return r[1]


@fieldwise_init
struct WeekFacts(Movable):
    """What `read_week` found."""

    var facts: List[Fact]
    var commits: Int
    """Commits on main in the week, before any was left out."""
    var from_sha: String
    """The last commit before the week ("" if none)."""
    var to_sha: String
    """The week's last commit ("" for a week without commits)."""


def read_week(start: Int64, end: Int64, repo: String = REPO) raises -> WeekFacts:
    """The facts of the week from `start` to `end` (seconds since the
    epoch, `end` excluded): the nightlies and releases, then each
    product's changelog entries, then its commits, oldest first."""
    var dir = sync_clone(repo)
    var from_sha = _last_before(dir, start)
    var to_sha = _last_before(dir, end)
    var facts = List[Fact]()
    if to_sha.byte_length() == 0 or to_sha == from_sha:
        return WeekFacts(facts^, 0, from_sha^, String())
    # `--since` and `--until` compare committer times, as `--before` above.
    var log = git([
        "-C", dir, "-c", "core.quotepath=off", "log", "--first-parent", "--name-only", WEEK_LOG_FORMAT,
        String("--since=", _iso(start)), String("--until=", _iso(end - 1)),
        HEAD_REF,
    ])
    if log[0] != 0:
        raise Error("git log failed in ", dir)
    var commits = parse_week_log(log[1])
    var rules = area_rules()
    var nightlies = List[Fact]()
    var by_product = [List[Fact](), List[Fact]()]
    for i in reversed(range(len(commits))):
        var f = classify(rules, commits[i])
        if not f:
            continue
        if f.value().kind == "nightly":
            nightlies.append(f.take())
        elif f.value().product == MOJO:
            by_product[0].append(f.take())
        else:
            by_product[1].append(f.take())
    var tags = git(["-C", dir, "for-each-ref", String("--format=", TAG_FORMAT), "refs/tags"])
    if tags[0] != 0:
        raise Error("git for-each-ref failed in ", dir)
    for ref t in parse_tags(repo, tags[1]):
        if t.tagged_at >= start * 1_000_000 and t.tagged_at < end * 1_000_000:
            facts.append(Fact(
                String("tag:", t.tag), "tag", tag_product(t.tag), "", t.tagged_at,
                t.commit, t.tag, "", "", 0, False,
                String(REPO_URL, "/releases/tag/", t.tag),
            ))
    for ref n in nightlies:
        facts.append(n.copy())
    var files = [String(MOJO_CHANGELOG), String(MAX_CHANGELOG)]
    var products = [String(MOJO), String(MAX)]
    for p in range(2):
        var notes = changelog_diff(
            products[p], to_sha, _show(dir, from_sha, files[p]), _show(dir, to_sha, files[p])
        )
        for ref f in notes:
            facts.append(f.copy())
        for ref f in by_product[p]:
            facts.append(f.copy())
    return WeekFacts(facts^, len(commits), from_sha^, to_sha^)
