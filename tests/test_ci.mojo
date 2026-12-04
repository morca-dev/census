# mojo.migration_ci rows: GitHub's workflow runs of a commit read into a
# row, which migrations are due to be asked about, answers merged into what
# is stored and read back as written, and the counts per Mojo version the
# Migrations page shows. No network.

from std.testing import assert_equal, assert_false, assert_true, TestSuite

from ci import (
    MAX_AGE_DAYS,
    CiRow,
    by_repo,
    ci_at,
    ci_batch,
    ci_by_version,
    ci_rows,
    merge_ci,
    parse_runs,
    select_due,
)
from model import Migration
from overview import DAY_US

# bgreni/EmberJson's commit to 1.2.0.dev2026092905, as GitHub lists it: the
# repository's own workflow and code scanning's default setup.
comptime RUNS = """{"total_count": 2, "workflow_runs": [
 {"id": 1, "name": "CI", "path": ".github/workflows/CI.yml", "event": "push",
  "status": "completed", "conclusion": "success", "run_attempt": 1},
 {"id": 2, "name": "Push on main", "path": "dynamic/github-code-scanning/codeql",
  "event": "dynamic", "status": "completed", "conclusion": "failure", "run_attempt": 1}
]}"""


def _runs(items: List[String]) -> String:
    """A reply listing one run per `status/conclusion` of `items`."""
    var out = String('{"total_count": ', len(items), ', "workflow_runs": [')
    for i in range(len(items)):
        var parts = items[i].split("/")
        var conclusion = String("null") if parts[1] == "" else String('"', parts[1], '"')
        if i > 0:
            out += ","
        out.write(
            '{"path": ".github/workflows/w', i, '.yml", "status": "', parts[0],
            '", "conclusion": ', conclusion, "}",
        )
    out += "]}"
    return out^


def _state(items: List[String]) -> String:
    return parse_runs("a/b", "abc", 1, _runs(items), 2).state


def test_parse_own_workflows_only() raises:
    var r = parse_runs("bgreni/EmberJson", "82cb016", 5, RUNS, 9)
    assert_equal(r.repo, "bgreni/EmberJson")
    assert_equal(r.sha, "82cb016")
    assert_equal(r.committed_at, 5)
    assert_equal(r.checked_at, 9)
    # Code scanning's failed run is GitHub's, not the repository's.
    assert_equal(r.runs, 1)
    assert_equal(r.passed, 1)
    assert_equal(r.failed, 0)
    assert_equal(r.state, "passed")


def test_states() raises:
    assert_equal(_state(["completed/success", "completed/success"]), "passed")
    assert_equal(_state(["completed/success", "completed/failure"]), "failed")
    assert_equal(_state(["completed/timed_out"]), "failed")
    assert_equal(_state(["completed/startup_failure"]), "failed")
    # A failure is known before the others finish; a pass is not.
    assert_equal(_state(["in_progress/", "completed/failure"]), "failed")
    assert_equal(_state(["queued/", "completed/success"]), "running")
    # Skipped and cancelled runs say nothing either way.
    assert_equal(_state(["completed/skipped", "completed/cancelled"]), "none")
    assert_equal(_state(["completed/skipped", "completed/success"]), "passed")
    assert_equal(_state(List[String]()), "none")
    assert_equal(parse_runs("a/b", "abc", 1, '{"total_count": 0, "workflow_runs": []}', 2).runs, 0)
    # Not a list of runs at all (an error body): no runs, not a crash.
    assert_equal(parse_runs("a/b", "abc", 1, '{"message": "Not Found"}', 2).state, "none")
    var r = parse_runs("a/b", "abc", 1, _runs(["completed/success", "completed/failure", "queued/"]), 2)
    assert_equal(r.runs, 3)
    assert_equal(r.passed, 1)
    assert_equal(r.failed, 1)


def _m(repo: String, sha: String, day: Int, kind: String = "mojo_version", to: String = "1.3.0") -> Migration:
    return Migration(repo, sha, Int64(day) * DAY_US, kind, String("1.2.0"), to)


def _row(repo: String, sha: String, day: Int, state: String) -> CiRow:
    var passed = Int64(1) if state == "passed" else Int64(0)
    var failed = Int64(1) if state == "failed" else Int64(0)
    return CiRow(repo, sha, Int64(day) * DAY_US, state, 1, passed, failed, 0)


def _shas(ms: List[Migration]) -> String:
    var out = String()
    for ref m in ms:
        out += String(m.sha, " ")
    return out^


