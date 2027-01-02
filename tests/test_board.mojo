"""The home page's numbers over some of the repos (`board.board_of`)."""

from std.testing import TestSuite, assert_equal

from board import board_of
from model import Gain, Library
from overview import DAY_US, Builder


def _lib(repo: String, stars: Int64, used_by: List[String]) -> Library:
    var none = List[String]()
    return Library(
        repo, "", 0, 0, "language", stars, 1, "", 0, 0, 0, 0, 0, 0, "", "", none.copy(), 0, 0, 0, False, "ok", "", "",
        "", "", -1, none.copy(), none.copy(), used_by.copy(), none.copy(), none.copy(), "", repo, none.copy(),
    )


def test_board_of_some() raises:
    var today = 20_800
    var b = Builder(today)
    var libs = List[Library]()
    # Added to the builder in another order than `libs` has them.
    for ref n in ["a/one", "b/two", "c/three"]:
        var id = b.add_repo(n)
        b.add_commit(id, Int64(today - 40) * DAY_US, 0, 100 * Int64(id + 1), 0, "")
        for k in range(id + 1):
            b.add_commit(id, Int64(today - 2) * DAY_US, Int64(k + 1), 100 * Int64(id + 1) + 5, 0, "")
    libs.append(_lib("c/three", 50, ["a/one", "b/two"]))
    libs.append(_lib("b/two", 90, List[String]()))
    libs.append(_lib("a/one", 10, ["c/three"]))
    var gains = Dict[String, Gain]()
    gains["b/two"] = Gain(9, 0)
    gains["c/three"] = Gain(2, 1)
    var commits30: List[Int64] = [3, 2, 1]
    var delta: List[Int64] = [5, 5, 5]

    var all = board_of(b, libs, [False, False, False], commits30, delta, gains)
    assert_equal(all.ov.repos, 3)
    assert_equal(all.ov.commits, 9)
    assert_equal(all.starred[0], "b/two")
    assert_equal(all.active_repos[0], "c/three")

    # Without b/two, which still counts as a user of c/three.
    var some = board_of(b, libs, [False, True, False], commits30, delta, gains)
    assert_equal(some.ov.repos, 2)
    assert_equal(some.ov.commits, 6)
    assert_equal(some.ov.commits_30, 4)
    assert_equal(some.ov.lines, 410)
    assert_equal(some.ov.lines_30_ago, 400)
    assert_equal(len(some.starred), 2)
    assert_equal(some.starred[0], "c/three")
    assert_equal(some.rising[0], "c/three")
    assert_equal(some.rising_used_by[0], 2)
    assert_equal(some.depended[0].name, "c/three")
    assert_equal(some.depended[0].used_by, 2)
    # The board over every repo is as it was: one builder serves both.
    assert_equal(all.ov.lines, 615)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