def test_select_due() raises:
    var today = 1000
    var now_us = Int64(today) * DAY_US
    var ms: List[Migration] = [
        _m("a/b", "old", today - MAX_AGE_DAYS - 1),  # its runs may be gone
        _m("a/b", "edge", today - MAX_AGE_DAYS),
        _m("a/b", "tooling", today - 5, "tooling"),  # not a change of Mojo version
        _m("a/b", "settled", today - 10),
        _m("a/b", "running", today - 10),
        _m("a/b", "young", today - 1),
        _m("a/b", "new", today - 20),
        _m("a/b", "new", today - 20),  # the same commit twice is asked once
        _m("c/d", "new", today - 2),  # the same commit in a fork is its own
        _m("a/b", "", today - 3),
    ]
    var known: List[CiRow] = [
        _row("a/b", "settled", today - 10, "passed"),
        _row("a/b", "running", today - 10, "running"),
        _row("a/b", "young", today - 1, "failed"),
    ]
    # Newest first; `settled` is final, `running` and `young` are asked again.
    assert_equal(_shas(select_due(ms, known, now_us, 100)), "young new running new edge ")
    assert_equal(_shas(select_due(ms, known, now_us, 2)), "young new ")
    assert_equal(len(select_due(ms, known, now_us, 0)), 0)
    assert_true(known[0].settled(now_us))
    assert_false(known[1].settled(now_us))
    assert_false(known[2].settled(now_us))
    # `none` settles too: a commit with no CI is not asked about forever.
    assert_true(_row("a/b", "x", today - 3, "none").settled(now_us))
    assert_false(_row("a/b", "x", today - 2, "none").settled(now_us))


def test_merge_and_roundtrip() raises:
    var old: List[CiRow] = [_row("a/b", "s1", 1, "running"), _row("a/b", "s2", 2, "passed")]
    var newer: List[CiRow] = [_row("a/b", "s1", 1, "failed"), _row("c/d", "s1", 3, "none")]
    var merged = merge_ci(old^, newer)
    assert_equal(len(merged), 3)
    assert_equal(merged[0].state, "failed")
    assert_equal(merged[1].state, "passed")
    assert_equal(merged[2].repo, "c/d")
    merged[2].checked_at = 77
    var back = ci_rows(ci_batch(merged))
    assert_equal(len(back), 3)
    assert_equal(back[0].repo, "a/b")
    assert_equal(back[0].sha, "s1")
    assert_equal(back[0].committed_at, DAY_US)
    assert_equal(back[0].state, "failed")
    assert_equal(back[0].runs, 1)
    assert_equal(back[0].passed, 0)
    assert_equal(back[0].failed, 1)
    assert_equal(back[2].state, "none")
    assert_equal(back[2].checked_at, 77)
    var repos = by_repo(back)
    assert_equal(len(repos), 2)
    assert_equal(len(repos["a/b"]), 2)
    assert_equal(ci_at(repos["a/b"], "s2").value().state, "passed")
    var missing = ci_at(repos["a/b"], "nope")
    assert_true(not missing)


def test_by_version() raises:
    # Oldest first, as model.migrations gives them.
    var ms: List[Migration] = [
        _m("a/b", "s1", 1, "mojo_version", "1.2.0"),
        _m("a/b", "s2", 2, "mojo_version", "1.3.0"),  # failed, then
        _m("a/b", "s3", 3, "mojo_version", "1.2.0"),  # back
        _m("a/b", "s4", 4, "mojo_version", "1.3.0"),  # and passed: counts once, as passed
        _m("c/d", "s5", 5, "mojo_version", "1.3.0"),
        _m("e/f", "s6", 6, "mojo_version", "1.3.0"),  # no CI
        _m("g/h", "s7", 7, "mojo_version", "1.3.0"),  # never asked
        _m("g/h", "s8", 8, "tooling", "pixi"),
        _m("i/j", "s9", 9, "mojo_version", "1.3.0"),  # still running
        _m("k/l", "s10", 10, "mojo_version", "1.3.0.dev2026112605"),
        _m("k/l", "s11", 11, "mojo_version", "1.1.0"),  # no CI on any move to it
    ]
    var rows: List[CiRow] = [
        _row("a/b", "s1", 1, "passed"),
        _row("a/b", "s2", 2, "failed"),
        _row("a/b", "s4", 4, "passed"),
        _row("c/d", "s5", 5, "failed"),
        _row("e/f", "s6", 6, "none"),
        _row("g/h", "s8", 8, "passed"),
        _row("i/j", "s9", 9, "running"),
        _row("k/l", "s10", 10, "passed"),
    ]
    var v = ci_by_version(ms, rows)
    # Newest version first (a release is newer than its nightlies); 1.1.0,
    # which no CI ran on, is left out.
    assert_equal(len(v), 3)
    assert_equal(v[0].version, "1.3.0")
    assert_equal(v[0].moved, 5)
    assert_equal(v[0].passed, 1)
    assert_equal(v[0].failed, 1)
    assert_equal(v[0].ran(), 2)
    assert_equal(v[0].failed_repos, [String("c/d")])
    assert_equal(v[1].version, "1.3.0.dev2026112605")
    assert_equal(v[1].moved, 1)
    assert_equal(v[1].passed, 1)
    assert_equal(v[2].version, "1.2.0")
    assert_equal(v[2].moved, 1)
    assert_equal(v[2].passed, 1)
    assert_equal(v[2].failed, 0)
    assert_equal(len(v[2].failed_repos), 0)
    assert_equal(len(ci_by_version(ms, List[CiRow]())), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
